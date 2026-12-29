import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/view_model.dart';

class _Counter extends StateViewModel<int> {
  _Counter() : super(state: 0);

  void increment() => setState(state + 1);
}

final _counterSpec = ViewModelSpec<_Counter>(
  key: 'visibility-pause-counter',
  builder: _Counter.new,
);

class _StatefulHost extends StatefulWidget {
  const _StatefulHost({required this.onBuild, super.key});

  /// Receives `isPaused` as the build reads it.
  final ValueChanged<bool> onBuild;

  @override
  State<_StatefulHost> createState() => _StatefulHostState();
}

class _StatefulHostState extends State<_StatefulHost> with ViewModelStateMixin {
  @override
  Widget build(BuildContext context) {
    widget.onBuild(isPaused);
    return Text('${viewModelBinding.watch(_counterSpec).state}');
  }
}

class _StatelessHost extends StatelessWidget with ViewModelStatelessMixin {
  _StatelessHost({required this.onBuild, super.key});

  final ValueChanged<bool> onBuild;

  @override
  Widget build(BuildContext context) {
    onBuild(isPaused);
    return Text('${viewModelBinding.watch(_counterSpec).state}');
  }
}

/// Opts in to the route-based pause source that is no longer a default.
class _RoutePausedHost extends StatefulWidget {
  const _RoutePausedHost({super.key});

  @override
  State<_RoutePausedHost> createState() => _RoutePausedHostState();
}

class _RoutePausedHostState extends State<_RoutePausedHost>
    with ViewModelStateMixin {
  final _routePause = PageRoutePauseProvider();

  @override
  void initState() {
    super.initState();
    viewModelBinding.addPauseProvider(_routePause);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) _routePause.subscribe(route);
  }

  @override
  void dispose() {
    _routePause.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text('${viewModelBinding.watch(_counterSpec).state}');
}

/// Records the pause hooks of a binding without a widget.
class _PlainHost extends ViewModelBinding {
  final calls = <String>[];

  @override
  void onPause() {
    super.onPause();
    calls.add('pause');
  }

  @override
  void onUpdate() {
    super.onUpdate();
    calls.add('update');
  }

  @override
  void onResume() {
    super.onResume();
    calls.add('resume');
  }
}

/// Reports [state] like an embedder does. The framework passes through every
/// state between the current one and [state], and the microtasks that this
/// starts run before the next frame is built.
Future<void> _reportApp(WidgetTester tester, AppLifecycleState state) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.lifecycle.name,
    SystemChannels.lifecycle.codec.encodeMessage('$state'),
    (_) {},
  );
  await tester.idle();
}

PageRoute<void> _transparentPage() => PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (_, __, ___) => const SizedBox.expand(),
    );

/// A transparent page with a host for `Navigator.pages`.
class _HostPage extends Page<void> {
  _HostPage(String name) : super(key: ValueKey(name));

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder<void>(
        settings: this,
        opaque: false,
        pageBuilder: (_, __, ___) => _RoutePausedHost(key: key),
      );
}

void main() {
  late ViewModelBinding owner;
  late GlobalKey<NavigatorState> navigator;
  late int builds;
  late bool builtPaused;

  setUp(() {
    ViewModel.reset();
    owner = ViewModelBinding();
    navigator = GlobalKey();
    builds = 0;
  });
  tearDown(() {
    owner.dispose();
    ViewModel.reset();
  });

  void increment() => owner.read(_counterSpec).increment();

  void onBuild(bool isPaused) {
    builds++;
    builtPaused = isPaused;
  }

  final hosts = <String, Widget Function({Key? key})>{
    'stateful': ({key}) => _StatefulHost(key: key, onBuild: onBuild),
    'stateless': ({key}) => _StatelessHost(key: key, onBuild: onBuild),
  };

  for (final MapEntry(key: kind, value: host) in hosts.entries) {
    group('$kind host', () {
      testWidgets('pauses under an opaque route without a route observer',
          (tester) async {
        await tester.pumpWidget(
          MaterialApp(navigatorKey: navigator, home: host()),
        );
        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const SizedBox.expand()),
        );
        await tester.pumpAndSettle();
        expect(builds, 1, reason: 'a route change alone rebuilds no host');

        increment();
        await tester.pump();
        expect(builds, 1);

        navigator.currentState!.pop();
        await tester.pump();
        expect(find.text('1'), findsOneWidget,
            reason: 'the first frame back shows the current state');
        await tester.pumpAndSettle();
        expect(builds, 2);
      });

      // The ways an embedder brings an app back. It reports `inactive` for a
      // desktop window or a split screen without focus, on Android until the
      // window has focus, and on iOS until a page transition has ended.
      for (final (away, back) in [
        (AppLifecycleState.hidden, AppLifecycleState.inactive),
        (AppLifecycleState.hidden, AppLifecycleState.resumed),
        (AppLifecycleState.paused, AppLifecycleState.inactive),
        (AppLifecycleState.paused, AppLifecycleState.resumed),
      ]) {
        testWidgets(
            'pauses while the app is ${away.name} and catches up in the first '
            'frame after it is ${back.name}', (tester) async {
          await _reportApp(tester, AppLifecycleState.resumed);
          await tester.pumpWidget(MaterialApp(home: host()));

          await _reportApp(tester, away);
          increment();
          increment();
          // A hidden app draws a frame only when one is forced, for example by
          // new window metrics.
          tester.binding.scheduleForcedFrame();
          await tester.pump();
          expect(builds, 1);

          await _reportApp(tester, back);
          await tester.pump();
          expect(find.text('2'), findsOneWidget);
          expect(builtPaused, isFalse);
          expect(builds, 2, reason: 'one refresh for all missed changes');

          await _reportApp(tester, AppLifecycleState.resumed);
          await tester.pump();
          expect(builds, 2, reason: 'focus alone changes nothing');
        });
      }

      testWidgets('keeps updating while the app is visible without focus',
          (tester) async {
        await _reportApp(tester, AppLifecycleState.resumed);
        await tester.pumpWidget(MaterialApp(home: host()));

        await _reportApp(tester, AppLifecycleState.inactive);
        increment();
        await tester.pump();
        expect(find.text('1'), findsOneWidget);

        await _reportApp(tester, AppLifecycleState.hidden);
        await _reportApp(tester, AppLifecycleState.inactive);
        increment();
        await tester.pump();
        expect(find.text('2'), findsOneWidget);
      });

      testWidgets(
          'is not rebuilt when nothing changed while the app was hidden',
          (tester) async {
        await _reportApp(tester, AppLifecycleState.resumed);
        await tester.pumpWidget(MaterialApp(home: host()));

        await _reportApp(tester, AppLifecycleState.paused);
        await _reportApp(tester, AppLifecycleState.inactive);
        await tester.pump();
        await _reportApp(tester, AppLifecycleState.resumed);
        await tester.pump();
        expect(builds, 1);
      });

      // A back swipe on iOS that starts and is then cancelled.
      testWidgets('pauses again when the app is hidden before it has focus',
          (tester) async {
        await _reportApp(tester, AppLifecycleState.resumed);
        await tester.pumpWidget(MaterialApp(home: host()));
        await _reportApp(tester, AppLifecycleState.paused);
        await _reportApp(tester, AppLifecycleState.inactive);
        await _reportApp(tester, AppLifecycleState.paused);
        increment();
        tester.binding.scheduleForcedFrame();
        await tester.pump();
        expect(builds, 1);

        await _reportApp(tester, AppLifecycleState.inactive);
        await tester.pump();
        expect(find.text('1'), findsOneWidget);
        expect(builds, 2);
      });

      // Add-to-app: a cached engine outlives its view and gets a new one.
      testWidgets('catches up when the engine is attached to a new view',
          (tester) async {
        await _reportApp(tester, AppLifecycleState.resumed);
        await tester.pumpWidget(MaterialApp(home: host()));
        await _reportApp(tester, AppLifecycleState.detached);
        increment();
        tester.binding.scheduleForcedFrame();
        await tester.pump();
        expect(builds, 1);

        await _reportApp(tester, AppLifecycleState.resumed);
        await tester.pump();
        expect(find.text('1'), findsOneWidget);
        expect(builds, 2);
      });

      // Add-to-app: a pre-warmed engine builds the page before it has a view.
      testWidgets(
          'shows the latest state when it was built before the app '
          'was visible', (tester) async {
        await _reportApp(tester, AppLifecycleState.detached);
        tester.binding.scheduleForcedFrame();
        await tester.pumpWidget(MaterialApp(home: host()));
        expect(find.text('0'), findsOneWidget);
        increment();

        await _reportApp(tester, AppLifecycleState.inactive);
        await tester.pump();
        expect(find.text('1'), findsOneWidget);
      });

      testWidgets('catches up in the frame that shows it again',
          (tester) async {
        final child = host();
        Widget tree({required bool visible}) => Directionality(
              textDirection: TextDirection.ltr,
              child: TickerMode(enabled: visible, child: child),
            );
        await tester.pumpWidget(tree(visible: true));

        await tester.pumpWidget(tree(visible: false));
        await tester.pumpWidget(tree(visible: true));
        await tester.pump();
        expect(builds, 1, reason: 'nothing was missed');

        await tester.pumpWidget(tree(visible: false));
        await tester.pump();
        increment();
        await tester.pump();
        expect(builds, 1);

        await tester.pumpWidget(tree(visible: true));
        expect(find.text('1'), findsOneWidget);
        expect(builtPaused, isFalse, reason: 'no later build corrects it');
        await tester.pump();
        expect(builds, 2);
      });

      for (final appFirst in [true, false]) {
        testWidgets(
            'waits for every source that pauses it, '
            '${appFirst ? 'app' : 'TickerMode'} first', (tester) async {
          final child = host();
          Widget tree({required bool visible}) => Directionality(
                textDirection: TextDirection.ltr,
                child: TickerMode(enabled: visible, child: child),
              );
          await _reportApp(tester, AppLifecycleState.resumed);
          await tester.pumpWidget(tree(visible: true));
          await tester.pumpWidget(tree(visible: false));
          await _reportApp(tester, AppLifecycleState.hidden);
          increment();

          Future<void> showApp() async {
            await _reportApp(tester, AppLifecycleState.inactive);
            await tester.pump();
          }

          Future<void> showSubtree() async {
            tester.binding.scheduleForcedFrame();
            await tester.pumpWidget(tree(visible: true));
          }

          await (appFirst ? showApp() : showSubtree());
          expect(builds, 1);

          await (appFirst ? showSubtree() : showApp());
          expect(find.text('1'), findsOneWidget);
          expect(builtPaused, isFalse);
          expect(builds, 2);

          // Nothing changes this time, so nothing is built again.
          await tester.pumpWidget(tree(visible: false));
          await _reportApp(tester, AppLifecycleState.hidden);
          await (appFirst ? showApp() : showSubtree());
          await (appFirst ? showSubtree() : showApp());
          await tester.pump();
          expect(builds, 2);
        });
      }

      testWidgets('pauses in a hidden Visibility that keeps its state',
          (tester) async {
        final child = host();
        Widget tree({required bool visible}) => Directionality(
              textDirection: TextDirection.ltr,
              child: Visibility(
                visible: visible,
                maintainState: true,
                child: child,
              ),
            );
        await tester.pumpWidget(tree(visible: true));
        await tester.pumpWidget(tree(visible: false));
        await tester.pump();
        increment();
        await tester.pump();
        expect(builds, 1);

        await tester.pumpWidget(tree(visible: true));
        expect(find.text('1'), findsOneWidget);
        expect(builds, 2);
      });

      testWidgets('pauses in an inactive CupertinoTabScaffold tab',
          (tester) async {
        final tabs = CupertinoTabController();
        addTearDown(tabs.dispose);
        final child = host();
        await tester.pumpWidget(CupertinoApp(
          home: CupertinoTabScaffold(
            controller: tabs,
            tabBar: CupertinoTabBar(items: const [
              BottomNavigationBarItem(icon: SizedBox(), label: 'first'),
              BottomNavigationBarItem(icon: SizedBox(), label: 'second'),
            ]),
            tabBuilder: (_, index) => index == 0 ? child : const SizedBox(),
          ),
        ));
        tabs.index = 1;
        await tester.pump();
        increment();
        await tester.pump();
        expect(builds, 1);

        tabs.index = 0;
        await tester.pump();
        expect(find.text('1'), findsOneWidget);
        expect(builds, 2);
      });

      testWidgets('opening and closing a dialog rebuilds no host',
          (tester) async {
        await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [ViewModel.routeObserver],
          home: host(),
        ));
        final dialog = showDialog<void>(
          context: navigator.currentContext!,
          builder: (_) => const SizedBox.expand(),
        );
        await tester.pumpAndSettle();
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        await dialog;

        expect(builds, 1);
      });

      testWidgets('stays live under a transparent page route', (tester) async {
        await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [ViewModel.routeObserver],
          home: host(),
        ));
        navigator.currentState!.push(_transparentPage());
        await tester.pumpAndSettle();

        increment();
        await tester.pump();
        expect(find.text('1'), findsOneWidget);
      });

      testWidgets('follows TickerMode after moving with a GlobalKey',
          (tester) async {
        final key = GlobalKey();
        final child = host(key: key);
        Widget tree({required bool visible}) => Directionality(
              textDirection: TextDirection.ltr,
              child: visible ? child : TickerMode(enabled: false, child: child),
            );

        await tester.pumpWidget(tree(visible: true));
        final element = key.currentContext;

        await tester.pumpWidget(tree(visible: false));
        expect(key.currentContext, same(element));
        await tester.pump();
        increment();
        await tester.pump();
        expect(find.text('0'), findsOneWidget);

        await tester.pumpWidget(tree(visible: true));
        expect(find.text('1'), findsOneWidget);
        await tester.pump();
        increment();
        await tester.pump();
        expect(find.text('2'), findsOneWidget);
      });

      testWidgets('keeps updating after a move below the same TickerMode',
          (tester) async {
        final key = GlobalKey();
        final child = host(key: key);
        Widget tree({required bool moved}) =>
            MaterialApp(home: moved ? Center(child: child) : child);
        await tester.pumpWidget(tree(moved: false));
        final element = key.currentContext;

        await tester.pumpWidget(tree(moved: true));
        expect(key.currentContext, same(element));
        increment();
        await tester.pump();
        expect(find.text('1'), findsOneWidget);
      });

      for (final moves in [false, true]) {
        testWidgets(
            'stops following TickerMode when it '
            '${moves ? 'moves out of it' : 'leaves the tree'}', (tester) async {
          final child = host(key: GlobalKey());
          Widget tree({required bool inside}) => Directionality(
                textDirection: TextDirection.ltr,
                child: Column(children: [
                  TickerMode(
                    enabled: true,
                    child: inside ? child : const SizedBox(),
                  ),
                  if (moves && !inside) child,
                ]),
              );
          await tester.pumpWidget(tree(inside: true));
          final context = tester.element(find.text('0'));
          // ignore: deprecated_member_use
          final notifier = TickerMode.getNotifier(context) as ChangeNotifier;
          // ignore: invalid_use_of_protected_member
          expect(notifier.hasListeners, isTrue);

          await tester.pumpWidget(tree(inside: false));
          expect(find.text('0'), moves ? findsOneWidget : findsNothing);
          // ignore: invalid_use_of_protected_member
          expect(notifier.hasListeners, isFalse);
        });
      }

      testWidgets('stops following the app when it leaves the tree',
          (tester) async {
        // A stream calls a listener in the zone that added it.
        var reports = 0;
        await runZoned(
          () => tester.pumpWidget(MaterialApp(home: host())),
          zoneSpecification: ZoneSpecification(
            runUnary: <R, T>(_, parent, zone, callback, argument) {
              if (argument is AppLifecycleState) reports++;
              return parent.runUnary(zone, callback, argument);
            },
          ),
        );
        await _reportApp(tester, AppLifecycleState.inactive);
        expect(reports, 1);

        await tester.pumpWidget(const SizedBox());
        await _reportApp(tester, AppLifecycleState.resumed);
        expect(reports, 1);
      });

      testWidgets('resolves a recycled instance again while hidden',
          (tester) async {
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: false, child: host()),
        ));
        await tester.pump();
        final recycled = owner.read(_counterSpec)..increment();
        await tester.pump();
        expect(builds, 1);

        owner.recycle(recycled);
        await tester.pump();
        expect(builds, 2);
        expect(owner.read(_counterSpec), isNot(same(recycled)));
        expect(find.text('0'), findsOneWidget);
      });
    });
  }

  group('AppPauseProvider', () {
    // What the embedder reports from the start of the app, and whether a host
    // is paused after each report.
    const trips = <String, List<(AppLifecycleState, bool)>>{
      'loses focus': [
        (AppLifecycleState.resumed, false),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.resumed, false),
      ],
      'is hidden and visible again without focus': [
        (AppLifecycleState.resumed, false),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.hidden, true),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.resumed, false),
      ],
      'is suspended and visible again before it has focus': [
        (AppLifecycleState.resumed, false),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.paused, true),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.resumed, false),
      ],
      'is hidden twice and never has focus': [
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.hidden, true),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.hidden, true),
        (AppLifecycleState.inactive, false),
      ],
      'gets a new view': [
        (AppLifecycleState.resumed, false),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.paused, true),
        (AppLifecycleState.detached, true),
        (AppLifecycleState.resumed, false),
      ],
      'gets a new view without focus': [
        (AppLifecycleState.resumed, false),
        (AppLifecycleState.inactive, false),
        (AppLifecycleState.paused, true),
        (AppLifecycleState.detached, true),
        (AppLifecycleState.inactive, false),
      ],
    };

    // Called in the test body: streams that `setUp` listens to are outside of
    // the zone whose microtasks the tester runs.
    (_PlainHost, AppPauseProvider) create() {
      final provider = AppPauseProvider();
      final plain = _PlainHost()..addPauseProvider(provider);
      addTearDown(provider.dispose);
      addTearDown(plain.dispose);
      return (plain, provider);
    }

    for (final MapEntry(key: name, value: reports) in trips.entries) {
      testWidgets('pauses only while no view is visible: the app $name',
          (tester) async {
        final (plain, _) = create();
        final expected = <String>[];
        var wasPaused = false;
        for (final (state, isPaused) in reports) {
          await _reportApp(tester, state);
          expect(plain.isPaused, isPaused, reason: '$state');
          if (isPaused != wasPaused) {
            expected.add(isPaused ? 'pause' : 'resume');
          }
          wasPaused = isPaused;
          expect(plain.calls, expected, reason: '$state');
        }
      });
    }

    testWidgets(
        'merges missed changes into one refresh when the app is visible',
        (tester) async {
      final (plain, _) = create();
      await _reportApp(tester, AppLifecycleState.resumed);
      final counter = plain.watch(_counterSpec);
      await _reportApp(tester, AppLifecycleState.hidden);
      counter
        ..increment()
        ..increment();
      expect(plain.calls, ['pause']);

      await _reportApp(tester, AppLifecycleState.inactive);
      expect(plain.calls, ['pause', 'update', 'resume']);

      await _reportApp(tester, AppLifecycleState.resumed);
      expect(plain.calls, ['pause', 'update', 'resume']);
    });

    testWidgets('removing it ends its pause and later reports are ignored',
        (tester) async {
      final (plain, provider) = create();
      await _reportApp(tester, AppLifecycleState.resumed);
      final counter = plain.watch(_counterSpec);
      await _reportApp(tester, AppLifecycleState.hidden);
      counter.increment();
      expect(plain.calls, ['pause']);

      plain.removePauseProvider(provider);
      expect(plain.calls, ['pause', 'update', 'resume']);

      await _reportApp(tester, AppLifecycleState.inactive);
      await _reportApp(tester, AppLifecycleState.hidden);
      expect(plain.calls, ['pause', 'update', 'resume']);
    });

    testWidgets('delivers nothing after dispose, not even a change on its way',
        (tester) async {
      final (plain, provider) = create();
      await _reportApp(tester, AppLifecycleState.resumed);
      await _reportApp(tester, AppLifecycleState.hidden);
      expect(plain.calls, ['pause']);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      provider.dispose();
      await tester.pump();
      await _reportApp(tester, AppLifecycleState.resumed);
      expect(plain.calls, ['pause']);
    });
  });

  testWidgets('TickerModePauseProvider can be added to a host without a widget',
      (tester) async {
    final enabled = ValueNotifier(true);
    final provider = TickerModePauseProvider()..subscribe(enabled);
    final plain = _PlainHost()..addPauseProvider(provider);
    addTearDown(enabled.dispose);
    addTearDown(provider.dispose);
    addTearDown(plain.dispose);
    final counter = plain.watch(_counterSpec);

    enabled.value = false;
    await tester.idle();
    counter.increment();
    expect(plain.calls, ['pause']);

    enabled.value = true;
    await tester.idle();
    expect(plain.calls, ['pause', 'update', 'resume']);
  });

  group('PageRoutePauseProvider', () {
    Widget app({Widget home = const _RoutePausedHost()}) => MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [ViewModel.routeObserver],
          home: home,
        );

    DialogRoute<void> dialog() => DialogRoute<void>(
          context: navigator.currentContext!,
          builder: (_) => const SizedBox(),
        );

    /// Expects that a change reaches the host. The host depends on its route,
    /// so a route change alone can show the current state while it is paused.
    Future<void> expectLive(WidgetTester tester) async {
      increment();
      await tester.pump();
      expect(find.text('${owner.read(_counterSpec).state}'), findsOneWidget);
    }

    /// Expects that a change does not reach the host.
    Future<void> expectPaused(WidgetTester tester) async {
      final shown = owner.read(_counterSpec).state;
      increment();
      await tester.pump();
      expect(find.text('$shown'), findsOneWidget);
    }

    /// Shows two pages, the upper one transparent. The host is in the page that
    /// [isInUpper] names and keeps its state when that changes. A [nested] page
    /// is in a Navigator of its own, which has no observer.
    Future<void> pumpTwoPages(
      WidgetTester tester,
      ValueNotifier<bool> isInUpper, {
      bool nested = false,
    }) async {
      addTearDown(isInUpper.dispose);
      final key = GlobalKey();
      Widget page({required bool isUpper}) => ValueListenableBuilder(
            valueListenable: isInUpper,
            builder: (_, value, __) => value == isUpper
                ? _RoutePausedHost(key: key)
                : const SizedBox(),
          );
      await tester.pumpWidget(app(home: page(isUpper: false)));
      Route<void> upper({required bool nested}) => PageRouteBuilder<void>(
            opaque: false,
            pageBuilder: (_, __, ___) => nested
                ? Navigator(onGenerateRoute: (_) => upper(nested: false))
                : page(isUpper: true),
          );
      navigator.currentState!.push(upper(nested: nested));
      await tester.pumpAndSettle();
    }

    testWidgets('pauses the host it is added to only while a route covers it',
        (tester) async {
      await tester.pumpWidget(app());
      await expectLive(tester);

      navigator.currentState!.push(_transparentPage());
      await tester.pumpAndSettle();
      await expectPaused(tester);

      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      await expectLive(tester);
    });

    for (final isShown in [true, false]) {
      testWidgets(
          'resumes its host when the route above is removed '
          '${isShown ? 'after' : 'before'} a frame shows it', (tester) async {
        await tester.pumpWidget(app());
        final above = _transparentPage();
        navigator.currentState!.push(above);
        // Work that is done at once, such as a cached load, draws no frame.
        await (isShown ? tester.pumpAndSettle() : tester.idle());

        navigator.currentState!.removeRoute(above);
        await tester.pumpAndSettle();
        await expectLive(tester);
      });
    }

    for (final toUpper in [true, false]) {
      testWidgets(
          'follows its host to the page '
          '${toUpper ? 'above' : 'below, which the page above then uncovers'}',
          (tester) async {
        final isInUpper = ValueNotifier(!toUpper);
        await pumpTwoPages(tester, isInUpper);

        isInUpper.value = toUpper;
        await tester.pump();
        if (!toUpper) {
          navigator.currentState!.pop();
          await tester.pumpAndSettle();
        }
        await expectLive(tester);

        navigator.currentState!.push(_transparentPage());
        await tester.pumpAndSettle();
        await expectPaused(tester);
      });
    }

    testWidgets('stays paused when its host moves to another covered page',
        (tester) async {
      final isInUpper = ValueNotifier(false);
      await pumpTwoPages(tester, isInUpper);
      navigator.currentState!.push(_transparentPage());
      await tester.pumpAndSettle();

      isInUpper.value = true;
      await tester.pumpAndSettle();
      await expectPaused(tester);

      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      await expectLive(tester);
    });

    testWidgets('resumes when its host moves to a Navigator without observer',
        (tester) async {
      final isInUpper = ValueNotifier(false);
      await pumpTwoPages(tester, isInUpper, nested: true);
      await expectPaused(tester);

      isInUpper.value = true;
      await tester.pumpAndSettle();
      await expectLive(tester);

      isInUpper.value = false;
      await tester.pumpAndSettle();
      await expectPaused(tester);
    });

    // Such a host hears only the observer. A widget that depends on its route
    // also subscribes again on every route change.
    group('of a host that is no widget', () {
      late _PlainHost plain;
      late PageRoutePauseProvider provider;
      late PageRoute<void> below;

      Future<void> pumpPage(WidgetTester tester) async {
        provider = PageRoutePauseProvider();
        plain = _PlainHost()..addPauseProvider(provider);
        addTearDown(provider.dispose);
        addTearDown(plain.dispose);
        final key = GlobalKey();
        await tester.pumpWidget(app(home: SizedBox(key: key)));
        below = ModalRoute.of(key.currentContext!)! as PageRoute<void>;
      }

      final uncover = <String, void Function(Route<void> above)>{
        'is popped': (_) => navigator.currentState!.pop(),
        'is removed': (above) => navigator.currentState!.removeRoute(above),
        // These leave a dialog open, so the next page is not directly above.
        'is removed under a dialog': (above) => navigator.currentState!
          ..push(dialog())
          ..removeRoute(above),
        'is replaced by a dialog': (above) => navigator.currentState!
            .replace(oldRoute: above, newRoute: dialog()),
        'gives way to a dialog': (_) => navigator.currentState!
            .pushAndRemoveUntil(
                dialog(), (route) => route is! PageRoute || route == below),
      };
      for (final MapEntry(key: name, value: leave) in uncover.entries) {
        testWidgets(
            'follows a route it subscribed to once: the route above '
            '$name', (tester) async {
          await pumpPage(tester);
          provider.subscribe(below);

          for (final hasDialogBetween in [false, true]) {
            if (hasDialogBetween) navigator.currentState!.push(dialog());
            final above = _transparentPage();
            navigator.currentState!.push(above);
            await tester.pumpAndSettle();
            expect(plain.isPaused, isTrue);

            leave(above);
            await tester.pumpAndSettle();
            expect(plain.isPaused, isFalse);
          }
        });
      }

      testWidgets('stays paused while another page covers its route',
          (tester) async {
        await pumpPage(tester);
        provider.subscribe(below);
        final first = _transparentPage();
        navigator.currentState!
          ..push(first)
          ..push(_transparentPage());
        await tester.pumpAndSettle();

        navigator.currentState!.removeRoute(first);
        await tester.pumpAndSettle();
        expect(plain.isPaused, isTrue);
      });

      testWidgets('pauses at once when its route is already covered',
          (tester) async {
        await pumpPage(tester);
        navigator.currentState!.push(_transparentPage());
        await tester.pumpAndSettle();

        provider.subscribe(below);
        await tester.idle();
        expect(plain.isPaused, isTrue);

        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        expect(plain.isPaused, isFalse);
      });

      testWidgets('hears nothing more once it is unsubscribed', (tester) async {
        await pumpPage(tester);
        // It never subscribed to this observer.
        provider
          ..subscribe(below)
          ..unsubscribe(RouteObserver<PageRoute>());

        navigator.currentState!.push(_transparentPage());
        await tester.pumpAndSettle();
        expect(plain.isPaused, isFalse);
      });

      testWidgets('ignores the route it was subscribed to before',
          (tester) async {
        await pumpPage(tester);
        final above = _transparentPage();
        navigator.currentState!.push(above);
        await tester.pumpAndSettle();
        provider
          ..subscribe(above)
          ..subscribe(below);

        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        expect(plain.isPaused, isFalse);
      });

      testWidgets('follows its first route again after a visit to another',
          (tester) async {
        await pumpPage(tester);
        final above = _transparentPage();
        navigator.currentState!.push(above);
        await tester.pumpAndSettle();
        provider
          ..subscribe(below)
          ..subscribe(above);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();

        provider.subscribe(below);
        navigator.currentState!.push(_transparentPage());
        await tester.pumpAndSettle();
        expect(plain.isPaused, isTrue);
      });
    });

    testWidgets('follows the order of Navigator.pages', (tester) async {
      Future<void> show(List<String> names) async {
        await tester.pumpWidget(MaterialApp(
          home: Navigator(
            key: navigator,
            observers: [ViewModel.routeObserver],
            pages: names.map(_HostPage.new).toList(),
            onDidRemovePage: (_) {},
          ),
        ));
        await tester.pumpAndSettle();
        expect(
          {
            for (final name in names)
              name: tester
                  .state<_RoutePausedHostState>(find.byKey(ValueKey(name)))
                  .isPaused,
          },
          {for (final name in names) name: name != names.last},
        );
      }

      await show(['a']);
      // Flutter reports the lower pages before it gives them their Navigator.
      await show(['b', 'c', 'd']);
      await show(['d', 'b', 'c']);
      // The dialog belongs to the page on which it was opened.
      navigator.currentState!.push(dialog());
      await show(['d', 'b', 'c']);
      await show(['c', 'd', 'b']);
      await show(['d', 'b', 'c']);
    });

    testWidgets('forgets a page that never entered', (tester) async {
      Widget pages(List<String> names) => MaterialApp(
            home: Navigator(
              key: navigator,
              observers: [ViewModel.routeObserver],
              pages: names.map(_HostPage.new).toList(),
              onDidRemovePage: (_) {},
            ),
          );
      await tester.pumpWidget(pages(['a']));
      await tester.pumpWidget(pages(['a', 'b', 'c']));
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpWidget(pages(['a']));
      navigator.currentState!.push(dialog());
      await tester.pumpAndSettle();
      await expectLive(tester);
    });

    testWidgets('follows a new Navigator after the old one is gone',
        (tester) async {
      await tester.pumpWidget(app());
      navigator.currentState!.push(_transparentPage());
      await tester.pumpAndSettle();

      navigator = GlobalKey();
      await tester.pumpWidget(app());
      navigator.currentState!.push(dialog());
      await tester.pumpAndSettle();
      await expectLive(tester);

      navigator.currentState!.push(_transparentPage());
      await tester.pumpAndSettle();
      await expectPaused(tester);
    });

    testWidgets('leaves the route observer with its host', (tester) async {
      await tester.pumpWidget(app());
      final context = tester.element(find.byType(_RoutePausedHost));
      final route = ModalRoute.of(context)! as PageRoute;
      expect(ViewModel.routeObserver.debugObservingRoute(route), isTrue);

      await tester.pumpWidget(app(home: const SizedBox()));
      expect(ViewModel.routeObserver.debugObservingRoute(route), isFalse);
    });
  });

  for (final isSelector in [true, false]) {
    final name =
        isSelector ? 'StateViewModelSelector' : 'StateViewModelValueWatcher';
    testWidgets('$name does not pause', (tester) async {
      final viewModel = owner.read(_counterSpec);
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(
          enabled: false,
          child: isSelector
              ? StateViewModelSelector<int, int>(
                  viewModel: viewModel,
                  selector: (state) => state,
                  builder: (_, value) => Text('$value'),
                )
              : StateViewModelValueWatcher<int>(
                  viewModel: viewModel,
                  selectors: [(state) => state],
                  builder: (state) => Text('$state'),
                ),
        ),
      ));
      await tester.pump();

      increment();
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
    });
  }
}
