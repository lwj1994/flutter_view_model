// @author luwenjie on 2025/3/25 17:00:38

/// Core ViewModel implementation for Flutter applications.
///
/// This file contains the main ViewModel classes and interfaces that provide a
/// reactive state management solution for Flutter apps. It includes:
/// - [ViewModel]: Base mixin for stateless ViewModels
/// - [StateViewModel]: Abstract class for stateful ViewModels
/// - [ViewModelFactory]: Factory interface for creating ViewModels
/// - [ViewModelSpec]: Default implementation of ViewModelFactory
/// - [ViewModelLifecycle]: Interface for ViewModel lifecycle callbacks
///
/// The ViewModel system provides automatic lifecycle management,
/// dependency injection, and integration with Flutter's widget
/// system through mixins.
library;

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
// ignore: unnecessary_import
import 'package:meta/meta.dart' show internal;
import 'package:view_model/src/devtool/service.dart';
import 'package:view_model/src/devtool/tracker.dart';
import 'package:view_model/src/get_instance/manager.dart';
import 'package:view_model/src/get_instance/store.dart';
import 'package:view_model/src/log.dart';
import 'package:view_model/src/view_model/config.dart';
import 'package:view_model/src/view_model/construction_transaction.dart';
import 'package:view_model/src/view_model/route_observer.dart';
import 'package:view_model/src/view_model/view_model_binding.dart';
import 'package:view_model/src/view_model/update_transaction.dart';

import 'package:view_model/src/view_model/binding_zone.dart';
import 'state_store.dart';

/// Listeners in registration order, with constant-time liveness checks.
///
/// Dispatch iterates a snapshot and must skip callbacks removed meanwhile.
/// Counting registrations answers that without scanning the list, and keeps
/// duplicates of one callback independent.
class _ListenerList<F extends Object> {
  final List<F> _ordered = [];
  final Map<F, int> _registrations = HashMap();

  bool get isNotEmpty => _ordered.isNotEmpty;

  bool contains(F listener) => _registrations.containsKey(listener);

  List<F> snapshot() => List.of(_ordered);

  void add(F listener) {
    _ordered.add(listener);
    _registrations[listener] = (_registrations[listener] ?? 0) + 1;
  }

  /// Removes one registration; remaining duplicates stay active.
  void remove(F listener) {
    final count = _registrations[listener];
    if (count == null) return;
    _ordered.remove(listener);
    if (count == 1) {
      _registrations.remove(listener);
    } else {
      _registrations[listener] = count - 1;
    }
  }

  void clear() {
    _ordered.clear();
    _registrations.clear();
  }
}

/// A cancellation that runs [cancel] only the first time. A repeated call must
/// not remove another registration of the same callback.
void Function() _once(void Function() cancel) {
  var isCancelled = false;
  return () {
    if (isCancelled) return;
    isCancelled = true;
    cancel();
  };
}

/// A ViewModel implementation that extends Flutter's [ChangeNotifier].
///
/// This class provides compatibility with existing Flutter code that uses
/// [ChangeNotifier] while adding ViewModel capabilities.
///
/// **Note:** Due to Dart's mixin linearization, `ViewModel` is applied after
/// `ChangeNotifier`, so [ViewModel.addListener] takes precedence. Listeners
/// added via `addListener()` go to `ViewModel`'s list. Call
/// [ViewModel.notifyListeners] to notify them. [ChangeNotifier]'s internal
/// listener list will typically remain empty.
///
/// Example:
/// ```dart
/// class MyViewModel extends ChangeNotifierViewModel {
///   int _count = 0;
///   int get count => _count;
///
///   void increment() {
///     _count++;
///     notifyListeners();
///   }
/// }
/// ```
class ChangeNotifierViewModel extends ChangeNotifier with ViewModel {}

/// Base mixin class for all ViewModels in the application.
///
/// This mixin provides core functionality for ViewModels including:
/// - Lifecycle management through [InstanceLifeCycle]
/// - Listener management for reactive updates
/// - Static methods for reading existing ViewModels
/// - Integration with the ViewModel system
///
/// Implements [Listenable] for compatibility with Flutter's standard listener
/// patterns like [ListenableBuilder].
///
/// ViewModels using this mixin are automatically managed by the system and will
/// be disposed when no longer needed.
///
/// Example:
/// ```dart
/// class CounterViewModel with ViewModel {
///   int _count = 0;
///   int get count => _count;
///
///   void increment() {
///     _count++;
///     notifyListeners();
///   }
/// }
/// ```
mixin class ViewModel
    implements InstanceLifeCycle, Listenable, ViewModelBindingHost {
  /// Returns the [ViewModelBinding] interface for accessing other ViewModels.
  ///
  /// This property allows you to use
  /// `viewModelBinding.watch` and
  /// `viewModelBinding.read` syntax,
  /// consistent with the "Universal Binding" pattern.
  @protected
  ViewModelBindingInterface get viewModelBinding {
    if (_isDisposed) {
      throw ViewModelError(
        'Cannot resolve dependencies from a disposed $runtimeType.',
      );
    }
    var binding = _dependencyBinding;
    // The scope of a failed builder run is disposed.
    if (binding == null || binding.isDisposed) {
      final ownBuild = _ownBuild;
      binding = _dependencyBinding = ViewModelDependencyBinding(
        parent: this,
        parentHandler: refHandler,
        isBeingBuilt: ownBuild != null,
        onDependencyUpdate: _handleDependencyUpdate,
      );
      ownBuild?.register(binding.dispose);
    }
    // Accessing a dependency scope is enough to make the virtual binding
    // visible in DevTools, even before it resolves its first child.
    if (kDebugMode) {
      binding.ensureDevToolsRegistration();
    }
    return binding;
  }

  /// (Deprecated) Use [viewModelBinding] instead.
  @Deprecated('Use viewModelBinding instead.')
  @protected
  ViewModelBindingInterface get vef => viewModelBinding;

  late InstanceArg _instanceArg;
  static final RouteObserver<PageRoute> routeObserver = PauseRouteObserver();

  /// Gets the tag associated with this ViewModel instance.
  ///
  /// The tag is set by the [ViewModelFactory.tag] method and can be used to
  /// identify or categorize ViewModel instances.
  Object? get tag => _instanceArg.tag;

  static bool _initialized = false;
  static bool _initializedDevtool = false;

  static final _viewModelLifecycles = _ListenerList<ViewModelLifecycle>();

  /// Attempts to read a ViewModel instance by [key] or [tag].
  ///
  /// Returns `null` if no matching ViewModel is found, unlike [readCached]
  /// which throws an exception.
  ///
  /// Normal application code should prefer
  /// `ViewModelBinding.read/watch(spec)` for explicit resolution.
  ///
  /// Uses the same lookup rules as [readCached]. With neither [key] nor [tag],
  /// returns the newest instance of this type still in the cache, by creation
  /// order. This supported lookup does not print a deprecation warning.
  ///
  /// This method is useful for safely accessing a cached ViewModel without
  /// causing
  /// an error if it doesn't exist.
  ///
  /// Parameters:
  /// - [key]: The unique key to search for.
  /// - [tag]: The tag to search for.
  ///
  /// Returns the ViewModel instance if found, otherwise `null`.
  ///
  /// Example:
  /// ```dart
  /// final vm = ViewModel.maybeReadCached<MyViewModel>(key: 'my-key');
  /// if (vm != null) {
  ///   // Use the ViewModel
  /// }
  /// ```
  static T? maybeReadCached<T extends ViewModel>({Object? key, Object? tag}) {
    try {
      return readCached<T>(key: key, tag: tag);
    } on ViewModelError {
      return null;
    }
  }

  /// Executes the given [block] and automatically calls [notifyListeners] when
  /// it completes.
  ///
  /// This is a convenience wrapper to ensure that any asynchronous or
  /// synchronous
  /// update logic always triggers a UI refresh, preventing missed
  /// notifications.
  ///
  /// Example:
  /// ```dart
  /// await update(() async {
  ///   await repository.save(data);
  ///   _counter++;
  /// });
  /// ```
  Future<void> update(FutureOr<dynamic> Function() block) {
    final result = block.call();
    if (result is Future<dynamic>) {
      return result.then<void>((_) {
        notifyListeners();
      });
    }
    notifyListeners();
    return Future<void>.value();
  }

  /// Reads a ViewModel instance by [key] or [tag].
  ///
  /// This method searches for an existing ViewModel instance
  /// using the following priority:
  /// 1. If [key] is provided, it searches by the unique key.
  /// 2. If [tag] is provided, it searches by the tag.
  /// 3. If neither is provided, it finds the most recently
  /// created instance of type [T].
  ///
  /// This method is for accessing already-created and cached ViewModels.
  /// It does
  /// not create new instances.
  ///
  /// Normal application code should prefer
  /// `ViewModelBinding.read/watch(spec)` for explicit resolution.
  ///
  /// A [key] takes priority. If it misses and a [tag] is provided, returns the
  /// newest matching instance. With neither [key] nor [tag], returns the newest
  /// instance of type [T] still present in the shared cache.
  ///
  /// Newest means most recently created, not most recently accessed. Reading
  /// an older instance does not change the order; creating or recycling an
  /// instance can change the next lookup result. Lookups without a key or tag
  /// remain supported and do not print a deprecation warning.
  /// A tag with multiple matches triggers a debug ambiguity warning; use the
  /// binding's `readCachesByTag` to retrieve all matches.
  ///
  /// Parameters:
  /// - [key]: The unique key from [ViewModelFactory.key].
  /// - [tag]: The tag from [ViewModelFactory.tag].
  ///
  /// Returns the matching ViewModel instance.
  ///
  /// Throws a [ViewModelError] if:
  /// - No matching ViewModel is found.
  /// - The found ViewModel has been disposed.
  ///
  /// Example:
  /// ```dart
  /// final vm = ViewModel.readCached<MyViewModel>(key: 'global-counter');
  /// vm.increment();
  /// ```
  static T readCached<T extends ViewModel>({Object? key, Object? tag}) {
    T? vm;

    // Find by key first to reuse existing instance
    if (key != null) {
      try {
        vm = instanceManager.get<T>(
          factory: InstanceFactory<T>(
              arg: InstanceArg(
            key: key,
          )),
        );
      } on ViewModelError {
        // Expected: not found by key; fall through to tag lookup.
        if (tag == null) {
          rethrow;
        }
      }
    }

    // Fallback: find most recently created instance by tag
    vm ??= instanceManager.get<T>(
      factory: InstanceFactory<T>(
          arg: InstanceArg(
        tag: tag,
      )),
    );

    if (vm.isDisposed) {
      throw ViewModelError("$T is disposed");
    }
    return vm;
  }

  /// Adds a global lifecycle observer to all ViewModels.
  ///
  /// The [lifecycle] will receive callbacks for all ViewModel lifecycle events
  /// including creation, binding addition/removal, and disposal.
  ///
  /// Returns a function that can be called to remove the lifecycle observer.
  /// Calling it again has no effect.
  ///
  /// Example:
  /// ```dart
  /// final removeLifecycle = ViewModel.addLifecycle(MyLifecycleObserver());
  /// // Later, remove the observer
  /// removeLifecycle();
  /// ```
  static Function() addLifecycle(ViewModelLifecycle lifecycle) {
    _viewModelLifecycles.add(lifecycle);
    return _once(() => _viewModelLifecycles.remove(lifecycle));
  }

  /// Removes a global lifecycle observer.
  ///
  /// Parameters:
  /// - [value]: The lifecycle observer to remove
  static void removeLifecycle(ViewModelLifecycle value) {
    _viewModelLifecycles.remove(value);
  }

  final _listeners = _ListenerList<VoidCallback>();
  static ViewModelConfig _config = ViewModelConfig();

  /// Gets the current ViewModel configuration.
  ///
  /// The configuration controls global ViewModel behavior and can be set during
  /// initialization via [initialize].
  static ViewModelConfig get config => _config;

  final _autoDisposeController = AutoDisposeController._();

  /// The builder run that created this ViewModel, and then the one that
  /// returned it.
  ConstructionTransaction? _construction = activeConstructionTransaction;

  /// The builder run that builds this ViewModel right now. If it fails, nothing
  /// else releases what this ViewModel holds.
  ConstructionTransaction? get _ownBuild {
    final construction = _construction;
    return construction != null && construction.isBuilding(this)
        ? construction
        : null;
  }

  ViewModelDependencyBinding? _dependencyBinding;

  @internal
  ViewModelDependencyBinding? get dependencyBindingIfCreated =>
      _dependencyBinding;
  bool _isCleanedUp = false;

  /// Whether the builder of this ViewModel threw. The rollback has then
  /// released what it registered, and nothing disposes the ViewModel later.
  bool get _hasFailedToBuild => _construction?.hasFailedToBuild(this) ?? false;

  /// Whether a call that uses this ViewModel comes too late.
  ///
  /// A later builder can use the object of a failed one again, for example one
  /// that a service locator keeps. The object then belongs to that builder.
  bool get _isDisposed {
    if (_isCleanedUp || !_hasFailedToBuild) return _isCleanedUp;
    final running = runningBuildOf(this);
    if (running == null) return true;
    _construction = running;
    return false;
  }

  /// Returns `true` if this ViewModel has been disposed, or if its builder
  /// failed.
  ///
  /// Once disposed, the ViewModel should not be used and will throw errors if
  /// methods are called on it.
  bool get isDisposed => _isCleanedUp || _hasFailedToBuild;

  /// Returns `true` if this ViewModel has any active listeners.
  ///
  /// This can be useful for determining if the ViewModel is being observed
  /// by any
  /// widgets or other components.
  bool get hasListeners => _listeners.isNotEmpty;

  /// Handler for managing ViewModel dependencies.
  /// This encapsulates all dependency-related logic and
  /// provides a clean separation of concerns.
  @internal
  final ViewModelBindingHandler refHandler = ViewModelBindingHandler();

  void _handleDependencyUpdate(ViewModel _) {
    if (_isDisposed) return;
    notifyListeners();
  }

  /// Adds a listener to this ViewModel.
  ///
  /// This method is part of the [Listenable] interface, allowing ViewModel
  /// to work with Flutter's standard listener patterns like
  /// [ListenableBuilder].
  ///
  /// Parameters:
  /// - [listener]: The listener function to add
  @override
  void addListener(VoidCallback listener) {
    _listeners.add(listener);
  }

  /// Removes a listener from this ViewModel.
  ///
  /// This method is part of the [Listenable] interface.
  ///
  /// Parameters:
  /// - [listener]: The listener function to remove
  @override
  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  /// Adds a dispose callback that will be executed when this ViewModel is
  /// disposed.
  ///
  /// This is useful for cleaning up resources like streams, timers, or other
  /// subscriptions that need to be disposed when the ViewModel is no
  /// longer needed.
  ///
  /// If this ViewModel is already disposed, [block] runs immediately. Async
  /// setup that finishes after disposal can therefore still register the
  /// resource it opened.
  ///
  /// Dependencies can no longer be resolved when [block] runs. For cleanup that
  /// needs one, override [onDispose] and use it before `super.onDispose(arg)`.
  /// [ViewModel.reset] rejects that resolution too, so dispose the owning
  /// binding first, and then recycle an instance that outlives it.
  ///
  /// Parameters:
  /// - [block]: The cleanup function to execute on disposal
  ///
  /// Example:
  /// ```dart
  /// class MyViewModel with ViewModel {
  ///   late StreamSubscription _subscription;
  ///
  ///   MyViewModel() {
  ///     _subscription = someStream.listen(...);
  ///     addDispose(() => _subscription.cancel());
  ///   }
  /// }
  /// ```
  @protected
  void addDispose(Function() block) {
    _autoDisposeController.addDispose(block);
    if (_isDisposed) {
      // The earlier callbacks have already run, so this runs only the new one.
      _autoDisposeController.dispose();
    } else {
      _ownBuild?.register(_autoDisposeController.dispose);
    }
  }

  /// Adds a listener to this ViewModel that will be called when
  /// [notifyListeners] is invoked.
  ///
  /// Returns a function that can be called to remove the listener. Calling it
  /// again has no effect.
  ///
  /// Parameters:
  /// - [onChanged]: The callback function to invoke when the ViewModel changes
  ///
  /// Example:
  /// ```dart
  /// final removeListener = viewModel.listen(onChanged: () {
  ///   print('ViewModel changed!');
  /// });
  /// // Later, remove the listener
  /// removeListener();
  /// ```
  Function() listen({required VoidCallback onChanged}) {
    _listeners.add(onChanged);
    return _once(() => _listeners.remove(onChanged));
  }

  /// Notifies all registered listeners that this ViewModel has changed.
  ///
  /// This method should be called whenever the ViewModel's state changes
  /// and listeners need to be updated (e.g., to rebuild widgets).
  ///
  /// Any exceptions thrown by listeners are caught and handled via the
  /// global [ViewModelConfig.onError] callback. If no custom handler
  /// is provided, they go to [FlutterError.reportError]. This prevents one
  /// listener from affecting others.
  void notifyListeners() {
    if (_isDisposed) {
      viewModelLog("$runtimeType: notifyListeners after Disposed");
      return;
    }
    runInViewModelUpdateTransaction(() {
      for (final element in _listeners.snapshot()) {
        // Skip listeners removed mid-notification.
        if (!_listeners.contains(element)) continue;
        try {
          element.call();
        } catch (e, stack) {
          reportViewModelError(
              e, stack, ErrorType.listener, 'notifyListeners error');
        }
      }
    });
  }

  /// Sets the global configuration and lifecycle observers.
  ///
  /// Calling this is optional. Do it once at startup, before the first
  /// ViewModel is used, if the defaults do not fit.
  ///
  /// Parameters:
  /// - [config]: Optional configuration to customize ViewModel behavior
  /// - [lifecycles]: Global lifecycle observers to add to all ViewModels
  ///
  /// Example:
  /// ```dart
  /// void main() {
  ///   ViewModel.initialize(
  ///     config: ViewModelConfig(isLoggingEnabled: true),
  ///     lifecycles: [MyGlobalLifecycleObserver()],
  ///   );
  ///   runApp(MyApp());
  /// }
  /// ```
  ///
  /// Note: This method can only be called once. Subsequent calls are ignored.
  static void initialize(
      {ViewModelConfig? config,
      Iterable<ViewModelLifecycle> lifecycles = const []}) {
    if (_initialized) return;
    _initialized = true;
    if (config != null) {
      _config = config;
    }
    lifecycles.forEach(_viewModelLifecycles.add);
    _initDevtool();
  }

  /// Completely resets ViewModel runtime state for test isolation.
  ///
  /// Unlike a configuration-only reset, this also force-disposes every cached
  /// instance (including retained instances), clears DevTools tracking data,
  /// and allows the built-in tracker to be registered again.
  @visibleForTesting
  static void reset() {
    instanceManager.disposeAll(force: true);
    DevToolTracker.instance.resetForTesting();
    _initialized = false;
    _initializedDevtool = false;
    _config = ViewModelConfig();
    _viewModelLifecycles.clear();
  }

  /// Initializes DevTools integration if in debug mode.
  ///
  /// This method is called by [initialize], or when the first binding or
  /// ViewModel is created, and sets up:
  /// - Dependency tracking for DevTools visualization
  /// - DevTools service for runtime inspection
  ///
  /// Only runs in debug mode and can only be called once.
  static void _initDevtool() {
    if (_initializedDevtool) return;
    _initializedDevtool = true;
    if (kDebugMode) {
      _viewModelLifecycles.add(DevToolTracker.instance);
      DevToolsService.instance.initialize();
    }
  }

  /// Registers one binding node with the built-in debug tracker.
  ///
  /// Kept on [ViewModel] so the binding implementation does not need another
  /// circular import back into the DevTools layer.
  @internal
  static void registerBindingForDevTools({
    required String bindingId,
    required String name,
    required bool isDependencyBinding,
    ViewModel? parentViewModel,
  }) {
    if (!kDebugMode) return;
    _initDevtool();
    DevToolTracker.instance.registerBinding(
      bindingId: bindingId,
      name: name,
      isDependencyBinding: isDependencyBinding,
      parentViewModel: parentViewModel,
    );
  }

  /// Records the end of a binding lifecycle in DevTools.
  @internal
  static void disposeBindingForDevTools(String bindingId) {
    if (!kDebugMode) return;
    DevToolTracker.instance.disposeBinding(bindingId);
  }

  /// Calls [notify] for every observer. One that is added meanwhile hears only
  /// later events, and one that is removed meanwhile hears nothing more.
  static void _notifyLifecycles(
    ErrorType type,
    String hook,
    void Function(ViewModelLifecycle observer) notify,
  ) {
    for (final observer in _viewModelLifecycles.snapshot()) {
      if (!_viewModelLifecycles.contains(observer)) continue;
      try {
        notify(observer);
      } catch (e, stack) {
        reportViewModelError(e, stack, type, 'Lifecycle observer $hook error');
      }
    }
  }

  @override
  @protected
  @mustCallSuper
  void onCreate(InstanceArg arg) {
    _initDevtool();
    _instanceArg = arg;
    _construction = activeConstructionTransaction;
    _notifyLifecycles(
      ErrorType.lifecycle,
      'onCreate',
      (it) => it.onCreate(this, arg),
    );
  }

  @protected
  @mustCallSuper
  @override
  void onBind(InstanceArg arg, String bindingId) {
    _notifyLifecycles(
      ErrorType.lifecycle,
      'onBind',
      (it) => it.onBind(this, arg, bindingId),
    );
  }

  @protected
  @mustCallSuper
  @override
  void onUnbind(InstanceArg arg, String bindingId) {
    _notifyLifecycles(
      ErrorType.lifecycle,
      'onUnbind',
      (it) => it.onUnbind(this, arg, bindingId),
    );
  }

  @override
  @mustCallSuper
  @protected
  void onDispose(InstanceArg arg) => _cleanUp(arg);

  /// Cleans up [viewModel] after its `onDispose` threw. An override that threw
  /// only after it called super has already done so.
  @internal
  static void finishDispose(ViewModel viewModel, InstanceArg arg) =>
      viewModel._cleanUp(arg);

  void _cleanUp(InstanceArg arg) {
    if (_isCleanedUp) return;
    _isCleanedUp = true;
    try {
      _autoDisposeController.dispose();
    } catch (e, stack) {
      reportViewModelError(e, stack, ErrorType.dispose,
          '$runtimeType _autoDisposeController dispose error');
    }
    try {
      _dependencyBinding?.dispose();
    } catch (e, stack) {
      reportViewModelError(e, stack, ErrorType.dispose,
          '$runtimeType dependency binding dispose error');
    }
    try {
      refHandler.dispose();
    } catch (e, stack) {
      reportViewModelError(
          e, stack, ErrorType.dispose, '$runtimeType refHandler dispose error');
    }
    try {
      dispose();
    } catch (e, stack) {
      reportViewModelError(
          e, stack, ErrorType.dispose, '$runtimeType dispose() error');
    }
    _notifyLifecycles(
      ErrorType.dispose,
      'onDispose',
      (it) => it.onDispose(this, arg),
    );
  }

  @protected
  @mustCallSuper
  void dispose() {
    _listeners.clear();
  }
}

/// Abstract base class for ViewModels that manage state of type [T].
///
/// This class extends the basic [ViewModel] functionality with state management
/// capabilities. It automatically handles state changes, notifications, and
/// provides both general listeners and state-specific listeners.
///
/// The state is immutable - each change creates a new state
/// instance via [setState].
///
/// Example:
/// ```dart
/// class CounterState {
///   final int count;
///   const CounterState(this.count);
/// }
///
/// class CounterViewModel extends StateViewModel<CounterState> {
///   CounterViewModel() : super(state: CounterState(0));
///
///   void increment() {
///     setState(CounterState(state.count + 1));
///   }
/// }
/// ```
abstract class StateViewModel<T> with ViewModel {
  late final ViewModelStateStore<T> _store;
  final _stateListeners = _ListenerList<void Function(T previous, T state)>();
  final Queue<DiffState<T>> _pendingStateEvents = Queue();
  bool _dispatchingStateEvents = false;

  /// Adds a state-specific listener that receives both previous and
  /// current state.
  ///
  /// Unlike the general [listen] method, this provides access to both the
  /// previous state and the new state, allowing for more granular
  /// change detection. Callbacks only run for a real state transition, so
  /// [previous] is always the state that was replaced (typed `T`, which is
  /// itself nullable only when `T` is).
  ///
  /// Parameters:
  /// - [onChanged]: Callback that receives (previousState, currentState)
  ///
  /// Returns a function to remove the listener. Calling it again has no effect.
  ///
  /// Example:
  /// ```dart
  /// final removeListener = viewModel.listenState(
  ///   onChanged: (previous, current) {
  ///     if (previous.count != current.count) {
  ///       print('Count changed from ${previous.count} to ${current.count}');
  ///     }
  ///   },
  /// );
  /// ```
  Function() listenState({
    required void Function(T previous, T state) onChanged,
  }) {
    _stateListeners.add(onChanged);
    return _once(() => _stateListeners.remove(onChanged));
  }

  /// Adds a listener for a selected property derived from the state.
  ///
  /// This method observes changes to a specific field or computed value of
  /// the state, rather than the entire state object. It invokes [onChanged]
  /// only when the selected property's value changes. Comparison uses the
  /// local [equals] rule when provided, then [ViewModelConfig.equals] when
  /// configured, and otherwise falls back to `==`.
  ///
  /// Parameters:
  /// - [selector]: Selector function that maps the full state `T` to
  /// the watched
  ///   property `S` (e.g., `(s) => s.count`).
  /// - [equals]: Optional strongly typed local equality rule.
  /// - [onChanged]: Callback receiving `(previousSelected, currentSelected)`.
  ///
  /// Returns a function to remove this listener.
  ///
  /// Example:
  /// ```dart
  /// // Function-level comment: Listen to only the `count` field changes.
  /// final remove = vm.listenStateSelect<int>(
  ///   selector: (s) => s.count,
  ///   onChanged: (prev, curr) {
  ///     // React only when `count` changes
  ///   },
  /// );
  /// ```
  Function() listenStateSelect<S>({
    required S Function(T state) selector,
    bool Function(S previous, S current)? equals,
    required void Function(S previous, S current) onChanged,
  }) {
    final globalEquals = ViewModel.config.equals;
    final effectiveEquals = equals ??
        (globalEquals == null
            ? (S previous, S current) => previous == current
            : (S previous, S current) => globalEquals(previous, current));

    // Wrap into a full-state listener to reuse the existing dispatch path.
    // ignore: prefer_final_locals
    void Function(T previous, T state) wrapper = (prevState, currState) {
      final S prevSel = selector(prevState);
      final S currSel = selector(currState);
      if (!effectiveEquals(prevSel, currSel)) {
        onChanged(prevSel, currSel);
      }
    };
    _stateListeners.add(wrapper);
    return () => _stateListeners.remove(wrapper);
  }

  @override
  bool get hasListeners => super.hasListeners || _stateListeners.isNotEmpty;

  late final T initState;

  /// Creates a new StateViewModel with the given initial state.
  ///
  /// Parameters:
  /// - [state]: The initial state value
  /// - [equals]: Optional per-instance equality function to determine if
  ///   states are equal. If not provided, falls back to global config or
  ///   identity comparison.
  ///
  /// Example with custom equality:
  /// ```dart
  /// class UserViewModel extends StateViewModel<User> {
  ///   UserViewModel() : super(
  ///     state: User(id: 1),
  ///     equals: (prev, curr) => prev.id == curr.id, // Compare by ID only
  ///   );
  /// }
  /// ```
  StateViewModel({
    required T state,
    bool Function(T previous, T current)? equals,
  }) {
    initState = state;
    _store = ViewModelStateStore(
      initialState: state,
      equals: equals,
      onStateChanged: _handleStateChanged,
    );
  }

  /// Delivers state changes synchronously in transition order.
  ///
  /// A listener may set another state immediately. Its event is queued until
  /// the current event has reached every remaining listener, so later
  /// listeners cannot receive a newer transition before an older one.
  void _handleStateChanged(DiffState<T> event) {
    if (_isDisposed) return;
    _pendingStateEvents.addLast(event);
    if (_dispatchingStateEvents) return;
    // Reentrant events drain after the current notification returns. Keep
    // the whole drain in one transaction so root refreshes stay coalesced
    // while state events and business notifications are delivered in full.
    // Root refreshes run when the transaction ends, so the drain must already
    // be closed by then: a state they set needs a drain of its own.
    runInViewModelUpdateTransaction(() {
      _dispatchingStateEvents = true;
      try {
        while (_pendingStateEvents.isNotEmpty && !_isDisposed) {
          final current = _pendingStateEvents.removeFirst();
          // A dispatched event is always a real setState transition, so a
          // previous state exists. The cast preserves a nullable T, where null
          // is a valid previous state.
          final previous = current.previousState as T;
          for (final element in _stateListeners.snapshot()) {
            if (_isDisposed) break;
            if (!_stateListeners.contains(element)) continue;
            try {
              element.call(previous, current.currentState);
            } catch (e, stack) {
              reportViewModelError(
                e,
                stack,
                ErrorType.listener,
                'stateListener error',
              );
            }
          }
          if (!_isDisposed) {
            super.notifyListeners();
          }
        }
      } finally {
        _dispatchingStateEvents = false;
        _pendingStateEvents.clear();
      }
    });
  }

  /// Removes a state-specific listener.
  ///
  /// Parameters:
  /// - [listener]: The listener function to remove
  void removeStateListener(void Function(T previous, T state) listener) {
    _stateListeners.remove(listener);
  }

  /// Updates the state and notifies all listeners.
  ///
  /// This method replaces the current state with [state] and automatically
  /// triggers notifications to both general listeners and state listeners.
  ///
  /// Parameters:
  /// - [state]: The new state to set
  ///
  /// Note: This method is protected and should only be called from within
  /// the ViewModel implementation.
  ///
  /// This method uses an equality function to determine if the new state is
  /// the same as the current state. If they are considered the same, no update
  /// will be triggered. The equality check follows this priority:
  /// 1. Instance-level `equals` (if provided in constructor)
  /// 2. Global `ViewModelConfig.equals` (if configured)
  /// 3. Identity comparison using `identical()`
  ///
  /// Example:
  /// ```dart
  /// void increment() {
  ///   setState(CounterState(state.count + 1));
  /// }
  /// ```
  @protected
  void setState(T state) {
    if (_isDisposed) {
      viewModelLog("$runtimeType: setState after Disposed");
      return;
    }
    try {
      _store.setState(state);
    } catch (e, stack) {
      onError(e, stack);
    }
  }

  /// Called when an error occurs during state operations.
  ///
  /// Override this method to provide custom error handling.
  /// By default, errors are reported via [ViewModelConfig.onError], or
  /// [FlutterError.reportError] when no handler is configured.
  ///
  /// Parameters:
  /// - [e]: The error that occurred
  /// - [stack]: The stack trace of the error
  @protected
  void onError(Object error, [StackTrace? stack]) {
    reportViewModelError(
        error, stack, ErrorType.listener, '$runtimeType setState error');
  }

  /// Gets the previous state before the last [setState] call.
  ///
  /// Returns `null` if no previous state exists (i.e., this is the
  /// initial state).
  T? get previousState {
    return _store.previousState;
  }

  /// Gets the current state.
  ///
  /// This is the main way to access the current state from outside the
  /// ViewModel.
  T get state {
    return _store.state;
  }

  @mustCallSuper
  @override
  void dispose() {
    _store.dispose();
    _pendingStateEvents.clear();
    _stateListeners.clear();
    super.dispose();
  }
}

/// Controller for managing automatic disposal of resources.
///
/// This class collects disposal callbacks and executes them all when
/// [dispose] is called. It's used internally by ViewModels to ensure
/// proper cleanup of resources.
class AutoDisposeController {
  AutoDisposeController() {
    // The ViewModel constructor may fail before anything owns this controller.
    // A successful construction commits this registration; normal disposal
    // still owns the callbacks retained below.
    activeConstructionTransaction?.register(dispose);
  }

  /// For a ViewModel, which registers its cleanup with its own builder only.
  AutoDisposeController._();

  final _disposeSet = <Function()>[];

  /// Adds a disposal callback to be executed when [dispose] is called.
  ///
  /// Parameters:
  /// - [block]: The cleanup function to execute
  void addDispose(Function() block) {
    _disposeSet.add(block);
  }

  /// Executes all registered disposal callbacks.
  ///
  /// Any exceptions thrown by disposal callbacks are caught and handled via
  /// the global [ViewModelConfig.onError] callback. If no custom
  /// handler is provided, they go to [FlutterError.reportError]. This prevents
  /// one callback from affecting others.
  void dispose() {
    // A failed build can roll back after untracked-instance disposal has
    // already run. Clear first so repeated or reentrant disposal is harmless.
    final callbacks = List<Function()>.of(_disposeSet);
    _disposeSet.clear();
    for (final element in callbacks) {
      try {
        element.call();
      } catch (e, stack) {
        reportViewModelError(
            e, stack, ErrorType.dispose, 'AutoDisposeMixin error');
      }
    }
  }
}

/// Abstract factory interface for creating ViewModel instances.
///
/// This mixin defines the contract for creating and configuring ViewModels.
/// Implementations should provide the logic for building ViewModels and
/// optionally specify sharing behavior through keys and tags.
///
/// Example:
/// ```dart
/// class MyViewModelFactory with ViewModelFactory<MyViewModel> {
///   @override
///   MyViewModel build() => MyViewModel();
///
///   @override
///   Object? key() => 'shared-instance'; // Optional: for sharing
///
///   @override
///   Object? tag() => 'my-tag'; // Optional: for identification
/// }
/// ```
abstract mixin class ViewModelFactory<T> {
  static const _defaultShareId = Object();

  /// Returns an explicit key for identifying ViewModel instances.
  ///
  /// Resolutions using the same generic ViewModel type `T` and equal non-null
  /// keys share one instance across bindings. For `aliveForever: false`, if
  /// this returns `null`, the resolving binding supplies a private default key:
  /// repeated resolutions of the same `T` reuse one instance in that binding,
  /// while different bindings remain isolated. Returning `true` from
  /// [aliveForever] requires this method to return a non-null key.
  ///
  /// By default, this returns a shared key when deprecated singleton switches
  /// are enabled, otherwise `null`.
  ///
  /// Example:
  /// ```dart
  /// @override
  /// Object? key() => 'global-counter'; // Share across app
  /// ```
  // ignore: deprecated_member_use_from_same_package
  Object? key() => singleton() ? _defaultShareId : null;

  /// Returns a tag to identify or categorize this ViewModel.
  ///
  /// Tags group related ViewModels for diagnostics and explicit batch lookup.
  /// The tag is also exposed through [ViewModel.tag].
  ///
  /// Example:
  /// ```dart
  /// @override
  /// Object? tag() => 'user-data';
  /// ```
  Object? tag() => null;

  /// Creates and returns a new instance of the ViewModel.
  ///
  /// This method is called when a new ViewModel instance is needed.
  /// It should contain the logic for constructing the ViewModel with
  /// any required dependencies or initial state.
  ///
  /// Example:
  /// ```dart
  /// @override
  /// MyViewModel build() {
  ///   return MyViewModel(initialData: fetchInitialData());
  /// }
  /// ```
  T build();

  /// Stable source identity used by debug collision diagnostics.
  ///
  /// The default is the concrete factory type, so rebuilding with another
  /// instance of the same factory class does not produce a false warning.
  /// Stateful factories may override this and include the state that changes
  /// their builder's meaning.
  Object get debugSource => runtimeType;

  /// (Deprecated) Returns `true` if this factory should create singleton
  /// instances. Use [key] instead.
  ///
  /// Kept for migration safety: removing this API can cause a silent behavior
  /// change in older factories that forgot `@override`.
  @Deprecated('Use key() instead. '
      'singleton() will be removed in a future major release.')
  bool singleton() => false;

  /// Returns `true` to keep the instance alive when no bindings remain.
  ///
  /// This is an explicit lifetime guarantee, not a best-effort cache hint.
  /// Implementations that return `true` must also return a non-null [key].
  /// The exceptional path is a deliberate force recycle via `recycle` (or a
  /// complete test-runtime reset), which still disposes the instance.
  bool aliveForever() => false;
}

/// Abstract interface for observing ViewModel lifecycle events.
///
/// Implement this interface to receive callbacks when ViewModels are created,
/// watched, unwatched, or disposed. This is useful for logging, analytics,
/// debugging, or other cross-cutting concerns.
///
/// Example:
/// ```dart
/// class LoggingLifecycle extends ViewModelLifecycle {
///   @override
///   void onCreate(ViewModel viewModel, InstanceArg arg) {
///     print('ViewModel created: ${viewModel.runtimeType}');
///   }
///
///   @override
///   void onDispose(ViewModel viewModel, InstanceArg arg) {
///     print('ViewModel disposed: ${viewModel.runtimeType}');
///   }
/// }
/// ```
abstract class ViewModelLifecycle {
  /// Called when a ViewModel instance is created.
  ///
  /// Parameters:
  /// - [viewModel]: The newly created ViewModel
  /// - [arg]: Creation arguments including key, tag, and other metadata
  void onCreate(ViewModel viewModel, InstanceArg arg) {}

  /// Called when a new binding is added to a ViewModel.
  ///
  /// Parameters:
  /// - [viewModel]: The ViewModel being bound
  /// - [arg]: Instance arguments
  /// - [bindingId]: Unique identifier for the new binding
  void onBind(ViewModel viewModel, InstanceArg arg, String bindingId) {}

  /// Called when a binding is removed from a ViewModel.
  ///
  /// Parameters:
  /// - [viewModel]: The ViewModel being unbound
  /// - [arg]: Instance arguments
  /// - [bindingId]: Unique identifier for the removed binding
  void onUnbind(ViewModel viewModel, InstanceArg arg, String bindingId) {}

  /// Called when a ViewModel is disposed.
  ///
  /// Parameters:
  /// - [viewModel]: The ViewModel being disposed
  /// - [arg]: Instance arguments
  void onDispose(ViewModel viewModel, InstanceArg arg) {}
}
