/// Instance storage and lifecycle management for ViewModels.
///
/// This file provides the core storage mechanism for ViewModel instances,
/// including caching, lifecycle management, binding tracking, and automatic
/// disposal. It ensures efficient resource usage and proper cleanup.
///
/// @author luwenjie on 2025/3/25 12:14:48
library;

import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:view_model/src/log.dart';
import 'package:view_model/src/view_model/view_model.dart';
import 'package:view_model/src/view_model/view_model_binding.dart';
import 'package:view_model/src/view_model/state_store.dart';
import 'package:view_model/src/view_model/config.dart';
import 'package:view_model/src/view_model/construction_transaction.dart';
import 'package:view_model/src/view_model/update_transaction.dart';
import 'manager.dart';

/// Sentinel value for distinguishing between "not provided" and "null" in
/// copyWith methods.
class _Undefined {
  const _Undefined();
}

/// Type-specific storage for ViewModel instances.
///
/// This class manages all instances of a specific ViewModel type [T],
/// providing caching, lifecycle management, and automatic cleanup.
/// Each ViewModel type gets its own dedicated store instance.
///
/// Key features:
/// - Instance caching by key
/// - Automatic disposal when no bindings remain
/// - Creation time tracking for instance discovery
/// - Stream-based instance creation notifications
///
/// The store maintains a map of instances keyed by their unique identifiers
/// and automatically handles cleanup when instances are no longer needed.
abstract interface class RecyclableInstanceStore {
  bool tryRecycle(Object instance);
}

class Store<T> implements RecyclableInstanceStore {
  Store({void Function()? onStoreEmpty}) : _onStoreEmpty = onStoreEmpty;

  final void Function()? _onStoreEmpty;

  /// Stream controller for broadcasting instance creation events.
  final _streamController = StreamController<InstanceHandle<T>>.broadcast();

  /// Map of cached instances keyed by their unique identifiers.
  final Map<Object, InstanceHandle<T>> _instances = {};
  bool _disposed = false;

  /// Monotonically increasing counter for instance creation ordering.
  int _nextIndex = 0;

  bool get isEmpty => _instances.isEmpty;

  bool containsKey(Object key) => _instances.containsKey(key);

  /// Finds the most recently created instance, optionally filtered by tag.
  ///
  /// This method searches through all cached instances and returns the one
  /// with the highest creation index (most recent). If a tag is specified,
  /// only instances with matching tags are considered.
  ///
  /// Parameters:
  /// - [tag]: Optional tag to filter instances by
  ///
  /// Returns the most recent [InstanceHandle] matching the criteria,
  /// or `null` if no instances exist or match the tag.
  ///
  /// Example:
  /// ```dart
  /// // Find most recent instance of any tag
  /// final recent = store.findNewlyInstance();
  ///
  /// // Find most recent instance with specific tag
  /// final tagged = store.findNewlyInstance(tag: 'user_profile');
  /// ```
  InstanceHandle<T>? findNewlyInstance({
    Object? tag,
  }) {
    if (_disposed) {
      throw ViewModelError("Store<$T> has been disposed.");
    }
    // Single O(n) scan for the highest creation index. Deliberately not a
    // cached maximum: removing the newest handle would invalidate it.
    InstanceHandle<T>? newest;
    for (final handle in _instances.values) {
      if (tag != null && handle.arg.tag != tag) continue;
      if (newest == null || handle.index > newest.index) {
        newest = handle;
      }
    }
    return newest;
  }

  /// Counts cached instances, optionally filtered by [tag].
  int countInstances({Object? tag}) {
    if (tag == null) return _instances.length;
    var count = 0;
    for (final handle in _instances.values) {
      if (handle.arg.tag == tag) count++;
    }
    return count;
  }

  List<InstanceHandle<T>> getInstancesByTag(Object tag) {
    if (_disposed) {
      throw ViewModelError("Store<$T> has been disposed.");
    }
    if (_instances.isEmpty) return [];
    final List<InstanceHandle<T>> result = [];
    for (final handle in _instances.values) {
      if (handle.arg.tag == tag) {
        result.add(handle);
      }
    }
    result.sort((a, b) => b.index.compareTo(a.index));
    return result;
  }

  /// Sets up disposal listening for an instance handle.
  ///
  /// This method registers a listener on the instance handle to automatically
  /// remove it from the store when it's disposed. This ensures proper cleanup
  /// and prevents memory leaks.
  ///
  /// Parameters:
  /// - [notifier]: The instance handle to monitor for disposal
  void _listenDispose(InstanceHandle<T> notifier) {
    void onNotify() {
      if (identical(_instances[notifier.arg.key], notifier)) {
        _instances.remove(notifier.arg.key);
      }
      notifier.removeListener(onNotify);
      // A builder that released the last instance still adds its own one here.
      if (_instances.isEmpty && !isConstructingViewModel(T)) {
        _onStoreEmpty?.call();
      }
    }

    notifier.addListener(onNotify);
  }

  /// Gets or creates an instance handle based on the factory configuration.
  ///
  /// This is the core method for instance management. It handles both retrieval
  /// of existing cached instances and creation of new ones. The method also
  /// manages binding registration for lifecycle tracking.
  ///
  /// Process:
  /// 1. Generate or use provided key for instance identification
  /// 2. Check cache for existing instance with the key
  /// 3. If found, optionally add new binding and return cached instance
  /// 4. If not found, create new instance using factory builder
  /// 5. Cache the new instance and set up disposal monitoring
  ///
  /// Parameters:
  /// - [factory]: Factory configuration containing builder and arguments
  ///
  /// Returns an [InstanceHandle] for the requested instance.
  ///
  /// Throws [ViewModelError] if no cached instance exists and no
  /// builder is provided.
  InstanceHandle<T> getNotifier({
    required InstanceFactory<T> factory,
    void Function(InstanceHandle<T>)? onResolve,
  }) {
    if (_disposed) {
      throw ViewModelError("Store<$T> has been disposed.");
    }
    if (factory.arg.aliveForever && factory.arg.key == null) {
      throw ViewModelError(
        'An aliveForever instance must use an explicit key.',
      );
    }
    final realKey = factory.arg.key ?? ViewModelPrivateKey();
    final bindingId = factory.arg.bindingId;
    final arg = factory.arg.copyWith(
      key: realKey,
    );
    // cache
    if (_instances.containsKey(realKey) && _instances[realKey] != null) {
      final notifier = _instances[realKey]!;
      // `bind` is source-aware. Even when this id is already present through
      // a parent dependency edge, the direct binding still needs its own
      // source so either relationship can be released independently.
      if (onResolve != null) {
        onResolve(notifier);
      } else {
        notifier.bind(bindingId);
      }
      return notifier;
    }

    if (factory.builder == null) {
      throw ViewModelError("${T} factory == null and cache is null");
    }

    // Build and initialize the handle in one construction transaction. A
    // failed builder releases dependency scopes created before the error and
    // leaves no partially cached instance behind. An onCreate error is only
    // reported: the constructed instance is cached and stays in use.
    final create = runInViewModelConstruction<InstanceHandle<T>>(
      type: T,
      key: realKey,
      isImplicit: realKey is ViewModelPrivateKey,
      body: () {
        final instance = factory.builder!();
        if (_disposed) {
          _disposeInstance(instance, arg);
          throw ViewModelError(
            'Cannot create $T because its Store was disposed while the factory '
            'builder was running (for example by ViewModel.reset()). '
            'The new instance was disposed and was not cached.',
          );
        }

        return InstanceHandle<T>(
          instance: instance,
          arg: arg,
          index: _nextIndex++,
          bindOnCreate: onResolve == null,
        );
      },
    );
    if (_disposed) {
      create.onDispose();
      throw ViewModelError(
        'Cannot create $T because its Store was disposed while instance '
        'creation was in progress (for example by '
        'ViewModel.reset()). The new instance was disposed and was '
        'not cached.',
      );
    }
    _instances[realKey] = create;
    _streamController.add(create);
    _listenDispose(create);
    try {
      onResolve?.call(create);
    } catch (_) {
      // Only this cache-miss generation is tentative. Existing shared handles
      // and sources installed by a reentrant owner must remain intact.
      if (!create.isDisposed && create.bindingIds.isEmpty) {
        create.unbindAll(force: true);
      }
      rethrow;
    }
    return create;
  }

  /// Force-recycles the handle that currently owns [t].
  void recycle(T t) {
    if (_disposed) {
      throw ViewModelError("Store<$T> has been disposed.");
    }
    final find = _instances.values.firstWhere(
      (handle) => identical(handle.instance, t),
      orElse: () => throw ViewModelError(
        'Cannot recycle $T instance. Instance not found in store.',
      ),
    );
    find.unbindAll(force: true);
  }

  @override
  bool tryRecycle(Object instance) {
    if (_disposed) return false;
    InstanceHandle<T>? matched;
    for (final handle in _instances.values) {
      if (!handle.isDisposed && identical(handle.instance, instance)) {
        matched = handle;
        break;
      }
    }
    if (matched == null) return false;
    matched.unbindAll(force: true);
    return true;
  }

  void dispose({bool force = false}) {
    if (_disposed) return;
    _disposed = true;
    // Dispose remaining handles to ensure lifecycle callbacks are called.
    // Each handle is wrapped in try-catch so one failure doesn't skip others.
    final handles = List<InstanceHandle<T>>.of(_instances.values);
    for (final handle in handles) {
      try {
        if (force) {
          handle.unbindAll(force: true);
        } else {
          handle.onDispose();
        }
      } catch (e, stack) {
        reportViewModelError(
            e, stack, ErrorType.dispose, 'Store<$T> handle dispose error');
      }
    }
    _instances.clear();
    _streamController.close();
  }
}

/// Handle for managing a ViewModel instance and its lifecycle.
///
/// This class wraps a ViewModel instance and provides lifecycle management,
/// binding tracking, and disposal. It acts as a proxy between
/// the store and the actual ViewModel instance.
///
/// Key responsibilities:
/// - Instance lifecycle management (creation and disposal)
/// - Binding registration and removal
/// - Automatic disposal when no bindings remain
/// - Notification of lifecycle events
///
/// The handle uses [ChangeNotifier] to notify listeners of important events
/// like disposal.
class InstanceHandle<T> with ChangeNotifier {
  /// Arguments used for instance creation and identification.
  final InstanceArg arg;

  /// Active sources grouped by their externally visible binding id.
  ///
  /// A binding id can reach the same instance through more than one path
  /// (for example directly and through a parent ViewModel). Lifecycle hooks
  /// still observe a binding id only once, while the instance remains alive
  /// until the last source for that id is removed.
  final Map<String, Set<Object>> _bindingSources = {};

  /// Stable source tokens used by the legacy/direct [bind]/[unbind] pair.
  final Map<String, Object> _directBindingSources = {};

  /// One token per last-source release awaiting its lifecycle callback.
  final Map<String, Object> _pendingUnbinds = {};

  /// Unmodifiable view of active binding IDs.
  List<String> get bindingIds => List.unmodifiable(_bindingSources.keys);

  /// Returns true if [id] is in the active binding list.
  ///
  /// Prefer this over `bindingIds.contains(id)` to avoid allocating
  /// an unmodifiable list wrapper on every call.
  bool containsBinding(String id) => _bindingSources.containsKey(id);

  /// Returns true if [id] currently owns this handle through the direct
  /// [bind]/[unbind] path, independently of parent-propagated sources.
  bool containsDirectBinding(String id) =>
      _directBindingSources.containsKey(id);

  /// Creation index for ordering instances by creation time.
  final int index;

  /// Cache identity: a replacement created after a recycle has the same one.
  (Type, Object?) get identity => (T, arg.key);

  /// Gets the current ViewModel instance.
  ///
  /// Throws [ViewModelError] if the instance has been disposed.
  T get instance {
    if (_instance == null) {
      throw ViewModelError("Cannot access $T instance after disposal.");
    }
    return _instance!;
  }

  /// The actual ViewModel instance (null when disposed).
  late T? _instance;
  bool _disposed = false;
  bool _recycling = false;
  void Function()? _pendingOwnerChange;

  bool get isDisposed => _disposed;
  bool get isRecycling => _recycling;

  /// Creates a new instance handle.
  ///
  /// Parameters:
  /// - [instance]: The ViewModel instance to wrap
  /// - [arg]: Instance arguments for identification
  /// - [index]: Creation order index
  InstanceHandle({
    required T instance,
    required this.arg,
    required this.index,
    bool bindOnCreate = true,
  }) : _instance = instance {
    if (bindOnCreate) {
      onCreate(arg);
    } else {
      _notifyCreate(arg);
    }
  }

  /// Adds a binding to this instance.
  ///
  /// This method registers a new binding ID and notifies the instance
  /// if it implements [InstanceLifeCycle]. Duplicate or null IDs are ignored.
  ///
  /// Parameters:
  /// - [id]: The binding ID to add (ignored if null or already exists)
  void bind(String? id) {
    if (_disposed || _recycling || id == null) return;
    final source = _directBindingSources.putIfAbsent(id, Object.new);
    bindFrom(id, source);
  }

  /// Adds one ownership [source] for [id].
  ///
  /// The first source emits `onBind`; additional sources with the same id are
  /// retained silently and prevent an unrelated owner path from unbinding the
  /// instance prematurely.
  void bindFrom(String? id, Object source) {
    if (_disposed || _recycling || id == null) return;
    final sources = _bindingSources.putIfAbsent(id, HashSet.identity);
    if (!sources.add(source)) return;
    if (sources.length == 1) {
      _notifyBind(id);
    }
  }

  /// The single writer for managed ownership. Both ledgers are committed
  /// before onBind/owner listeners can reenter resolution or disposal.
  void bindOwner(ViewModelBinding owner, {Object? source}) {
    if (_disposed || _recycling || owner.isDisposed) {
      throw ViewModelError('Cannot bind a disposed owner or instance.');
    }
    final id = owner.id;
    final token = source ?? _directBindingSources.putIfAbsent(id, Object.new);
    final sources = _bindingSources.putIfAbsent(id, HashSet.identity);
    final first = sources.add(token) && sources.length == 1;
    final target = _instance;
    final publish = target is ViewModel
        ? target.refHandler.addRef(owner, source: source, notify: false)
        : null;
    if (first) _notifyBind(id);
    publish?.call();
  }

  /// Releases exactly one managed source, retaining other direct/parent paths.
  void unbindOwner(ViewModelBinding owner, {Object? source}) {
    if (_disposed) return;
    final id = owner.id;
    final token = source ?? _directBindingSources.remove(id);
    final sources = _bindingSources[id];
    final removed = token != null && (sources?.remove(token) ?? false);
    final last = removed && sources!.isEmpty;
    final release = last ? Object() : null;
    if (release != null) {
      _bindingSources.remove(id);
      _pendingUnbinds[id] = release;
    }
    final target = _instance;
    final publish = target is ViewModel
        ? target.refHandler.removeRef(owner, source: source, notify: false)
        : null;
    publish?.call();
    _publishPendingOwnerChange();
    if (release != null) _publishUnbind(id, release);
    if (removed && _bindingSources.isEmpty) _recycle();
  }

  /// Removes a binding from this instance.
  ///
  /// This method unregisters a binding ID and notifies the instance
  /// if it implements [InstanceLifeCycle]. If no bindings remain after
  /// removal, the instance is automatically recycled.
  ///
  /// Parameters:
  /// - [id]: The binding ID to remove
  void unbind(String id) {
    final source = _directBindingSources.remove(id);
    if (source == null) return;
    unbindFrom(id, source);
  }

  /// Removes one ownership [source] for [id].
  ///
  /// `onUnbind` and automatic recycling happen only after the last source for
  /// that id has gone away.
  void unbindFrom(String id, Object source) {
    if (_disposed) return;
    final sources = _bindingSources[id];
    if (sources == null || !sources.remove(source)) return;
    if (sources.isNotEmpty) return;

    _bindingSources.remove(id);
    _notifyUnbind(id);
    if (_bindingSources.isEmpty) _recycle();
  }

  void _notifyUnbind(String id) {
    try {
      if (_instance is InstanceLifeCycle) {
        (_instance as InstanceLifeCycle).onUnbind(arg, id);
      }
    } catch (e, stack) {
      reportViewModelError(e, stack, ErrorType.lifecycle,
          '${_instance.runtimeType} onUnbind error');
    }
  }

  void _publishUnbind(String id, Object release) {
    if (!identical(_pendingUnbinds[id], release)) return;
    _pendingUnbinds.remove(id);
    _notifyUnbind(id);
  }

  void _flushPendingUnbinds() {
    for (final entry in _pendingUnbinds.entries.toList(growable: false)) {
      _publishUnbind(entry.key, entry.value);
    }
  }

  void _recycle({bool force = false}) {
    if (_disposed || _recycling || (arg.aliveForever && !force)) return;
    // An inner release can reach zero owners while an outer release is still
    // publishing. Its onUnbind must run while ordinary reacquisition is legal.
    _flushPendingUnbinds();
    if (_disposed || _recycling || _bindingSources.isNotEmpty) return;
    _recycling = true;
    _finishRecycle();
  }

  void _publishPendingOwnerChange() {
    final publish = _pendingOwnerChange;
    _pendingOwnerChange = null;
    publish?.call();
  }

  /// Calls `onUnbind` for [ids], releases the instance and disposes it.
  void _finishRecycle([List<String> ids = const []]) {
    try {
      // One propagation: a hook can notify a binding, whose refresh finds the
      // replacement only after the Store has removed this generation.
      runInViewModelUpdateTransaction(() {
        ids.forEach(_notifyUnbind);
        // Forced disposal also delivers releases interrupted by owner
        // propagation.
        _flushPendingUnbinds();
        // The Store listener removes this generation before controllers release
        // owners and invalidate their hosts. Preserve that re-resolution order.
        notifyListeners();
        _publishPendingOwnerChange();
      });
    } finally {
      onDispose();
    }
  }

  void unbindAll({bool force = false}) {
    if (_disposed || _recycling || (arg.aliveForever && !force)) return;
    _recycling = true;
    final ids = _bindingSources.keys.toList(growable: false);
    _bindingSources.clear();
    _directBindingSources.clear();
    final target = _instance;
    final publish =
        target is ViewModel ? target.refHandler.clearRefs(notify: false) : null;
    _pendingOwnerChange = publish;
    _finishRecycle(ids);
  }

  @override
  String toString() {
    return "InstanceHandle<$T>(index=$index, $arg, bindingIds=$bindingIds)";
  }

  /// Handles instance creation lifecycle.
  ///
  /// This method is called when the instance is first created. It notifies
  /// the instance if it implements [InstanceLifeCycle] and adds the initial
  /// binding if provided.
  ///
  /// Parameters:
  /// - [arg]: Instance arguments containing initial binding ID
  void onCreate(InstanceArg arg) {
    _notifyCreate(arg);
    bind(arg.bindingId);
  }

  void _notifyBind(String bindingId) {
    // A new ownership generation supersedes the old release of this ID.
    _pendingUnbinds.remove(bindingId);
    if (_instance is InstanceLifeCycle) {
      try {
        (_instance as InstanceLifeCycle).onBind(arg, bindingId);
      } catch (e, stack) {
        reportViewModelError(e, stack, ErrorType.lifecycle,
            '${_instance.runtimeType} onBind error');
      }
    }
  }

  void _notifyCreate(InstanceArg arg) {
    if (_instance is InstanceLifeCycle) {
      try {
        (_instance as InstanceLifeCycle).onCreate(arg);
      } catch (e, stack) {
        reportViewModelError(e, stack, ErrorType.lifecycle,
            '${_instance.runtimeType} onCreate error');
      }
    }
  }

  /// Handles instance disposal cleanup.
  ///
  /// This method calls the instance's disposal lifecycle method,
  /// nullifies the instance reference, and disposes the ChangeNotifier.
  void onDispose() {
    if (_disposed) return;
    _disposed = true;
    _disposeInstance(_instance, arg);
    _instance = null;
    _bindingSources.clear();
    _directBindingSources.clear();
    _pendingUnbinds.clear();
    super.dispose();
  }
}

/// Calls `onDispose` if [instance] implements [InstanceLifeCycle].
///
/// An error, also a later one of an `async` override, is reported. It prevents
/// neither the disposal process nor the cleanup of a [ViewModel] itself.
void _disposeInstance(Object? instance, InstanceArg arg) {
  if (instance is! InstanceLifeCycle) return;
  void fail(Object error, StackTrace stack) {
    reportViewModelError(error, stack, ErrorType.dispose,
        '${instance.runtimeType} onDispose error');
    if (instance is ViewModel) ViewModel.finishDispose(instance, arg);
  }

  try {
    // Declared `void`, an `async` override still returns its future.
    final Object? Function(InstanceArg) onDispose = instance.onDispose;
    final result = onDispose(arg);
    if (result is Future) result.then<void>((_) {}, onError: fail);
  } catch (error, stack) {
    fail(error, stack);
  }
}

/// Interface for ViewModel lifecycle management.
///
/// ViewModels can implement this interface to receive notifications
/// about their lifecycle events, including creation, binding changes,
/// and disposal.
///
/// This interface enables ViewModels to:
/// - Initialize resources on creation
/// - Track their usage through binding management
/// - Clean up resources on disposal
/// - React to dependency changes
abstract interface class InstanceLifeCycle {
  /// Called when the ViewModel instance is created.
  ///
  /// Parameters:
  /// - [arg]: Instance arguments used for creation
  void onCreate(InstanceArg arg);

  /// Called when a new binding is added to this ViewModel.
  ///
  /// Parameters:
  /// - [arg]: Instance arguments
  /// - [bindingId]: ID of the new binding
  void onBind(InstanceArg arg, String bindingId);

  /// Called when a binding is removed from this ViewModel.
  ///
  /// Parameters:
  /// - [arg]: Instance arguments
  /// - [bindingId]: ID of the removed binding
  void onUnbind(InstanceArg arg, String bindingId);

  /// Called when the ViewModel instance is being disposed.
  ///
  /// Parameters:
  /// - [arg]: Instance arguments
  void onDispose(InstanceArg arg);
}

/// Arguments for ViewModel instance creation and identification.
///
/// This class encapsulates the metadata needed to create, identify, and
/// manage ViewModel instances. It contains information about instance
/// keys, tags, and binding relationships.
///
/// Key components:
/// - **key**: Unique identifier for instance caching
/// - **tag**: Logical grouping identifier for related instances
/// - **bindingId**: Identifier for the component bound to this instance
///
/// Example:
/// ```dart
/// // Create with specific key for caching
/// final arg = InstanceArg(key: 'user_profile');
///
/// // Create with tag for logical grouping
/// final taggedArg = InstanceArg(tag: 'dashboard_widgets');
///
/// // Create with binding for lifecycle tracking
/// final boundArg = InstanceArg(bindingId: 'widget_123');
/// ```
class InstanceArg {
  /// Unique identifier for instance caching.
  ///
  /// When provided, this key is used to cache and retrieve instances.
  /// Multiple requests with the same key will return the same instance.
  /// A framework-private key is generated when this is null and
  /// [aliveForever] is false. Retained instances require an explicit key.
  final Object? key;

  /// Logical grouping identifier for related instances.
  ///
  /// Tags can be used to group related instances or find instances
  /// that serve similar purposes. Unlike keys, multiple instances
  /// can share the same tag.
  final Object? tag;

  /// Identifier for the component bound to this instance.
  ///
  /// This ID is used for lifecycle tracking and automatic cleanup.
  /// When the binding is disposed, the instance can be automatically
  /// cleaned up if no other bindings remain.
  final String? bindingId;

  /// Whether the instance should live forever (never be disposed).
  /// Requires [key] to be non-null.
  final bool aliveForever;

//<editor-fold desc="Data Methods">
  /// Creates new instance arguments.
  ///
  /// Parameters:
  /// - [key]: Unique identifier for instance caching (optional)
  /// - [tag]: Logical grouping identifier (optional)
  /// - [bindingId]: Binding identifier for lifecycle tracking (optional)
  /// - [aliveForever]: Whether the instance should live forever (optional,
  /// default: false)
  const InstanceArg({
    this.key,
    this.tag,
    this.bindingId,
    this.aliveForever = false,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is InstanceArg &&
          runtimeType == other.runtimeType &&
          key == other.key &&
          tag == other.tag &&
          bindingId == other.bindingId &&
          aliveForever == other.aliveForever);

  @override
  int get hashCode => Object.hash(key, tag, bindingId, aliveForever);

  @override
  String toString() {
    return 'InstanceArg( key: $key, tag: $tag, bindingId: $bindingId, '
        'aliveForever: $aliveForever)';
  }

  /// Creates a copy of this [InstanceArg] with optionally updated fields.
  ///
  /// This method uses a sentinel value pattern to distinguish between
  /// "not provided" and "explicitly set to null". This allows you to
  /// explicitly set fields to null when needed.
  ///
  /// Example:
  /// ```dart
  /// final arg = InstanceArg(key: 'myKey', tag: 'myTag');
  /// final updated = arg.copyWith(key: null); // Explicitly sets key to null
  /// ```
  InstanceArg copyWith({
    Object? key = const _Undefined(),
    Object? tag = const _Undefined(),
    Object? bindingId = const _Undefined(),
    bool? aliveForever,
  }) {
    return InstanceArg(
      key: identical(key, const _Undefined()) ? this.key : key,
      tag: identical(tag, const _Undefined()) ? this.tag : tag,
      bindingId: identical(bindingId, const _Undefined())
          ? this.bindingId
          : (bindingId as String?),
      aliveForever: aliveForever ?? this.aliveForever,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'key': key,
      'tag': tag,
      'bindingId': bindingId,
      'aliveForever': aliveForever,
    };
  }

  factory InstanceArg.fromMap(Map<String, dynamic> map) {
    return InstanceArg(
      key: map['key'],
      tag: map['tag'],
      bindingId: map['bindingId'] as String?,
      aliveForever: (map['aliveForever'] ?? false) as bool,
    );
  }

//</editor-fold>
}
