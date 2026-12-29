library;

import 'package:view_model/src/view_model/state_store.dart';

/// Marker used for the stable private default key of an unkeyed binding scope.
class ViewModelPrivateKey {}

class _ConstructionIdentity {
  const _ConstructionIdentity({
    required this.type,
    required this.key,
    required this.isImplicit,
  });

  final Type type;
  final Object key;
  final bool isImplicit;

  String get description => isImplicit ? '$type(unkeyed)' : '$type($key)';
}

/// Belongs to one run of a builder that returns a [T].
///
/// The run can also use other ViewModels, or create a global one on the side.
/// Those outlive it, so its result does not apply to them.
class ConstructionTransaction<T> {
  ConstructionTransaction(this._enclosing);

  /// The run that this one is nested in.
  final ConstructionTransaction? _enclosing;
  final List<void Function()> _rollbacks = [];
  bool _completed = false;
  bool _hasFailed = false;

  /// Whether the builder is running and [object] is what it builds.
  bool isBuilding(Object object) => !_completed && object is T;

  /// Whether the builder threw and [object] is what it was building.
  bool hasFailedToBuild(Object object) => _hasFailed && object is T;

  void register(void Function() rollback) {
    if (_completed) return;
    _rollbacks.add(rollback);
  }

  void commit() {
    if (_completed) return;
    _completed = true;
    _rollbacks.clear();
  }

  void rollback() {
    if (_completed) return;
    _completed = true;
    _hasFailed = true;
    for (final callback in _rollbacks.reversed) {
      try {
        callback();
      } catch (_) {
        // Preserve the original construction error. Individual lifecycle
        // cleanup already reports its own errors through ViewModelConfig.
      }
    }
    _rollbacks.clear();
  }
}

final List<_ConstructionIdentity> _activeConstructionLineage = [];
ConstructionTransaction? _activeConstructionTransaction;

/// The transaction of the running builder, or null outside of one.
///
/// This is used by resource cleanup controllers and dependency scopes. An
/// object captures it while it is constructed, and registers its cleanup there
/// at any time: a transaction that has ended ignores it. If the builder
/// throws, the callbacks, children and listeners are released before the error
/// escapes.
ConstructionTransaction? get activeConstructionTransaction =>
    _activeConstructionTransaction;

/// The innermost running builder that builds [object], or null without one.
ConstructionTransaction? runningBuildOf(Object object) {
  var transaction = _activeConstructionTransaction;
  while (transaction != null && !transaction.isBuilding(object)) {
    transaction = transaction._enclosing;
  }
  return transaction;
}

/// Whether a builder of [type] is running.
bool isConstructingViewModel(Type type) =>
    _activeConstructionLineage.any((ancestor) => ancestor.type == type);

/// Runs one cache-miss builder in a checked, failure-atomic synchronous
/// construction context.
R runInViewModelConstruction<T, R>({
  required Object key,
  required bool isImplicit,
  required R Function() body,
}) {
  final cycle = _activeConstructionLineage.any((ancestor) {
    if (ancestor.type != T) return false;
    if (isImplicit) return true;
    return !ancestor.isImplicit && ancestor.key == key;
  });
  final current = _ConstructionIdentity(
    type: T,
    key: key,
    isImplicit: isImplicit,
  );
  if (cycle) {
    final path = <_ConstructionIdentity>[
      ..._activeConstructionLineage,
      current,
    ].map((item) => item.description).join(' -> ');
    throw ViewModelError(
      'Circular ViewModel construction detected: $path. '
      'Unkeyed ViewModels are compared by type within the current construction '
      'lineage; use explicit distinct keys only for intentional nesting.',
    );
  }

  final enclosing = _activeConstructionTransaction;
  final transaction = ConstructionTransaction<T>(enclosing);
  _activeConstructionTransaction = transaction;
  _activeConstructionLineage.add(current);
  try {
    final result = body();
    transaction.commit();
    return result;
  } catch (_) {
    transaction.rollback();
    rethrow;
  } finally {
    _activeConstructionLineage.removeLast();
    _activeConstructionTransaction = enclosing;
  }
}
