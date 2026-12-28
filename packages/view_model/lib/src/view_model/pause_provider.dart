import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
// ignore: unnecessary_import
import 'package:meta/meta.dart' show internal;
import 'package:view_model/src/view_model/app_lifecycle_observer.dart';
import 'package:view_model/src/view_model/view_model.dart';

/// A source that pauses and resumes the bindings it was added to with
/// `addPauseProvider`.
///
/// - Call [pause] when the host is no longer visible, for example because
///   another route covers it. While paused, changes of bound ViewModels cause
///   no refresh.
/// - Call [resume] when it is visible again. A binding that missed a change
///   then refreshes once, unless another provider still pauses it.
mixin class ViewModelBindingPauseProvider {
  final _controller = StreamController<bool>.broadcast();
  void pause() => _controller.add(true);
  void resume() => _controller.add(false);

  @mustCallSuper
  void dispose() {
    _controller.close();
  }

  Stream<bool> get onPauseStateChanged => _controller.stream;
}

/// A [ViewModelBindingPauseProvider] that pauses while the app is hidden.
///
/// It resumes as soon as the app is visible, which can be before the app has
/// focus. Flutter reports [AppLifecycleState.inactive] then, for example for a
/// desktop window in the background, while a native page above is closing, or
/// under a native dialog.
///
/// It only follows changes. Created while the app is hidden, it pauses the next
/// time the app is hidden.
class AppPauseProvider with ViewModelBindingPauseProvider {
  StreamSubscription<AppLifecycleState>? _subscription;

  AppPauseProvider() {
    _subscription = AppLifecycleObserver().stream.listen((state) {
      if (state == AppLifecycleState.hidden) {
        pause();
      } else if (state == AppLifecycleState.inactive ||
          state == AppLifecycleState.resumed) {
        resume();
      }
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    super.dispose();
  }
}

/// A [ViewModelBindingPauseProvider] that pauses/resumes based on [TickerMode].
///
/// Flutter disables [TickerMode] for a route fully covered by an opaque one, so
/// this is the default visibility signal of [ViewModelStateMixin] and
/// [ViewModelStatelessMixin]. When [TickerMode] is disabled (false), the
/// ViewModel is paused.
class TickerModePauseProvider with ViewModelBindingPauseProvider {
  /// Called while the frame that shows the subtree again is being built. The
  /// resume event arrives after that frame, too late to catch up in it.
  @internal
  VoidCallback? onShown;

  ValueListenable<bool>? _notifier;
  void subscribe(ValueListenable<bool> notifier) {
    if (_notifier == notifier) return;
    _notifier?.removeListener(_onChange);
    _notifier = notifier;
    notifier.addListener(_onChange);
    _onChange();
  }

  void _onChange() {
    final v = _notifier?.value;
    if (v == null) return;
    if (v) {
      onShown?.call();
      resume();
    } else {
      pause();
    }
  }

  @override
  void dispose() {
    _notifier?.removeListener(_onChange);
    _notifier = null;
    super.dispose();
  }
}

/// A [ViewModelBindingPauseProvider] that uses [RouteAware]
/// to determine pause state based on route navigation
/// events (push, pop).
///
/// It is opt-in. The widget mixins already follow [TickerMode], which covers
/// opaque routes without an observer. This provider also pauses a page that is
/// still visible under a transparent [PageRoute], and it needs
/// [ViewModel.routeObserver] in the Navigator's `observers`:
///
/// ```dart
/// final _routePause = PageRoutePauseProvider();
///
/// @override
/// void initState() {
///   super.initState();
///   viewModelBinding.addPauseProvider(_routePause);
/// }
///
/// @override
/// void didChangeDependencies() {
///   super.didChangeDependencies();
///   final route = ModalRoute.of(context);
///   if (route is PageRoute) _routePause.subscribe(route);
/// }
///
/// @override
/// void dispose() {
///   _routePause.dispose();
///   super.dispose();
/// }
/// ```
class PageRoutePauseProvider with ViewModelBindingPauseProvider, RouteAware {
  final List<PageRoute> _subscribedRoutes = [];
  final RouteObserver<PageRoute> _observer = ViewModel.routeObserver;

  /// Creates a [PageRoutePauseProvider] with the given binder name.
  PageRoutePauseProvider();

  /// Subscribes the provider to a specific route.
  ///
  /// This method ensures that the provider is only subscribed once
  /// to each route,
  /// preventing duplicate subscriptions.
  ///
  /// Call it from `didChangeDependencies`, as the class documentation shows.
  /// The observer does not report a route that is removed instead of popped, so
  /// a host that calls this only once stays paused then.
  void subscribe(PageRoute route) {
    if (!_subscribedRoutes.contains(route)) {
      unsubscribe(_observer);
      _subscribedRoutes.add(route);
      _observer.subscribe(this, route);
    }
    // The host may come from a route that was covered. The observer is also not
    // told when the route above is removed instead of popped, but once a frame
    // showed that route, the removal changes the dependencies of the host.
    if (route.isCurrent) resume();
  }

  /// Unsubscribes the provider from all routes.
  void unsubscribe(RouteObserver<PageRoute> observer) {
    if (_subscribedRoutes.isEmpty) return;
    observer.unsubscribe(this);
    _subscribedRoutes.clear();
  }

  @override
  void dispose() {
    unsubscribe(_observer);
    super.dispose();
  }

  @override
  void didPush() {
    // The route was pushed, but it's visible, so no state change.
  }

  @override
  void didPop() {
    // The current route has been popped off the navigator.
    // It is no longer visible, so it should be considered paused.
    pause();
  }

  @override
  void didPushNext() {
    // A new route has been pushed on top of the current one.
    // The current route is now obscured and should be paused.
    pause();
    // Removed again before a frame, the new route leaves the dependencies of
    // the host as they are, so nothing else would resume it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_subscribedRoutes.any((route) => route.isCurrent)) resume();
    });
  }

  @override
  void didPopNext() {
    // The route that was on top has been popped.
    // The current route is now visible again and should be resumed.
    resume();
  }
}
