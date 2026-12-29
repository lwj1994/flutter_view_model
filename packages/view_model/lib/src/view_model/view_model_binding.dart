library;

import 'dart:collection';

import 'package:flutter/foundation.dart';
// ignore: unnecessary_import
import 'package:meta/meta.dart' show internal;
import 'package:view_model/src/get_instance/auto_dispose.dart';
import 'package:view_model/src/get_instance/manager.dart';
import 'package:view_model/src/get_instance/store.dart';
import 'package:view_model/src/log.dart';
import 'package:view_model/src/view_model/binding_zone.dart';
import 'package:view_model/src/view_model/construction_transaction.dart';
import 'package:view_model/src/view_model/pause_aware.dart';
import 'package:view_model/src/view_model/pause_provider.dart';
import 'package:view_model/src/view_model/spec.dart';
import 'package:view_model/src/view_model/util.dart';
import 'package:view_model/src/view_model/config.dart';
import 'package:view_model/src/view_model/view_model.dart';
import 'package:view_model/src/view_model/update_transaction.dart';

import 'state_store.dart';

/// Whether two arguments can be compared by value. Closures, collections and
/// other objects may be rebuilt on every call without meaning anything new, and
/// NaN differs even from itself.
bool _isPlainValue(Object? value) =>
    value == null ||
    value is String ||
    value is num && !value.isNaN ||
    value is bool ||
    value is Enum ||
    value is DateTime ||
    value is Duration ||
    value is Uri ||
    value is BigInt ||
    value is Symbol;

/// [Error.safeToString] prints most plain values as `Instance of 'X'`, so it is
/// only the fallback for an enum whose own `toString` throws.
String _describePlainValue(Object? value) {
  if (value is String) return Error.safeToString(value);
  try {
    return '$value';
  } catch (_) {
    return Error.safeToString(value);
  }
}

/// One `listen*` registration, attached to one ViewModel generation at a time.
class _BindingSubscription {
  _BindingSubscription(this._attach);

  final Function() Function(ViewModel viewModel) _attach;
  final int _resetCount = instanceManager.resetCount;
  ViewModel? _viewModel;
  Function()? _remove;

  /// Whether `ViewModel.reset()` ended the runtime it was registered in.
  bool get isObsolete => _resetCount != instanceManager.resetCount;

  bool isAttachedTo(ViewModel viewModel) => identical(_viewModel, viewModel);

  /// Moves to [viewModel] from the generation it is attached to, if any.
  void attachTo(ViewModel viewModel) {
    if (isAttachedTo(viewModel)) return;
    detach();
    _viewModel = viewModel;
    _remove = _attach(viewModel);
  }

  void detach() {
    final remove = _remove;
    _viewModel = null;
    _remove = null;
    remove?.call();
  }
}

/// Interface that exposes helpers to access ViewModels from widgets.
///
/// `ViewModelBinding` connects the ViewModel system with the Widget tree.
///
/// Provides methods to create or fetch ViewModels, optionally listening
/// to their changes to rebuild the widget. All methods are generic on
/// `VM extends ViewModel`.
abstract interface class ViewModelBindingInterface {
  /// Creates or fetches a `VM` and listens for its changes.
  ///
  /// Requires a `factory` to build the instance when absent. The widget
  /// will rebuild whenever the ViewModel notifies its listeners.
  VM watch<VM extends ViewModel>(ViewModelFactory<VM> factory);

  /// Fetches an existing `VM` by `key` or `tag` and listens for changes.
  ///
  /// Does not create new instances. The widget will rebuild when the
  /// ViewModel notifies listeners.
  ///
  /// Uses the same lookup rules as [readCached]. Without a key or tag, returns
  /// the most recently created instance of this type still in the cache.
  VM watchCached<VM extends ViewModel>({
    Object? key,
    Object? tag,
  });

  /// Creates or fetches a `VM` without listening for changes.
  ///
  /// Use this to call methods or read properties without triggering a
  /// widget rebuild.
  VM read<VM extends ViewModel>(ViewModelFactory<VM> factory);

  /// Reads an existing `VM` by `key` or `tag` without listening.
  ///
  /// Does not create new instances and does not cause the widget to
  /// rebuild when the ViewModel changes.
  ///
  /// Prefer [read] or [watch] with a spec for normal dependency resolution.
  /// A [key] takes priority. If it misses and a [tag] is provided, returns the
  /// newest matching instance. With neither [key] nor [tag], returns the newest
  /// instance of this VM type still present in the shared cache.
  ///
  /// Newest means most recently created, not most recently accessed. Reading
  /// an older instance does not change the order; creating or recycling an
  /// instance can change the next lookup result. Lookups without a key or tag
  /// remain supported and do not print a deprecation warning.
  /// A tag with multiple matches triggers a debug ambiguity warning; use
  /// [readCachesByTag] to retrieve all matches.
  VM readCached<VM extends ViewModel>({
    Object? key,
    Object? tag,
  });

  /// Fetches all existing `VM` instances with the given `tag` and listens for
  /// their changes.
  ///
  /// Does not create new instances. The binding will rebuild when any matched
  /// ViewModel notifies listeners.
  List<VM> watchCachesByTag<VM extends ViewModel>(Object tag);

  /// Reads all existing `VM` instances with the given `tag` without listening.
  ///
  /// Does not create new instances. Matched ViewModels still bind to the
  /// current binding for lifecycle cleanup, but their `notifyListeners()`
  /// calls do not trigger rebuilds.
  List<VM> readCachesByTag<VM extends ViewModel>(Object tag);

  /// Safe version of `watchCached` that returns `null` when not
  /// found.
  ///
  /// Useful when a ViewModel might be optional and absence should not
  /// throw.
  ///
  /// Uses the same lookup rules as [readCached]. Without a key or tag, returns
  /// the most recently created instance of this type still in the cache.
  VM? maybeWatchCached<VM extends ViewModel>({
    Object? key,
    Object? tag,
  });

  /// Safe version of `readCached` that returns `null` when not
  /// found.
  ///
  /// Reads the cached ViewModel without listening and avoids throwing
  /// when the instance does not exist.
  ///
  /// Uses the same lookup rules as [readCached]. With neither [key] nor [tag],
  /// returns the newest instance of this type still in the cache, by creation
  /// order. This supported lookup does not print a deprecation warning.
  VM? maybeReadCached<VM extends ViewModel>({
    Object? key,
    Object? tag,
  });

  /// Listens to a `VM` built by the given factory.
  ///
  /// The listener is automatically cleaned up when this binding is disposed.
  /// For a manual disposer, call `ViewModel.listen(...)` on the instance.
  ///
  /// After [recycle], the listener follows the replacement as soon as this
  /// binding resolves the same type and key again. A binding that only listens
  /// must call [read] with the spec to follow it.
  void listen<VM extends ViewModel>(
    ViewModelFactory<VM> factory, {
    required VoidCallback onChanged,
  });

  void listenState<VM extends StateViewModel<S>, S>(
    ViewModelFactory<VM> factory, {
    required void Function(S previous, S state) onChanged,
  });

  /// Listens to a selected state value.
  ///
  /// Comparison uses the local [equals] rule when provided, then
  /// [ViewModelConfig.equals] when configured, and otherwise falls back to
  /// `==`.
  void listenStateSelect<VM extends StateViewModel<S>, S, R>(
    ViewModelFactory<VM> factory, {
    required R Function(S state) selector,
    bool Function(R previous, R current)? equals,
    required void Function(R previous, R current) onChanged,
  });

  /// Danger: force-disposes the shared instance and removes every owner,
  /// including owners in other widgets or bindings. This also disposes an
  /// `aliveForever` instance. Do not use this as a routine lifecycle API;
  /// call it only when the global effect is intentional and understood.
  ///
  /// Every consumer must resolve the ViewModel through a getter rather than
  /// retaining it in a field. After recycling, the old object is disposed;
  /// the next getter evaluation follows the normal cache-miss creation path.
  void recycle<VM extends ViewModel>(VM viewModel);
}

/// Common host interface for types exposing a [viewModelBinding] accessor.
///
/// This enables shared extension methods across different host types, such as
/// [ViewModel], [ViewModelStateMixin], and [ViewModelStatelessMixin].
abstract interface class ViewModelBindingHost {
  ViewModelBindingInterface get viewModelBinding;
}

/// Core abstraction for managing ViewModel lifecycle and dependency
/// injection.
///
/// [ViewModelBinding] is the foundation of the
/// `view_model` library. It provides a
/// generic mechanism for hosting and managing ViewModels independent of
/// Flutter widgets. It can be mixed into any Dart class to gain ViewModel
/// management capabilities.
///
/// ## Core Responsibilities
///
/// - **Lifecycle Management**: Automatically creates, caches, and disposes
///   ViewModels based on reference counting
/// - **Dependency Injection**: Resolves the dependencies of a ViewModel
///   through a dependency binding that belongs to that ViewModel
/// - **Pause/Resume**: Manages pause/resume lifecycle through
///   [ViewModelBindingPauseProvider]s
/// - **Update Notifications**: Provides [onUpdate] hook for responding to
///   ViewModel changes
///
/// ## Key Concepts
///
/// - **ViewModelBinding**: Generic ViewModel manager usable in any Dart class
/// - **WidgetViewModelBinding**: Specialized subclass
///   for Flutter widgets that bridges
///   [onUpdate] to `setState`
/// - **Reference Counting**: ViewModels stay alive while at least one binder
///   watches them
///
/// ## Use Cases
///
/// 1. **Background Services**: Run ViewModel logic in background tasks
///    (e.g., downloads, data sync)
/// 2. **Pure Dart Tests**: Test ViewModel interactions without `testWidgets`
/// 3. **Global Singletons**: Manage global ViewModels before app starts
/// 4. **Widget Integration**: Used internally by [ViewModelStateMixin] and
///    [ViewModelStatelessMixin]
///
/// ## Lifecycle Hooks
///
/// Override these methods to customize behavior:
/// - [onUpdate]: Called when any watched ViewModel notifies changes
/// - [onPause]: Called when the binder is paused (e.g., widget not visible)
/// - [onResume]: Called when the binder resumes (e.g., widget becomes visible)
///
/// ## Example: Custom Service Binding
///
/// ```dart
/// class DownloadService with ViewModelBinding {
///   DownloadViewModel get _downloadVM => viewModelBinding.watch(downloadSpec);
///
///   @override
///   void onUpdate() {
///     // Handle ViewModel updates (e.g., update notification)
///     print("Download progress: ${_downloadVM.progress}");
///   }
///
///   void start() {
///     _downloadVM.startQueue();
///   }
///
///   @override
///   void dispose() {
///     super.dispose(); // Automatically disposes all watched ViewModels
///   }
/// }
/// ```
///
/// ## Example: Pure Dart Testing
///
/// ```dart
/// test('Test ViewModel interactions', () {
///   final viewModelBinding = ViewModelBinding();
///   final vm = viewModelBinding.watch(counterSpec);
///
///   expect(vm.count, 0);
///   vm.increment();
///   expect(vm.count, 1);
///
///   viewModelBinding.dispose(); // Clean up
/// });
/// ```
///
/// See also:
/// - [WidgetViewModelBinding]: Specialized implementation for Flutter widgets
/// - [ViewModelStateMixin]: Mixin that uses ViewModelBinding for StatefulWidget
/// - [ViewModelBindingPauseProvider]: Interface for pause/resume providers
mixin class ViewModelBinding implements ViewModelBindingInterface {
  /// Sequence for [id]. An identity hash can repeat, and two bindings with one
  /// id would share a single ownership entry on the ViewModels they hold.
  static int _nextId = 0;

  late final String _id = _createId();
  bool _devToolsRegistered = false;

  String _createId() {
    final name = getName();
    final bindingId = "$name#${_nextId++}";
    _devToolsRegistered = true;
    ViewModel.registerBindingForDevTools(
      bindingId: bindingId,
      name: name,
      isDependencyBinding: isDependencyBinding,
      parentViewModel: devToolsParentViewModel,
    );
    return bindingId;
  }

  String get id => _id;

  /// Ensures this binding appears as a node in DevTools even without VM edges.
  @internal
  void ensureDevToolsRegistration() {
    final bindingId = id;
    assert(bindingId.isNotEmpty);
  }

  /// Whether this binding represents a parent ViewModel dependency scope.
  @internal
  bool get isDependencyBinding => false;

  /// Parent generation for an internal dependency binding, when applicable.
  @internal
  ViewModel? get devToolsParentViewModel => null;

  @protected
  // ignore: avoid_returning_this
  ViewModelBinding get viewModelBinding => this;

  /// (Deprecated) Use [viewModelBinding] instead.
  @Deprecated('Use viewModelBinding instead.')
  @protected
  ViewModelBinding get vef => viewModelBinding;

  bool _dispose = false;
  final _stackPathLocator = StackPathLocator();

  late final PauseAwareController _pauseAwareController =
      createPauseController();

  bool get isDisposed => _dispose;

  late final _instanceController = AutoDisposeInstanceController(
    onHandleDisposing: _handleInstanceChange,
    onInstanceAttaching: _validateInstanceAttachment,
    onInstanceAttached: _handleInstanceAttached,
    onInstanceDetached: _handleInstanceDetached,
    viewModelBinding: this,
  );
  final Map<ViewModel, Function()> _stateListeners = Map.identity();
  final _defaultViewModelKey = ViewModelPrivateKey();

  /// `listen*` registrations by cache identity. Unlike a getter they are not
  /// evaluated again after a recycle, so each one stays here and moves to the
  /// replacement when this binding resolves it.
  ///
  /// An overridden [viewModelBinding] resolves the instance in another binding.
  /// Until this binding holds that instance as well, the registration is kept
  /// under null, where no unbind or recycle reaches it: it lasts as long as the
  /// instance keeps its listeners.
  final Map<(Type, Object?)?, List<_BindingSubscription>> _subscriptions = {};
  final Map<(Type, Object), Object> _factorySources = {};
  final Map<ViewModel, (Type, Object)> _factoryIdentities = Map.identity();

  /// Spec arguments each unkeyed instance was built from, for debug warnings.
  /// Emptied once an instance has been reported. They belong to the instance:
  /// another binding can keep it while this one releases and resolves it again.
  static final Expando<List<Object?>> _factoryArguments = Expando();

  /// Handles this binding already owns directly, by resolved type and key.
  ///
  /// A spec resolution that hits this map skips the Store round trip: the
  /// direct bind, ref and handle listener it would add already exist.
  /// Entries are removed when the handle is detached, recycled or disposed.
  final Map<(Type, Object), InstanceHandle> _resolvedHandles = {};

  void _handleInstanceChange() {
    requestViewModelBindingRefresh(this, () {
      if (!_dispose) onUpdate();
    });
  }

  @protected
  void _validateInstanceAttachment(
    InstanceHandle handle,
    ViewModel viewModel,
  ) {}

  @protected
  VoidCallback? _handleInstanceAttached(
    InstanceHandle handle,
    ViewModel viewModel,
  ) {
    if (_subscriptions.isEmpty) return null;
    _adoptSubscriptions(handle, viewModel);
    return () {
      final subscriptions = _subscriptions[handle.identity];
      if (subscriptions == null) return;
      subscriptions.removeWhere((subscription) => subscription.isObsolete);
      // A listener told earlier about a recycle can resolve the replacement
      // before this binding has been told, so some may still be attached to the
      // recycled generation.
      for (final subscription in subscriptions.toList(growable: false)) {
        subscription.attachTo(viewModel);
      }
    };
  }

  @protected
  VoidCallback? _handleInstanceDetached(
    InstanceHandle handle,
    ViewModel viewModel,
  ) {
    _stateListeners.remove(viewModel)?.call();
    _resolvedHandles.removeWhere((_, value) => identical(value, handle));
    if (_subscriptions.isNotEmpty) _releaseSubscriptions(handle, viewModel);
    assert(() {
      final identity = _factoryIdentities.remove(viewModel);
      if (identity != null) {
        _factorySources.remove(identity);
      }
      return true;
    }());
    return null;
  }

  /// Files the registrations on [viewModel] that were made while only another
  /// binding held it.
  void _adoptSubscriptions(InstanceHandle handle, ViewModel viewModel) {
    final unowned = _subscriptions[null];
    if (unowned == null) return;
    bool isAdopted(_BindingSubscription it) => it.isAttachedTo(viewModel);
    final adopted = unowned.where(isAdopted).toList(growable: false);
    if (adopted.isEmpty) return;
    unowned.removeWhere(isAdopted);
    _subscriptions.putIfAbsent(handle.identity, () => []).addAll(adopted);
  }

  void _releaseSubscriptions(InstanceHandle handle, ViewModel viewModel) {
    final identity = handle.identity;
    final registered = _subscriptions[identity];
    if (registered == null) return;
    bool isReleased(_BindingSubscription it) => it.isAttachedTo(viewModel);
    final released = registered.where(isReleased).toList(growable: false);
    // Only a recycle can be followed by a replacement; an unbind ends them.
    if (!handle.isRecycling) {
      registered.removeWhere(isReleased);
      if (registered.isEmpty) _subscriptions.remove(identity);
    }
    for (final subscription in released) {
      subscription.detach();
    }
  }

  void _addSubscription<VM extends ViewModel>(
    ViewModelFactory<VM> factory,
    Function() Function(VM viewModel) attach,
  ) {
    // An overridden [viewModelBinding] can outlive this binding.
    _requireNotDisposed<VM>();
    final viewModel = viewModelBinding.read<VM>(factory);
    final subscription = _BindingSubscription((value) => attach(value as VM))
      ..attachTo(viewModel);
    _subscriptions
        .putIfAbsent(_cacheIdentity(viewModel), () => [])
        .add(subscription);
  }

  /// The identity under which this binding holds [viewModel], if it does.
  /// Calling `factory.key()` a second time could return another key.
  (Type, Object?)? _cacheIdentity(ViewModel viewModel) {
    for (final handle in _instanceController.instanceNotifiers) {
      if (!handle.isDisposed && identical(handle.instance, viewModel)) {
        return handle.identity;
      }
    }
    return null;
  }

  /// Called after watched ViewModels change.
  ///
  /// Override this method to read the new values or request a refresh;
  /// [WidgetViewModelBinding] calls `setState()`.
  ///
  /// One synchronous propagation calls it once, after every notification has
  /// been delivered, even when several ViewModels changed. It is called again
  /// only if the `onUpdate` of another binding then changes something this one
  /// watches; changes this method makes itself do not call it again. Use
  /// `listen`, `listenState`, or `listenStateSelect` to react to each
  /// individual change.
  ///
  /// This method is called automatically when:
  /// - A watched ViewModel calls `notifyListeners()`
  /// - A resolved ViewModel is recycled, even while the binder is paused
  /// - The binder resumes from pause with missed updates
  ///
  /// Example:
  /// ```dart
  /// @override
  /// void onUpdate() {
  ///   super.onUpdate();
  ///   badge.count = viewModelBinding.read(cartSpec).itemCount;
  /// }
  /// ```
  @mustCallSuper
  @protected
  void onUpdate() {}

  /// Called when the binder is paused.
  /// Override this to handle pause events.
  @protected
  @mustCallSuper
  void onPause() {}

  /// Called when the binder is resumed.
  /// Override this to handle resume events.
  @protected
  @mustCallSuper
  void onResume() {
    if (_takeMissedUpdates()) {
      _handleInstanceChange();
      viewModelLog("${getName()} Resume with missed updates, updated");
    }
  }

  /// Creates the PauseAwareController for this binder.
  /// Override this to provide custom pause providers.
  PauseAwareController createPauseController() {
    return PauseAwareController(
      onWidgetPause: onPause,
      onWidgetResume: onResume,
      providers: [],
      disposableProviders: [],
    );
  }

  /// Returns true if the binder is currently paused.
  bool get isPaused => _pauseAwareController.isPaused;

  /// Generates a debug-friendly name for this ViewModel binding.
  ///
  /// DevTools shows it, and debug warnings contain it. In debug mode it starts
  /// with the file, line and class of the code that created the binding, if the
  /// stack shows them. Outside debug mode it is only the runtime type.
  ///
  /// Example: `my_app/downloads/service.dart:25 main#DownloadService`
  String getName() {
    if (!kDebugMode) return "$runtimeType";

    final pathInfo = _stackPathLocator.getCurrentObjectPath();
    return pathInfo.isNotEmpty ? "$pathInfo#$runtimeType" : "$runtimeType";
  }

  /// Force-recycles a ViewModel and removes it from cache for every owner.
  ///
  /// This method manually disposes a ViewModel instance and triggers owner
  /// updates. Do not use it as a routine reset or cleanup mechanism.
  /// Call it only when you explicitly understand and accept that every owner
  /// of the shared instance will lose the old object at once.
  ///
  /// Parameters:
  /// - [vm]: The ViewModel instance to dispose and remove
  ///
  /// Example:
  /// ```dart
  /// UserViewModel get userVM => viewModelBinding.watch(fac);
  ///
  /// // Advanced escape hatch: userVM is disposed for every owner. Their next
  /// // getter evaluation resolves a newly created instance.
  /// viewModelBinding.recycle(userVM);
  /// ```
  /// Warning: this is a destructive global operation for a shared instance.
  /// It removes all owners and also disposes `aliveForever` instances. It is
  /// an escape hatch, not the normal way to release the current binding.
  /// Consumers must use getter-based resolution; a stored field would keep
  /// pointing at the disposed object instead of resolving its replacement.
  @override
  void recycle<VM extends ViewModel>(VM vm) {
    instanceManager.recycle(vm);
  }

  /// Gets an existing ViewModel by key or throws an error if not found.
  ///
  /// This is an internal method that retrieves a ViewModel from the cache.
  /// If [listen] is true, the widget will rebuild when the ViewModel changes.
  ///
  /// Parameters:
  /// - [listen]: Whether to listen for ViewModel changes
  /// - [arg]: Instance arguments containing key/tag information
  ///
  /// Throws [ViewModelError] if no matching ViewModel is found.
  VM _requireExistingViewModel<VM extends ViewModel>({
    bool listen = true,
    InstanceArg arg = const InstanceArg(),
  }) {
    final res = _instanceController.getInstance<VM>(
      factory: InstanceFactory(
        arg: arg,
      ),
    );

    if (listen) {
      _addListener(res);
    }
    return res;
  }

  /// Watches a ViewModel and rebuilds the widget when it changes.
  ///
  /// This is the primary method for accessing ViewModels in a widget.
  /// It ensures that the widget rebuilds whenever the ViewModel
  /// notifies its listeners.
  ///
  /// If the ViewModel is not already in the cache, it will be created
  /// using the provided [factory]. The lifecycle of the ViewModel is
  /// automatically managed and tied to the widget's lifecycle.
  ///
  /// Parameters:
  /// - [factory]: A [ViewModelFactory] required for creating the ViewModel if
  ///   it doesn't exist.
  ///
  /// Returns the ViewModel instance.
  ///
  /// Throws a [ViewModelError] if the widget has been disposed.
  ///
  /// Example:
  /// ```dart
  /// class _MyWidgetState extends State<MyWidget> with ViewModelStateMixin {
  ///   CounterViewModel get _viewModel => viewModelBinding.watch(counterSpec);
  ///
  ///   @override
  ///   Widget build(BuildContext context) {
  ///     return Text('Count: ${_viewModel.count}');
  ///   }
  /// }
  /// ```
  VM watch<VM extends ViewModel>(
    ViewModelFactory<VM> factory,
  ) {
    final viewModel = _getViewModel<VM>(
      factory: factory,
      listen: true,
    );

    return viewModel;
  }

  /// Watches a cached ViewModel and rebuilds the widget when it changes.
  ///
  /// This method retrieves an already-created ViewModel from the cache using
  /// its [key] or [tag]. It does not create new instances.
  ///
  /// The widget will rebuild whenever the ViewModel notifies its listeners.
  /// Uses the same lookup rules as [readCached]. Without a key or tag, returns
  /// the most recently created instance of this type still in the cache.
  ///
  /// Parameters:
  /// - [key]: The unique key used to find the ViewModel.
  /// - [tag]: The tag used to find the ViewModel.
  ///
  /// Returns the cached ViewModel instance.
  ///
  /// Throws a [ViewModelError] if no matching ViewModel is found in the cache.
  VM watchCached<VM extends ViewModel>({
    Object? key,
    Object? tag,
  }) {
    final viewModel = _getViewModel<VM>(
      arg: InstanceArg(
        key: key,
        tag: tag,
      ),
      listen: true,
    );

    return viewModel;
  }

  /// Reads a ViewModel without listening for its changes.
  ///
  /// This method is used to access a ViewModel to call its methods or read its
  /// properties without causing the widget to rebuild when the
  /// ViewModel changes.
  ///
  /// If the ViewModel is not already in the cache, it will be created using
  /// the provided [factory].
  ///
  /// Parameters:
  /// - [factory]: A [ViewModelFactory] required for creating the ViewModel if
  ///   it doesn't exist.
  ///
  /// Returns the ViewModel instance.
  ///
  /// Throws a [ViewModelError] if the widget has been disposed.
  ///
  /// Example:
  /// ```dart
  /// void _onButtonPressed() {
  ///   final vm = viewModelBinding.read(counterSpec);
  ///   vm.performAction(); // This will not trigger a rebuild.
  /// }
  /// ```
  VM read<VM extends ViewModel>(
    ViewModelFactory<VM> factory,
  ) {
    final viewModel = _getViewModel<VM>(
      factory: factory,
      listen: false,
    );

    return viewModel;
  }

  /// Reads a cached ViewModel without listening for its changes.
  ///
  /// This method retrieves an already-created ViewModel from the cache using
  /// its [key] or [tag]. It does not create new instances and does not cause
  /// the widget to rebuild when the ViewModel changes.
  ///
  /// Prefer [read] or [watch] with a spec for normal dependency resolution.
  /// A [key] takes priority. If it misses and a [tag] is provided, returns the
  /// newest matching instance. With neither [key] nor [tag], returns the newest
  /// instance of this VM type still present in the shared cache.
  ///
  /// Newest means most recently created, not most recently accessed. Reading
  /// an older instance does not change the order; creating or recycling an
  /// instance can change the next lookup result. Lookups without a key or tag
  /// remain supported and do not print a deprecation warning.
  /// A tag with multiple matches triggers a debug ambiguity warning; use
  /// [readCachesByTag] to retrieve all matches.
  ///
  /// Parameters:
  /// - [key]: The unique key used to find the ViewModel.
  /// - [tag]: The tag used to find the ViewModel.
  ///
  /// Returns the cached ViewModel instance.
  ///
  /// Throws a [ViewModelError] if no matching ViewModel is found in the cache.
  VM readCached<VM extends ViewModel>({
    Object? key,
    Object? tag,
  }) {
    final viewModel = _getViewModel<VM>(
      arg: InstanceArg(
        key: key,
        tag: tag,
      ),
      listen: false,
    );

    return viewModel;
  }

  List<VM> watchCachesByTag<VM extends ViewModel>(Object tag) {
    final res = _instanceController.getInstancesByTag<VM>(tag);
    for (final vm in res) {
      _addListener(vm);
    }
    return res;
  }

  List<VM> readCachesByTag<VM extends ViewModel>(Object tag) {
    return _instanceController.getInstancesByTag<VM>(tag);
  }

  void _requireNotDisposed<VM extends ViewModel>() {
    if (!isDisposed) return;
    throw ViewModelError("Cannot get $VM: "
        "ViewModelBinding(${getName()}) is already disposed.");
  }

  VM _getViewModel<VM extends ViewModel>({
    ViewModelFactory<VM>? factory,
    InstanceArg arg = const InstanceArg(),
    bool listen = true,
  }) {
    // ensure getName call
    if (kDebugMode) {
      getName();
    }
    _requireNotDisposed<VM>();
    if (VM == ViewModel || VM == dynamic) {
      throw ViewModelError("VM must extends ViewModel");
    }
    // Only a key miss permits fallback. Attachment errors must propagate.
    if (arg.key != null &&
        ((factory == null && arg.tag == null) ||
            instanceManager.containsKey<VM>(arg.key!))) {
      return _requireExistingViewModel<VM>(
        arg: InstanceArg(key: arg.key),
        listen: listen,
      );
    }

    // factory
    if (factory != null) {
      return _createViewModel<VM>(
        factory: factory,
        listen: listen,
      );
    }

    // fallback to find newly created by tag
    return _requireExistingViewModel<VM>(
        arg: InstanceArg(
          tag: arg.tag,
        ),
        listen: listen);
  }

  /// Creates a new ViewModel using the provided factory.
  ///
  /// This internal method handles ViewModel creation and caching.
  /// If [listen] is true, the widget will rebuild when the ViewModel changes.
  /// Sets up dependency resolver callback to support multi-level dependencies.
  ///
  /// Parameters:
  /// - [factory]: The factory to create the ViewModel
  /// - [listen]: Whether to listen for ViewModel changes
  ///
  /// Returns the created ViewModel instance.
  ///
  /// Throws [ViewModelError] if the widget has been disposed.
  VM _createViewModel<VM extends ViewModel>({
    required ViewModelFactory<VM> factory,
    bool listen = true,
  }) {
    if (_dispose) {
      throw ViewModelError("state is disposed");
    }
    final configuredKey = factory.key();
    final aliveForever = factory.aliveForever();
    if (configuredKey == null && aliveForever) {
      throw ViewModelError(
        'An aliveForever ViewModel must use an explicit key. '
        'aliveForever retains the instance after ownership reaches zero, so '
        'an unkeyed binding-private identity would not be globally reachable.',
      );
    }
    final Object key = configuredKey ?? _defaultViewModelKey;
    final identity = (VM, key);
    final VM res;
    final cached = _resolvedHandles[identity];
    if (cached != null && _ownsResolvedHandle(cached)) {
      // Cache hit already owned by this binding: the Store would only repeat
      // idempotent bind/addRef/listener registration, so skip it.
      res = cached.instance as VM;
    } else {
      final tag = factory.tag();
      // One propagation: a constructor can change a ViewModel that a binding
      // watches, whose refresh may resolve this one and has to find it.
      InstanceHandle<VM> resolve() => runInViewModelUpdateTransaction(
            () => runWithBinding(
              () {
                // The controller performs bind + addRef + handle listener.
                return _instanceController.getHandle<VM>(
                  factory: InstanceFactory<VM>(
                    arg: InstanceArg(
                      key: key,
                      tag: tag,
                      aliveForever: aliveForever,
                    ),
                    builder: factory.build,
                  ),
                );
              },
              viewModelBinding,
            ),
          );
      var handle = resolve();
      // Such a refresh can also release or recycle this one, or dispose this
      // binding. Once is enough, unless every refresh does it.
      if (!isDisposed && !_holds(handle)) handle = resolve();
      _requireNotDisposed<VM>();
      if (!_holds(handle)) {
        throw ViewModelError('$VM was released while it was being resolved.');
      }
      res = handle.instance;
      _resolvedHandles[identity] = handle;
    }

    assert(() {
      _recordFactoryResolution<VM>(factory, key);
      _factoryIdentities[res] = identity;
      if (configuredKey == null) _checkFactoryArguments<VM>(factory, res);
      return true;
    }());

    if (listen) {
      _addListener(res);
    }
    return res;
  }

  /// The instance itself can be disposed: a builder may return one object to
  /// several handles, and the first one that ends disposes it.
  bool _holds(InstanceHandle handle) =>
      !handle.isDisposed && handle.containsDirectBinding(id);

  bool _ownsResolvedHandle(InstanceHandle handle) {
    if (!_holds(handle) || handle.isRecycling || instanceManager.isResetting) {
      return false;
    }
    final instance = handle.instance;
    return instance is ViewModel &&
        !instance.isDisposed &&
        instance.refHandler.hasDirectRef(this);
  }

  void _recordFactoryResolution<VM extends ViewModel>(
    ViewModelFactory<VM> factory,
    Object key,
  ) {
    assert(() {
      final identity = (VM, key);
      final source = factory.debugSource;
      final previous = _factorySources[identity];
      if (previous != null && !identical(previous, source)) {
        debugPrint(
          'view_model warning: Different factory sources resolved the same '
          '$VM + key ${Error.safeToString(key)} in binding $id. The cached '
          'instance is reused and the later builder will not run. Give each '
          'spec an explicit, distinct key.',
        );
      }
      _factorySources.putIfAbsent(identity, () => source);
      return true;
    }());
  }

  /// Warns once per instance when an unkeyed spec is called with other plain
  /// values than the ones its cached instance was built from.
  void _checkFactoryArguments<VM extends ViewModel>(
    ViewModelFactory<VM> factory,
    VM viewModel,
  ) {
    final arguments =
        (factory is ViewModelSpec<VM> ? factory.debugArguments : null) ??
            const [];
    final built = _factoryArguments[viewModel] ??= [
      // The instance can outlive the page that a closure belongs to.
      for (final argument in arguments)
        _isPlainValue(argument) ? argument : const Object(),
    ];
    if (built.length != arguments.length) return;
    for (var i = 0; i < built.length; i++) {
      // Checked first, so that the `==` of other objects never runs here.
      if (!_isPlainValue(built[i]) ||
          !_isPlainValue(arguments[i]) ||
          built[i] == arguments[i]) {
        continue;
      }
      _factoryArguments[viewModel] = const [];
      debugPrint(
        'view_model warning: $VM was built with '
        '${_describePlainValue(built[i])} but is now requested with '
        '${_describePlainValue(arguments[i])} in binding $id. The spec has no '
        'key, so the first instance is reused and the new argument is '
        'ignored. Derive the key from the arguments, for example '
        '"key: (id) => id", to get one instance per value.',
      );
      return;
    }
  }

  bool _hasMissedUpdates = false;

  /// Whether updates were missed while paused. A caller that gets true has to
  /// refresh; the next [onResume] no longer does.
  bool _takeMissedUpdates() {
    final missed = _hasMissedUpdates;
    _hasMissedUpdates = false;
    return missed;
  }

  /// Ends the pause of [provider] in the frame that shows the host again. Its
  /// resume event arrives after that frame, which would still build the host
  /// with [isPaused] true.
  ///
  /// Returns whether that frame has to build the host: it missed updates, and
  /// nothing else pauses it.
  @internal
  bool resumeInFrame(ViewModelBindingPauseProvider provider) {
    final missed = _takeMissedUpdates();
    _pauseAwareController.resumeNow(provider);
    if (!missed || !isPaused) return missed;
    // Another provider still pauses the host, and refreshes it when it ends.
    _hasMissedUpdates = true;
    return false;
  }

  /// Adds a listener to a ViewModel for automatic widget rebuilding.
  ///
  /// This internal method sets up the connection between a ViewModel and
  /// the widget's setState method. It ensures that the widget rebuilds
  /// when the ViewModel notifies listeners.
  ///
  /// The method includes safety checks to prevent rebuilds after disposal
  /// and waits for the widget to be mounted before triggering rebuilds.
  ///
  /// Parameters:
  /// - [res]: The ViewModel to listen to
  void _addListener(ViewModel res) {
    if (_stateListeners.containsKey(res)) return;
    void refresh() {
      if (_dispose) return;
      // A listener that ran later may have released it.
      _stateListeners.containsKey(res) ? onViewModelUpdate(res) : onUpdate();
    }

    _stateListeners[res] = res.listen(onChanged: () {
      if (_dispose) return;
      // When paused, ignore updates; we'll blindly refresh on resume.
      if (_pauseAwareController.isPaused) {
        _hasMissedUpdates = true;
        viewModelLog(
          "${getName()} is paused, delay rebuild",
        );
        return;
      }
      // Dependency notifications can drive explicit business listeners on
      // the parent. Only coalesce root invalidations; dropping a dependency
      // path here can leave those listeners with an intermediate value.
      if (isDependencyBinding) {
        onViewModelUpdate(res);
      } else {
        requestViewModelBindingRefresh(this, refresh);
      }
    });
  }

  /// Source-aware hook for updates emitted by a watched ViewModel.
  ///
  /// When several watched ViewModels change in one synchronous propagation,
  /// [viewModel] is the first of them.
  @protected
  void onViewModelUpdate(ViewModel viewModel) {
    onUpdate();
  }

  /// Attempts to watch a ViewModel, returning null if not found.
  ///
  /// This is a safe version of [watchCached] that returns null instead
  /// of throwing an exception when no matching ViewModel is found.
  ///
  /// Parameters:
  /// - [key]: Unique key for sharing ViewModel instances
  /// - [tag]: Tag to identify ViewModel instances
  ///
  /// Returns the ViewModel instance or null if not found.
  ///
  /// Example:
  /// ```dart
  /// final vm = viewModelBinding.maybeWatchCached<MyViewModel>(
  ///   key: 'optional-key',
  /// );
  /// if (vm != null) {
  ///   // Use the ViewModel
  /// }
  /// ```
  VM? maybeWatchCached<VM extends ViewModel>({
    Object? key,
    Object? tag,
  }) {
    try {
      return watchCached(
        key: key,
        tag: tag,
      );
    } on ViewModelError {
      return null;
    }
  }

  /// Executes an action for all created ViewModels.
  @internal
  void performForAllViewModels(void Function(ViewModel viewModel) action) {
    _instanceController.performForAllInstances(action);
  }

  /// Called when the host widget or element attaches to the tree.
  /// Reserved for future setup steps. No-op currently.
  void init() {
    if (kDebugMode) {
      ensureDevToolsRegistration();
    }
  }

  void unbind(Object viewModel) {
    _instanceController.unbindInstance(viewModel);
  }

  void addPauseProvider(ViewModelBindingPauseProvider provider) {
    _pauseAwareController.addProvider(provider);
  }

  void removePauseProvider(ViewModelBindingPauseProvider provider) {
    _pauseAwareController.removeProvider(provider);
  }

  @mustCallSuper
  void dispose() {
    if (_dispose) return;
    _dispose = true;
    for (final removeListener in _stateListeners.values.toList()) {
      try {
        removeListener.call();
      } catch (e, stack) {
        reportViewModelError(e, stack, ErrorType.dispose,
            'ViewModelBinding watch listener dispose error');
      }
    }
    _stateListeners.clear();
    _resolvedHandles.clear();
    _factorySources.clear();
    _factoryIdentities.clear();
    // Run listener cleanup callbacks before disposing the instance controller,
    // to avoid listener callbacks firing during the disposal cascade.
    final subscriptions = [
      for (final registered in _subscriptions.values) ...registered,
    ];
    _subscriptions.clear();
    for (final subscription in subscriptions) {
      try {
        subscription.detach();
      } catch (e, stack) {
        reportViewModelError(e, stack, ErrorType.dispose,
            'ViewModelBinding dispose listener error');
      }
    }
    try {
      _pauseAwareController.dispose();
    } catch (e, stack) {
      reportViewModelError(e, stack, ErrorType.dispose,
          'ViewModelBinding pauseController dispose error');
    }
    try {
      _instanceController.dispose();
    } catch (e, stack) {
      reportViewModelError(e, stack, ErrorType.dispose,
          'ViewModelBinding instanceController dispose error');
    }
    if (_devToolsRegistered) {
      ViewModel.disposeBindingForDevTools(_id);
    }
  }

  @override
  void listen<VM extends ViewModel>(
    ViewModelFactory<VM> factory, {
    required VoidCallback onChanged,
  }) {
    _addSubscription(factory, (vm) => vm.listen(onChanged: onChanged));
  }

  @override
  void listenState<VM extends StateViewModel<S>, S>(
    ViewModelFactory<VM> factory, {
    required void Function(S previous, S state) onChanged,
  }) {
    _addSubscription(factory, (vm) => vm.listenState(onChanged: onChanged));
  }

  @override
  void listenStateSelect<VM extends StateViewModel<S>, S, R>(
    ViewModelFactory<VM> factory, {
    required R Function(S state) selector,
    bool Function(R previous, R current)? equals,
    required void Function(R previous, R current) onChanged,
  }) {
    _addSubscription(
      factory,
      (vm) => vm.listenStateSelect(
        onChanged: onChanged,
        selector: selector,
        equals: equals,
      ),
    );
  }

  /// Safely queries the existing cache and returns `null` when not found.
  ///
  /// Uses the same lookup rules as [readCached]. With neither [key] nor [tag],
  /// returns the newest instance of this type still in the cache, by creation
  /// order. This supported lookup does not print a deprecation warning.
  @override
  VM? maybeReadCached<VM extends ViewModel>({Object? key, Object? tag}) {
    try {
      return readCached(key: key, tag: tag);
    } on ViewModelError {
      // Expected: ViewModel not found in cache, return null as documented.
      return null;
    }
  }
}

/// Identity token for one committed parent-child edge. A reentrant release
/// and re-resolution must not let cleanup of the old edge remove the new one.
class _DependencyEdge {
  _DependencyEdge(this.viewModel);
  final ViewModel viewModel;
}

/// Stable lifecycle and identity scope owned by one parent ViewModel object.
///
/// Its private default key gives unkeyed children a parent-generation identity.
/// The scope itself keeps children alive for at least the parent's lifetime,
/// while root owner additions/removals are mirrored with source-aware refs so
/// diagnostics and lifecycle callbacks stay current without accidental
/// unbinding across direct or multi-parent ownership paths.
@internal
class ViewModelDependencyBinding extends ViewModelBinding {
  ViewModelDependencyBinding({
    required ViewModel parent,
    required ViewModelBindingHandler parentHandler,
    required bool isBeingBuilt,
    required void Function(ViewModel dependency) onDependencyUpdate,
  })  : _parent = parent,
        _onDependencyUpdate = onDependencyUpdate {
    _propagatedOwners.addAll(
      isBeingBuilt
          ? parentHandler.constructionExternalOwners
          : parentHandler.externalOwners,
    );
    _removeOwnerListener = parentHandler.addOwnerDeltaListener(
      (revision, owner, added) =>
          _ownersChanged(parentHandler, revision, owner, added),
    );
  }

  final ViewModel _parent;
  final void Function(ViewModel dependency) _onDependencyUpdate;

  /// Root owners mirrored onto every dependency, in the parent's owner order.
  /// A linked identity set keeps membership checks and removals O(1): a shared
  /// ViewModel can be owned by thousands of list cells.
  final Set<ViewModelBinding> _propagatedOwners = LinkedHashSet.identity();

  /// Parent owner revision [_propagatedOwners] reflects; null until the first
  /// change, because construction may have used the resolving binding instead.
  int? _syncedRevision;
  final Map<InstanceHandle, _DependencyEdge> _dependencies = Map.identity();
  late final void Function() _removeOwnerListener;
  bool _dependencyDisposed = false;

  @override
  bool get isDependencyBinding => true;

  @override
  ViewModel get devToolsParentViewModel => _parent;

  @override
  bool get isDisposed => _dependencyDisposed || super.isDisposed;

  @override
  void _validateInstanceAttachment(InstanceHandle handle, ViewModel viewModel) {
    _requireAcyclicDependency(viewModel);
  }

  @override
  VoidCallback? _handleInstanceAttached(
    InstanceHandle handle,
    ViewModel viewModel,
  ) {
    final edge = _DependencyEdge(viewModel);
    _dependencies[handle] = edge;
    final resume = super._handleInstanceAttached(handle, viewModel);
    return () {
      resume?.call();
      for (final owner in _propagatedOwners.toList(growable: false)) {
        _attachOwner(handle, edge, owner);
      }
    };
  }

  @override
  VoidCallback? _handleInstanceDetached(
    InstanceHandle handle,
    ViewModel viewModel,
  ) {
    final edge = _dependencies.remove(handle);
    final owners = _propagatedOwners.toList(growable: false);
    super._handleInstanceDetached(handle, viewModel);
    return () {
      if (edge != null) {
        for (final owner in owners) {
          _detachOwner(handle, edge, owner);
        }
      }
      _notifyDependency(viewModel);
    };
  }

  @override
  void onViewModelUpdate(ViewModel viewModel) {
    _onDependencyUpdate(viewModel);
  }

  void _notifyDependency(ViewModel viewModel) {
    if (_dependencyDisposed || instanceManager.isResetting) {
      return;
    }
    _onDependencyUpdate(viewModel);
  }

  void _requireAcyclicDependency(ViewModel dependency) {
    final createsCycle = identical(dependency, _parent) ||
        (dependency.dependencyBindingIfCreated?._reaches(
              _parent,
              <ViewModelDependencyBinding>{},
            ) ??
            false);
    if (!createsCycle) return;
    throw ViewModelError(
      'Circular ViewModel dependency detected: '
      '${_parent.runtimeType} -> ${dependency.runtimeType}.',
    );
  }

  bool _reaches(
    ViewModel target,
    Set<ViewModelDependencyBinding> visited,
  ) {
    if (!visited.add(this)) return false;
    for (final edge in _dependencies.values) {
      final dependency = edge.viewModel;
      if (identical(dependency, target)) return true;
      if (dependency.dependencyBindingIfCreated?._reaches(target, visited) ??
          false) {
        return true;
      }
    }
    return false;
  }

  // Handle lifecycle changes are reported by the source-aware callbacks above.
  // Suppress the generic binding update to avoid notifying the parent twice.
  @override
  void onUpdate() {
    super.onUpdate();
  }

  void _ownersChanged(
    ViewModelBindingHandler parentHandler,
    int revision,
    ViewModelBinding? owner,
    bool added,
  ) {
    if (_dependencyDisposed) return;
    final inStep = _syncedRevision == revision - 1;
    // Record the revision before child callbacks can reenter with a newer one.
    _syncedRevision = revision;
    if (owner == null || !inStep) {
      _syncOwners(parentHandler.externalOwners);
    } else if (!owner.isDependencyBinding) {
      added ? _addOwner(owner) : _removeOwner(owner);
    }
  }

  void _addOwner(ViewModelBinding owner) {
    if (!_propagatedOwners.add(owner)) return;
    for (final entry in _dependencies.entries.toList(growable: false)) {
      _attachOwner(entry.key, entry.value, owner);
    }
  }

  void _removeOwner(ViewModelBinding owner) {
    if (!_propagatedOwners.remove(owner)) return;
    for (final entry in _dependencies.entries.toList(growable: false)) {
      if (_propagatedOwners.contains(owner)) break;
      _detachOwner(entry.key, entry.value, owner);
    }
  }

  void _syncOwners(List<ViewModelBinding> currentOwners) {
    if (_dependencyDisposed) return;
    final current = HashSet<ViewModelBinding>.identity()..addAll(currentOwners);
    final removed = _propagatedOwners
        .where((owner) => !current.contains(owner))
        .toList(growable: false);
    final added = currentOwners
        .where((owner) => !_propagatedOwners.contains(owner))
        .toList(growable: false);

    // Publish the new projection before any child callback can reenter sync.
    _propagatedOwners
      ..clear()
      ..addAll(currentOwners);
    for (final owner in removed) {
      for (final entry in _dependencies.entries.toList(growable: false)) {
        if (_propagatedOwners.contains(owner)) break;
        _detachOwner(entry.key, entry.value, owner);
      }
    }
    for (final owner in added) {
      for (final entry in _dependencies.entries.toList(growable: false)) {
        _attachOwner(entry.key, entry.value, owner);
      }
    }
  }

  void _attachOwner(
    InstanceHandle handle,
    _DependencyEdge edge,
    ViewModelBinding owner,
  ) {
    if (_dependencyDisposed ||
        handle.isDisposed ||
        handle.isRecycling ||
        edge.viewModel.isDisposed ||
        owner.isDisposed ||
        !identical(_dependencies[handle], edge) ||
        !_propagatedOwners.contains(owner)) {
      return;
    }
    handle.bindOwner(owner, source: edge);
  }

  void _detachOwner(
    InstanceHandle handle,
    _DependencyEdge edge,
    ViewModelBinding owner,
  ) {
    handle.unbindOwner(owner, source: edge);
  }

  @override
  void dispose() {
    if (_dependencyDisposed) return;
    _dependencyDisposed = true;
    _removeOwnerListener();
    for (final owner in _propagatedOwners.toList(growable: false)) {
      for (final entry in _dependencies.entries.toList(growable: false)) {
        _detachOwner(entry.key, entry.value, owner);
      }
    }
    _propagatedOwners.clear();
    super.dispose();
    _dependencies.clear();
  }
}

extension ViewModelBindingHostExtension on ViewModelBindingHost {
  VM watchViewModel<VM extends ViewModel>(
      {required ViewModelFactory<VM> factory}) {
    return viewModelBinding.watch<VM>(factory);
  }

  void listenViewModel<VM extends ViewModel>({
    required ViewModelFactory<VM> factory,
    required VoidCallback onChanged,
  }) {
    viewModelBinding.listen<VM>(factory, onChanged: onChanged);
  }

  void listenViewModelState<VM extends StateViewModel<S>, S>({
    required ViewModelFactory<VM> factory,
    required void Function(S previous, S state) onChanged,
  }) {
    viewModelBinding.listenState<VM, S>(factory, onChanged: onChanged);
  }

  void listenViewModelStateSelect<VM extends StateViewModel<S>, S, R>({
    required ViewModelFactory<VM> factory,
    required R Function(S state) selector,
    bool Function(R previous, R current)? equals,
    required void Function(R previous, R current) onChanged,
  }) {
    viewModelBinding.listenStateSelect<VM, S, R>(
      factory,
      selector: selector,
      equals: equals,
      onChanged: onChanged,
    );
  }

  /// Compatibility convenience entry point for
  /// [ViewModelBindingInterface.recycle].
  ///
  /// This is a dangerous global force-recycle operation: it removes every
  /// owner from the target instance and disposes it immediately, even when
  /// the instance is marked `aliveForever`. Its use is generally discouraged;
  /// call it only when you fully understand that every shared consumer will
  /// be affected.
  ///
  /// After recycling, the old instance passed to this method is disposed.
  /// Every consumer must resolve the ViewModel lazily through a getter that
  /// calls `watch`/`read` again on each access. This allows the next access to
  /// follow the normal cache-miss and instance-creation path. Do not retain a
  /// ViewModel in a `late final`, `final`, or similar field; that field would
  /// keep referencing the disposed object and may cause memory leaks or other
  /// errors.
  void recycleViewModel<VM extends ViewModel>(VM viewModel) {
    viewModelBinding.recycle<VM>(viewModel);
  }

  VM readViewModel<VM extends ViewModel>(
      {required ViewModelFactory<VM> factory}) {
    return viewModelBinding.read<VM>(factory);
  }

  /// Queries the existing cache without listening for changes.
  ///
  /// Uses the same lookup rules as [ViewModelBindingInterface.readCached].
  /// With neither [key] nor [tag], returns the newest instance of this type
  /// still in the cache. Creation order, rather than access order, is used.
  VM readCachedViewModel<VM extends ViewModel>({
    Object? key,
    Object? tag,
  }) {
    return viewModelBinding.readCached<VM>(
      key: key,
      tag: tag,
    );
  }

  VM watchCachedViewModel<VM extends ViewModel>({
    Object? key,
    Object? tag,
  }) {
    return viewModelBinding.watchCached<VM>(
      key: key,
      tag: tag,
    );
  }

  VM? maybeWatchCachedViewModel<VM extends ViewModel>({
    Object? key,
    Object? tag,
  }) {
    return viewModelBinding.maybeWatchCached<VM>(
      key: key,
      tag: tag,
    );
  }

  /// Safely queries the existing cache and returns `null` when not found.
  ///
  /// Uses the same lookup rules as [ViewModelBindingInterface.readCached].
  /// With neither [key] nor [tag], returns the newest instance of this type
  /// still in the cache. Creation order, rather than access order, is used.
  VM? maybeReadCachedViewModel<VM extends ViewModel>({
    Object? key,
    Object? tag,
  }) {
    return viewModelBinding.maybeReadCached<VM>(
      key: key,
      tag: tag,
    );
  }
}

/// (Deprecated) Use [ViewModelBinding] instead.
@Deprecated('Use ViewModelBinding instead.')
class Vef with ViewModelBinding {}
