library;

import 'dart:collection';

import 'package:view_model/src/log.dart';
import 'package:view_model/src/view_model/config.dart';
import 'package:view_model/src/view_model/state_store.dart';

/// A binding that made others refresh more often than this in one propagation
/// is cut off. Bindings that keep changing each other's state get there, and so
/// does one that passes on each of more than this many steps of another.
const _maxCascades = 100;

class _ViewModelUpdateTransaction {
  final List<(Object, void Function())> _queue = [];
  final Set<Object> _queued = HashSet.identity();

  /// How often each binding made others refresh.
  Map<Object, int>? _cascades;
  Object? _refreshing;
  bool _reportedLoop = false;

  void request(Object binding, void Function() refresh) {
    // A binding that changes state inside its own refresh already knows the
    // new values. Queueing it again would never settle.
    if (identical(binding, _refreshing) || !_queued.add(binding)) return;
    _queue.add((binding, refresh));
  }

  void flush() {
    // A refresh may change state another binding watches, which appends here.
    for (var i = 0; i < _queue.length; i++) {
      final (binding, refresh) = _queue[i];
      final cascades = _cascades?[binding] ?? 0;
      if (cascades > _maxCascades) {
        // It stays in [_queued], so its later requests are ignored and the
        // loop ends, while bindings outside the loop still refresh.
        if (!_reportedLoop) {
          _reportedLoop = true;
          reportViewModelError(
            ViewModelError(
              'Bindings kept changing each other\'s state from onUpdate: one '
              'of them made others refresh more than $_maxCascades times in a '
              'single propagation. Its further refreshes were dropped.',
            ),
            StackTrace.current,
            ErrorType.listener,
            'ViewModelBinding onUpdate error',
          );
        }
        continue;
      }
      final waiting = _queue.length;
      _queued.remove(binding);
      _refreshing = binding;
      try {
        refresh();
      } catch (e, stack) {
        reportViewModelError(
          e,
          stack,
          ErrorType.listener,
          'ViewModelBinding onUpdate error',
        );
      }
      _refreshing = null;
      // Counted per binding and only when others follow, so that neither a long
      // cascade that ends nor a binding that only watches is taken for a cycle.
      // The error handler above can make them follow as well.
      if (_queue.length > waiting) {
        (_cascades ??= HashMap.identity())[binding] = cascades + 1;
      }
    }
  }
}

_ViewModelUpdateTransaction? _activeUpdateTransaction;

/// Runs [body] in one synchronous ViewModel propagation transaction.
///
/// Nested notifications reuse the current transaction, so a root binding
/// refreshes once for a whole diamond graph, after every notification has been
/// delivered. Dependency bindings and explicit business listeners continue to
/// receive each notification.
R runInViewModelUpdateTransaction<R>(R Function() body) {
  if (_activeUpdateTransaction != null) {
    return body();
  }
  final transaction = _ViewModelUpdateTransaction();
  _activeUpdateTransaction = transaction;
  try {
    return body();
  } finally {
    try {
      transaction.flush();
    } finally {
      // The transaction is intentionally synchronous. Microtasks/Futures
      // created by listeners must start a fresh propagation transaction later.
      _activeUpdateTransaction = null;
    }
  }
}

/// Runs [refresh] for [binding] once the current propagation has finished.
///
/// Further requests for a binding that is already waiting are ignored, so its
/// refresh keeps the first source. Without a propagation in progress the
/// request is one of its own, and [refresh] has run when this returns.
void requestViewModelBindingRefresh(Object binding, void Function() refresh) {
  final transaction = _activeUpdateTransaction;
  if (transaction != null) {
    transaction.request(binding, refresh);
  } else {
    runInViewModelUpdateTransaction(
      () => requestViewModelBindingRefresh(binding, refresh),
    );
  }
}
