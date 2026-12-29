// @author luwenjie on 2025/1/27 10:00:00

/// Dependency management handler for ViewModels.
///
/// This class encapsulates all dependency-related logic for ViewModels,
/// providing a clean separation of concerns and making the ViewModel class
/// more focused on its core responsibilities.
library;

import 'dart:collection';

import 'package:meta/meta.dart' show internal;
import 'package:view_model/src/log.dart';
import 'package:view_model/src/view_model/config.dart';
import 'package:view_model/src/view_model/view_model_binding.dart';

import 'state_store.dart';

/// Binding whose resolution is running a ViewModel builder right now.
///
/// Resolution is synchronous, so a plain variable is enough. A Zone value would
/// also be captured by every timer, stream subscription and Future the
/// ViewModel starts in its constructor, keeping this binding and its page
/// reachable for as long as that work lives.
ViewModelBinding? _resolvingBinding;

/// Called when the ordered owner list of a ViewModel changes.
///
/// Only binding IDs are exposed in the snapshot so diagnostics can retain the
/// data without retaining the binding objects themselves.
typedef ViewModelOwnersChanged = void Function(
  List<String> owners,
  String? previousPrimaryOwner,
  String? primaryOwner,
);

/// Internal owner-change callback used by dependency bindings.
///
/// [revision] is the handler's ownership revision for this change. [owner] is
/// the single binding that was added ([added] = true) or removed, or null when
/// several owners changed at once. A listener that has seen every previous
/// revision can apply the change directly; otherwise it must resynchronize
/// from the current owner list.
@internal
typedef ViewModelOwnerDelta = void Function(
  int revision,
  ViewModelBinding? owner,
  bool added,
);

class _OwnerListener {
  _OwnerListener({this.snapshot, this.delta});
  final ViewModelOwnersChanged? snapshot;
  final ViewModelOwnerDelta? delta;
}

/// Runs the synchronous [body] with [binding] as its construction context.
/// This makes the binding available for dependency resolution.
R runWithBinding<R>(R Function() body, ViewModelBinding binding) {
  final previous = _resolvingBinding;
  _resolvingBinding = binding;
  try {
    return body();
  } finally {
    _resolvingBinding = previous;
  }
}

/// Handler class responsible for managing ViewModel dependencies.
///
/// This class provides:
/// - Dependency configuration storage
/// - Dependency resolution through callbacks
/// - Clean separation of dependency logic from ViewModel core functionality
///
/// Example usage:
/// ```dart
/// class MyViewModel with ViewModel {
///   @override
///   void onCreate(InstanceArg arg) {
///     super.onCreate(arg);
///     final userService = viewModelBinding.read(UserServiceSpec());
///   }
/// }
/// ```
@internal
class ViewModelBindingHandler {
  /// Ordered owner view; source membership is the only mutable ref ledger.
  @internal
  List<ViewModelBinding> get dependencyBindings =>
      List.unmodifiable(_refSources.keys);

  /// Ownership sources for each externally visible binding.
  ///
  /// A root may own the same ViewModel directly and through one or more parent
  /// dependency edges. Identity-based source tracking lets those paths leave
  /// independently without changing the public owner list prematurely.
  final Map<ViewModelBinding, Set<Object>> _refSources = Map.identity();

  final List<_OwnerListener> _ownerChangeListeners = [];
  int _snapshotListeners = 0;
  int _ownerRevision = 0;

  /// Primary owner id for diagnostics listeners only. Owners leaving from the
  /// front of a large insertion-ordered map make `keys.first` walk every
  /// removed slot, so it is not computed when nobody reads it.
  String? get _primaryOwnerForDiagnostics =>
      _snapshotListeners == 0 ? null : primaryOwner?.id;

  ViewModelBindingHandler();

  /// Ordered bindings that currently own this ViewModel.
  ///
  /// [primaryOwner] is retained for inbound ownership diagnostics. Nested
  /// dependencies use the ViewModel generation's own stable dependency binding.
  @internal
  List<ViewModelBinding> get owners =>
      List<ViewModelBinding>.unmodifiable(_refSources.keys);

  /// Root/application bindings that own this ViewModel.
  ///
  /// Internal dependency bindings form parent-child lifecycle edges and are
  /// deliberately excluded so they are not propagated as if they were roots.
  @internal
  List<ViewModelBinding> get externalOwners => List.unmodifiable(
        _refSources.keys.where((binding) => !binding.isDependencyBinding),
      );

  /// Initial external owners visible while a ViewModel is being constructed.
  ///
  /// `Store` calls the builder before the resulting instance can receive its
  /// first `addRef`, so constructor/onCreate dependency access falls back to
  /// the binding that is resolving it. A ViewModel that has had an owner is not
  /// the one that binding resolves, even if it has none now.
  @internal
  List<ViewModelBinding> get constructionExternalOwners {
    final current = externalOwners;
    if (current.isNotEmpty || _ownerRevision > 0) return current;
    final resolving = _resolvingBinding;
    if (resolving == null ||
        resolving.isDisposed ||
        resolving.isDependencyBinding) {
      return const [];
    }
    return <ViewModelBinding>[resolving];
  }

  /// The current binding used to resolve nested ViewModel dependencies.
  @internal
  ViewModelBinding? get primaryOwner => _refSources.keys.firstOrNull;

  /// Adds a diagnostics listener for owner and primary-owner changes.
  ///
  /// The returned callback removes the listener. The listener is also removed
  /// automatically when this handler is disposed.
  @internal
  void Function() addOwnerChangeListener(ViewModelOwnersChanged listener) =>
      _addListener(_OwnerListener(snapshot: listener));

  /// Adds an incremental owner listener; see [ViewModelOwnerDelta].
  ///
  /// A shared ViewModel can be owned by thousands of list cells, so dependency
  /// propagation must not rebuild the owner list on every single change.
  @internal
  void Function() addOwnerDeltaListener(ViewModelOwnerDelta listener) =>
      _addListener(_OwnerListener(delta: listener));

  void Function() _addListener(_OwnerListener listener) {
    _ownerChangeListeners.add(listener);
    if (listener.snapshot != null) _snapshotListeners++;
    return () {
      if (_ownerChangeListeners.remove(listener) && listener.snapshot != null) {
        _snapshotListeners--;
      }
    };
  }

  /// Commits a source before publishing its owner change. The handle uses
  /// [notify] = false commits both views before lifecycle callbacks.
  @internal
  void Function()? addRef(
    ViewModelBinding ref, {
    Object? source,
    bool notify = true,
  }) {
    final previousPrimaryOwner = _primaryOwnerForDiagnostics;
    final sources = _refSources.putIfAbsent(ref, HashSet.identity);
    if (!sources.add(source ?? ref) || sources.length != 1) return null;
    final publish = _ownerChange(previousPrimaryOwner, ref, true);
    if (notify) publish();
    return publish;
  }

  /// Whether [ref] owns this ViewModel through its own direct source.
  @internal
  bool hasDirectRef(ViewModelBinding ref) =>
      _refSources[ref]?.contains(ref) ?? false;

  @internal
  void Function()? removeRef(
    ViewModelBinding ref, {
    Object? source,
    bool notify = true,
  }) {
    final previousPrimaryOwner = _primaryOwnerForDiagnostics;
    final sources = _refSources[ref];
    if (sources == null || !sources.remove(source ?? ref)) return null;
    if (sources.isNotEmpty) return null;
    _refSources.remove(ref);
    final publish = _ownerChange(previousPrimaryOwner, ref, false);
    if (notify) publish();
    return publish;
  }

  @internal
  void Function()? clearRefs({bool notify = true}) {
    if (_refSources.isEmpty) return null;
    final previousPrimaryOwner = _primaryOwnerForDiagnostics;
    _refSources.clear();
    final publish = _ownerChange(previousPrimaryOwner, null, false);
    if (notify) publish();
    return publish;
  }

  void Function() _ownerChange(
    String? previousPrimaryOwner,
    ViewModelBinding? owner,
    bool added,
  ) {
    final revision = ++_ownerRevision;
    return () {
      // A lifecycle callback may have released/rebound owners already. Never
      // publish an older snapshot after that newer ownership transition.
      if (revision == _ownerRevision) {
        _notifyOwnerChanges(previousPrimaryOwner, revision, owner, added);
      }
    };
  }

  void dispose() {
    clearRefs();
    _ownerChangeListeners.clear();
    _snapshotListeners = 0;
  }

  ViewModelBinding get binding {
    final r = primaryOwner ?? _resolvingBinding;
    if (r == null) {
      throw ViewModelError(
        'No binding available. ViewModel must be '
        'used within a ViewModelBinding context',
      );
    }
    return r;
  }

  void _notifyOwnerChanges(
    String? previousPrimaryOwner,
    int revision,
    ViewModelBinding? owner,
    bool added,
  ) {
    if (_ownerChangeListeners.isEmpty) return;
    // Built only for diagnostics listeners: O(owners) per change otherwise.
    List<String>? ownerIds;
    final currentPrimaryOwner = _primaryOwnerForDiagnostics;
    for (final listener in List<_OwnerListener>.of(_ownerChangeListeners)) {
      if (revision != _ownerRevision) break;
      if (!_ownerChangeListeners.contains(listener)) continue;
      try {
        if (listener.delta case final delta?) {
          delta(revision, owner, added);
        } else {
          listener.snapshot!(
            ownerIds ??= List<String>.unmodifiable(
              _refSources.keys.map((binding) => binding.id),
            ),
            previousPrimaryOwner,
            currentPrimaryOwner,
          );
        }
      } catch (error, stack) {
        reportViewModelError(
          error,
          stack,
          ErrorType.listener,
          'ViewModel owner diagnostics listener error',
        );
      }
    }
  }
}
