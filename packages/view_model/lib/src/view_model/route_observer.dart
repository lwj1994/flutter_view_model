library;

import 'package:flutter/widgets.dart';
import 'package:view_model/src/view_model/pause_provider.dart';

/// Also tells a [PageRoutePauseProvider] about the changes that [RouteObserver]
/// does not report: a [PageRoute] above it that is removed or replaced, or that
/// has a dialog between the two.
class PauseRouteObserver extends RouteObserver<PageRoute> {
  final _providers = <PageRoutePauseProvider, PageRoute>{};

  /// The routes of each Navigator from bottom to top. A Navigator that is
  /// disposed does not report them, so they must not outlive it here.
  final _stacks = Expando<List<Route<dynamic>>>();

  /// The routes of the Navigator that reports a change. The reported route may
  /// not know it yet: Flutter installs a page below one that is still entering
  /// later.
  List<Route<dynamic>> get _stack {
    final navigator = this.navigator;
    return navigator == null ? [] : _stacks[navigator] ??= [];
  }

  @override
  void subscribe(RouteAware routeAware, PageRoute route) {
    super.subscribe(routeAware, route);
    if (routeAware is! PageRoutePauseProvider) return;
    _providers[routeAware] = route;
    _update(routeAware, route);
  }

  @override
  void unsubscribe(RouteAware routeAware) {
    super.unsubscribe(routeAware);
    _providers.remove(routeAware);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _insert(route, above: previousRoute);
    _updateAll();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute != null) _insert(newRoute, above: oldRoute);
    _stack.remove(oldRoute);
    _updateAll();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _stack.remove(route);
    _updateAll();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _stack.remove(route);
    _updateAll();
  }

  /// Also follows a page that `Navigator.pages` moves to the top, together with
  /// the routes that were pushed on it.
  ///
  /// It calls no super method, because Flutter 3.24 does not have it.
  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    final stack = _stack;
    final end = stack.indexOf(topRoute) + 1;
    final start = stack.take(end).toList().lastIndexWhere(
          (it) => it.settings is Page,
        );
    if (start < 0) return;
    final moved = stack.sublist(start, end);
    stack
      ..removeRange(start, end)
      ..addAll(moved);
    _updateAll();
  }

  void _insert(Route<dynamic> route, {required Route<dynamic>? above}) {
    final stack = _stack;
    stack.insert(above == null ? 0 : stack.indexOf(above) + 1, route);
  }

  void _updateAll() {
    for (final MapEntry(key: provider, value: route)
        in _providers.entries.toList()) {
      _update(provider, route);
    }
  }

  void _update(PageRoutePauseProvider provider, PageRoute route) {
    if (route.isCurrent) return provider.setCovered(false);
    final navigator = route.navigator;
    final stack = navigator == null ? null : _stacks[navigator];
    final index = stack?.indexOf(route) ?? -1;
    // Unknown when another observer follows its Navigator, or when it is older
    // than this observer.
    if (index < 0) return;
    provider.setCovered(stack!.lastIndexWhere((it) => it is PageRoute) > index);
  }
}
