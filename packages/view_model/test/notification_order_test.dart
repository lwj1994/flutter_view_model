import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/view_model.dart';

class _CounterViewModel extends StateViewModel<int> {
  _CounterViewModel() : super(state: 0);

  void set(int value) => setState(value);
}

final _counterSpec = ViewModelSpec<_CounterViewModel>(
  builder: _CounterViewModel.new,
  key: 'notification-order-source',
);

final _otherCounterSpec = ViewModelSpec<_CounterViewModel>(
  builder: _CounterViewModel.new,
  key: 'notification-order-other-source',
);

class _BranchViewModel with ViewModel {
  _BranchViewModel() {
    viewModelBinding.listen(
      _counterSpec,
      onChanged: () {
        value = viewModelBinding.read(_counterSpec).state;
        notifyListeners();
      },
    );
  }

  int value = 0;
}

final _leftSpec = ViewModelSpec<_BranchViewModel>(
  builder: _BranchViewModel.new,
  key: 'notification-order-left',
);
final _rightSpec = ViewModelSpec<_BranchViewModel>(
  builder: _BranchViewModel.new,
  key: 'notification-order-right',
);

class _AggregateViewModel with ViewModel {
  _BranchViewModel get left => viewModelBinding.watch(_leftSpec);
  _BranchViewModel get right => viewModelBinding.watch(_rightSpec);

  int get total => left.value + right.value;
}

final _aggregateSpec = ViewModelSpec<_AggregateViewModel>(
  builder: _AggregateViewModel.new,
);

class _ListeningTotalViewModel extends StateViewModel<int> {
  _ListeningTotalViewModel() : super(state: 0) {
    viewModelBinding.listen(
      _aggregateSpec,
      onChanged: () {
        setState(aggregate.total);
      },
    );
    // Resolve both branches before the source emits its first update.
    setState(aggregate.total);
  }

  _AggregateViewModel get aggregate => viewModelBinding.read(_aggregateSpec);
}

final _totalSpec = ViewModelSpec<_ListeningTotalViewModel>(
  builder: _ListeningTotalViewModel.new,
);

/// Forwards another notifier, so its events arrive outside a transaction.
class _ForwardingViewModel with ViewModel {
  final source = ValueNotifier(0);

  @override
  Function() listen({required VoidCallback onChanged}) {
    source.addListener(onChanged);
    return () => source.removeListener(onChanged);
  }
}

final _forwardingSpec = ViewModelSpec<_ForwardingViewModel>(
  builder: _ForwardingViewModel.new,
);

/// One counter for every stage of a cascade.
final _stageSpec = ViewModelSpec.arg<_CounterViewModel, int>(
  builder: (_) => _CounterViewModel(),
  key: (stage) => ('notification-order-stage', stage),
);

/// Passes the value of its stage on to the next one.
class _StageBinding with ViewModelBinding {
  _StageBinding(this.stage) {
    watch(_stageSpec(stage));
  }

  final int stage;

  @override
  void onUpdate() {
    super.onUpdate();
    read(_stageSpec(stage + 1)).set(read(_stageSpec(stage)).state);
  }
}

class _TestBinding with ViewModelBinding {
  int updates = 0;

  _CounterViewModel get counter => read(_counterSpec);
  _ListeningTotalViewModel get total => watch(_totalSpec);

  @override
  void onUpdate() {
    super.onUpdate();
    updates++;
  }
}

/// Records the source of every refresh that has one.
class _SourceBinding extends _TestBinding {
  final sources = <ViewModel>[];

  @override
  void onViewModelUpdate(ViewModel viewModel) {
    sources.add(viewModel);
    super.onViewModelUpdate(viewModel);
  }
}

/// Watches both counters and runs [hook] for every refresh.
class _HookBinding with ViewModelBinding {
  _HookBinding(this.hook) {
    watch(_counterSpec);
    watch(_otherCounterSpec);
  }

  final void Function(_HookBinding binding) hook;

  _CounterViewModel get counter => read(_counterSpec);
  _CounterViewModel get other => read(_otherCounterSpec);

  @override
  void onUpdate() {
    super.onUpdate();
    hook(this);
  }
}

/// Hosts that compare equal, for example two views of one document.
class _EqualBinding extends _HookBinding {
  _EqualBinding(super.hook);

  @override
  bool operator ==(Object other) => other is _EqualBinding;

  @override
  int get hashCode => 0;
}

/// Changes the counter for the others in every refresh. It ends at 1000, so a
/// case fails instead of blocking the runner when nothing else stops a loop.
void _bump(_HookBinding it) {
  if (it.counter.state < 1000) it.counter.set(it.counter.state + 1);
}

/// Counts the calls of its methods. Their tear-offs are equal, not identical.
class _Calls {
  int count = 0;

  void notified() => count++;
  void changed(int previous, int current) => count++;
}

void main() {
  setUp(ViewModel.reset);
  tearDown(ViewModel.reset);

  test('removing one duplicate listener preserves the remaining registration',
      () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    var calls = 0;
    void callback() => calls++;

    binding.counter.addListener(callback);
    binding.counter.addListener(callback);
    binding.counter.notifyListeners();
    expect(calls, 2);

    binding.counter.removeListener(callback);
    binding.counter.notifyListeners();
    expect(calls, 3);
    expect(binding.counter.hasListeners, isTrue);

    binding.counter.removeListener(callback);
    binding.counter.notifyListeners();
    expect(calls, 3);
    expect(binding.counter.hasListeners, isFalse);
  });

  test('watching again adds no second listener', () {
    final keeper = _TestBinding();
    addTearDown(keeper.dispose);
    final counter = keeper.counter;
    // A build method watches again in every build.
    _TestBinding()
      ..watch(_counterSpec)
      ..watch(_counterSpec)
      ..dispose();
    expect(counter.hasListeners, isFalse);
  });

  test('a getter that watches again passes a change on once', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final aggregate = binding.read(_aggregateSpec);
    expect([aggregate.total, aggregate.total], [0, 0]);
    var notifications = 0;
    binding.listen(_aggregateSpec, onChanged: () => notifications++);

    aggregate.left.notifyListeners();
    expect(notifications, 1);
  });

  test('bindings that compare equal refresh separately', () {
    final updates = [0, 0];
    final first = _EqualBinding((_) => updates[0]++);
    addTearDown(first.dispose);
    final second = _EqualBinding((it) {
      updates[1]++;
      if (it.other.state == 0) it.other.set(1);
    });
    addTearDown(second.dispose);

    // The change that the second one makes refreshes the first one again.
    first.counter.set(1);
    expect(updates, [2, 1]);
  });

  test('listen hears every transition that a state listener adds', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    binding.listenState<_CounterViewModel, int>(
      _counterSpec,
      onChanged: (_, current) {
        if (current == 1) binding.counter.set(2);
      },
    );
    var notifications = 0;
    binding.listen(_counterSpec, onChanged: () => notifications++);

    binding.counter.set(1);
    expect(binding.counter.state, 2);
    expect(notifications, 2);
  });

  test('cancelling listen preserves a duplicate addListener registration', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    var calls = 0;
    void callback() => calls++;

    final cancel = binding.counter.listen(onChanged: callback);
    binding.counter.addListener(callback);
    cancel();
    binding.counter.notifyListeners();
    expect(calls, 1);
    expect(binding.counter.hasListeners, isTrue);

    binding.counter.removeListener(callback);
    binding.counter.notifyListeners();
    expect(calls, 1);
    expect(binding.counter.hasListeners, isFalse);
  });

  test('duplicate removal during notification preserves snapshot delivery', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final events = <String>[];
    void callback() => events.add('duplicate');
    binding.counter.addListener(() {
      events.add('remove');
      binding.counter.removeListener(callback);
    });
    binding.counter.addListener(callback);
    binding.counter.addListener(callback);

    binding.counter.notifyListeners();
    expect(events, ['remove', 'duplicate', 'duplicate']);

    events.clear();
    binding.counter.notifyListeners();
    expect(events, ['remove']);
  });

  test('reentrant state listeners receive transitions in order', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    binding.watch(_counterSpec);
    final events = <(int?, int)>[];
    final selected = <int>[];
    binding.listenState(
      _counterSpec,
      onChanged: (previous, current) {
        if (current == 1) binding.counter.set(2);
      },
    );
    binding.listenState<_CounterViewModel, int>(
      _counterSpec,
      onChanged: (previous, current) => events.add((previous, current)),
    );
    binding.listenStateSelect<_CounterViewModel, int, int>(
      _counterSpec,
      selector: (state) => state,
      onChanged: (previous, current) => selected.add(current),
    );
    binding.updates = 0;

    binding.counter.set(1);

    expect(binding.counter.state, 2);
    expect(events, [(0, 1), (1, 2)]);
    expect(selected, [1, 2]);
    expect(binding.updates, 1);
  });

  test('reentrant listen coalesces every root without dropping events', () {
    final binding = _TestBinding();
    final otherBinding = _TestBinding();
    addTearDown(binding.dispose);
    addTearDown(otherBinding.dispose);
    binding.watch(_counterSpec);
    otherBinding.watch(_counterSpec);
    final notifications = <int>[];
    final events = <(int?, int)>[];
    final selected = <int>[];
    binding.listenState<_CounterViewModel, int>(
      _counterSpec,
      onChanged: (previous, current) => events.add((previous, current)),
    );
    binding.listenStateSelect<_CounterViewModel, int, int>(
      _counterSpec,
      selector: (state) => state,
      onChanged: (previous, current) => selected.add(current),
    );
    binding.listen(
      _counterSpec,
      onChanged: () {
        notifications.add(binding.counter.state);
        if (binding.counter.state == 1) binding.counter.set(2);
      },
    );
    binding.updates = 0;
    otherBinding.updates = 0;

    binding.counter.set(1);

    expect(binding.counter.state, 2);
    expect(notifications, [1, 2]);
    expect(events, [(0, 1), (1, 2)]);
    expect(selected, [1, 2]);
    expect(binding.updates, 1);
    expect(otherBinding.updates, 1);

    // An independent synchronous call must start a fresh transaction.
    binding.counter.set(3);

    expect(notifications, [1, 2, 3]);
    expect(events, [(0, 1), (1, 2), (2, 3)]);
    expect(selected, [1, 2, 3]);
    expect(binding.updates, 2);
    expect(otherBinding.updates, 2);
  });

  test('microtask state updates start a fresh refresh transaction', () async {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    binding.watch(_counterSpec);
    final notifications = <int>[];
    Future<void>? followUp;
    binding.listen(
      _counterSpec,
      onChanged: () {
        notifications.add(binding.counter.state);
        if (binding.counter.state == 1) {
          followUp = Future<void>.microtask(() => binding.counter.set(2));
        }
      },
    );
    binding.updates = 0;

    binding.counter.set(1);

    expect(binding.counter.state, 1);
    expect(notifications, [1]);
    expect(binding.updates, 1);
    expect(followUp, isNotNull);

    await followUp!;

    expect(binding.counter.state, 2);
    expect(notifications, [1, 2]);
    expect(binding.updates, 2);
  });

  testWidgets('selector renders the latest state after a reentrant update', (
    tester,
  ) async {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    binding.listenState(
      _counterSpec,
      onChanged: (previous, current) {
        if (current == 1) binding.counter.set(2);
      },
    );
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: StateViewModelSelector<int, int>(
          viewModel: binding.counter,
          selector: (state) => state,
          builder: (context, value) => Text('Value: $value'),
        ),
      ),
    );

    binding.counter.set(1);
    await tester.pump();

    expect(binding.counter.state, 2);
    expect(find.text('Value: 2'), findsOneWidget);
    expect(find.text('Value: 1'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('disposing during delivery drops remaining and queued callbacks', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final events = <int>[];
    binding.listenState(
      _counterSpec,
      onChanged: (previous, current) {
        if (current == 1) {
          binding.counter.set(2);
          binding.dispose();
        }
      },
    );
    binding.listenState<_CounterViewModel, int>(
      _counterSpec,
      onChanged: (previous, current) => events.add(current),
    );

    binding.counter.set(1);

    expect(events, isEmpty);
    expect(binding.isDisposed, isTrue);
  });

  test('onUpdate reads final values after a later listener changed state', () {
    final seen = <(int, int)>[];
    final display =
        _HookBinding((it) => seen.add((it.counter.state, it.other.state)));
    final service = _TestBinding();
    addTearDown(display.dispose);
    addTearDown(service.dispose);
    // Registered after the display, so the display hears the source first.
    service.listen(
      _counterSpec,
      onChanged: () =>
          service.read(_otherCounterSpec).set(service.counter.state * 10),
    );

    service.counter.set(1);
    // Resolving the other key above must not move this registration to it.
    service.counter.set(2);

    expect(seen, [(1, 10), (2, 20)]);
  });

  test('a refresh does not hand out a ViewModel released meanwhile', () {
    final display = _SourceBinding()..watch(_counterSpec);
    addTearDown(display.dispose);
    final counter = display.read(_counterSpec);
    // Registered after the display watched it, so its refresh already waits.
    display.listen(_counterSpec, onChanged: () => display.unbind(counter));

    counter.set(1);

    expect(counter.isDisposed, isTrue);
    expect(display.sources, isEmpty);
    // A widget still has to rebuild, or it keeps showing the released one.
    expect(display.updates, 1);
  });

  test('a refresh receives the first ViewModel that changed', () {
    final display = _SourceBinding()
      ..watch(_counterSpec)
      ..watch(_otherCounterSpec);
    addTearDown(display.dispose);
    final counter = display.read(_counterSpec);
    final other = display.read(_otherCounterSpec);
    display.listen(_counterSpec, onChanged: () => other.set(1));

    counter.set(1);

    expect(display.sources, [same(counter)]);
    expect(display.updates, 1);
  });

  test('a change from another onUpdate reaches bindings that already ran', () {
    final seen = <int>[];
    final display = _HookBinding((it) => seen.add(it.counter.state));
    final clamp = _HookBinding((it) {
      if (it.counter.state > 5) it.counter.set(5);
    });
    addTearDown(display.dispose);
    addTearDown(clamp.dispose);

    display.counter.set(9);

    expect(seen, [9, 5]);
  });

  test('a change made inside onUpdate does not call it again', () {
    var updates = 0;
    final binding = _HookBinding((it) {
      updates++;
      _bump(it);
    });
    addTearDown(binding.dispose);
    // Business listeners still receive the change.
    final states = <int>[];
    binding.listenState<_CounterViewModel, int>(
      _counterSpec,
      onChanged: (_, current) => states.add(current),
    );

    binding.counter.set(1);

    expect(updates, 1);
    expect(binding.counter.state, 2);
    expect(states, [1, 2]);
  });

  test('a change made while catching up after a pause does not refresh again',
      () async {
    var updates = 0;
    final binding = _HookBinding((it) {
      updates++;
      _bump(it);
    });
    addTearDown(binding.dispose);
    final pause = ViewModelBindingPauseProvider();
    addTearDown(pause.dispose);
    binding.addPauseProvider(pause);
    pause.pause();
    await pumpEventQueue();
    binding.counter.set(1);
    expect(updates, 0);

    pause.resume();
    await pumpEventQueue();

    expect(updates, 1);
    expect(binding.counter.state, 2);
  });

  // Every refresh makes the next one follow. The next case has quiet refreshes
  // between its stages, so only this one notices a limit on such a run.
  test('a long cascade of refreshes reaches its last binding', () {
    const stages = 150;
    for (var stage = 0; stage < stages; stage++) {
      addTearDown(_StageBinding(stage).dispose);
    }
    final binding = _TestBinding();
    addTearDown(binding.dispose);

    binding.read(_stageSpec(0)).set(7);

    expect(binding.read(_stageSpec(stages)).state, 7);
  });

  for (final passedOn in [0, 90]) {
    test(
        'watching a long cascade and passing on $passedOn steps is not cut off',
        () {
      final errors = <Object>[];
      ViewModel.initialize(
        config: ViewModelConfig(onError: (error, _, __) => errors.add(error)),
      );
      const stages = 150;
      final progressSpec = _stageSpec(stages + 1);
      var finished = 0;
      // Refreshed again after every stage. Others follow while the progress
      // still changes, and nothing follows after that.
      final overview = _HookBinding((it) {
        finished = 0;
        for (var stage = 0; stage <= stages; stage++) {
          if (it.read(_stageSpec(stage)).state != 0) finished++;
        }
        it.read(progressSpec).set(finished.clamp(0, passedOn));
      });
      addTearDown(overview.dispose);
      for (var stage = 0; stage <= stages; stage++) {
        overview.watch(_stageSpec(stage));
      }
      var shown = 0;
      final display = _HookBinding((it) => shown = it.read(progressSpec).state)
        ..watch(progressSpec);
      addTearDown(display.dispose);
      for (var stage = 0; stage < stages; stage++) {
        addTearDown(_StageBinding(stage).dispose);
      }

      overview.read(_stageSpec(0)).set(7);

      expect(finished, stages + 1);
      expect(shown, passedOn);
      expect(errors, isEmpty);
    });
  }

  test('bindings that keep changing each other stop with a reported error', () {
    final errors = <(Object, ErrorType)>[];
    ViewModel.initialize(
      config: ViewModelConfig(
        onError: (error, _, type) => errors.add((error, type)),
      ),
    );
    var shown = 0;
    // First, so it refreshes more often than each binding of the loop.
    final display = _HookBinding((it) => shown = it.counter.state);
    addTearDown(display.dispose);
    final left = _HookBinding(_bump);
    final others = [_HookBinding(_bump), _HookBinding(_bump)];
    addTearDown(left.dispose);
    for (final other in others) {
      addTearDown(other.dispose);
    }

    left.counter.set(1);
    expect(errors.single.$1, isA<ViewModelError>());
    expect(errors.single.$2, ErrorType.listener);
    expect(shown, left.counter.state);

    // The runtime stays usable once the loop is gone.
    for (final other in others) {
      other.dispose();
    }
    final settled = left.counter.state;
    left.counter.set(settled + 1);
    expect(left.counter.state, settled + 2);
    expect(errors, hasLength(1));
  });

  test('bindings that settle after many rounds are not cut off', () {
    void countDown(_HookBinding it) {
      if (it.counter.state > 0) it.counter.set(it.counter.state - 1);
    }

    // The limit counts for each binding alone, even if the two compare equal.
    final left = _EqualBinding(countDown);
    final right = _EqualBinding(countDown);
    addTearDown(left.dispose);
    addTearDown(right.dispose);

    left.counter.set(150);

    expect(left.counter.state, 0);
  });

  test('cutting off a loop still refreshes the bindings outside it', () {
    final display = _TestBinding()..watch(_stageSpec(0));
    addTearDown(display.dispose);
    ViewModel.initialize(
      config: ViewModelConfig(
        // An error banner: the handler stores the error for a widget to show.
        onError: (_, __, ___) => display.read(_stageSpec(0)).set(1),
      ),
    );
    final left = _HookBinding(_bump);
    final right = _HookBinding(_bump);
    addTearDown(left.dispose);
    addTearDown(right.dispose);

    left.counter.set(1);

    expect(display.read(_stageSpec(0)).state, 1);
    expect(display.updates, 1);
  });

  test('a loop error reaches a binding refreshed right before it', () {
    final progressSpec = _stageSpec(0);
    final errorSpec = _stageSpec(1);
    final banner = _SourceBinding()..watch(progressSpec);
    addTearDown(banner.dispose);
    final error = banner.watch(errorSpec);
    ViewModel.initialize(
      config: ViewModelConfig(onError: (_, __, ___) => error.set(1)),
    );
    // Both pass their progress on, so the banner refreshes before each of them.
    void passOn(_HookBinding it) {
      it.read(progressSpec).set(it.counter.state);
      _bump(it);
    }

    final left = _HookBinding(passOn);
    final right = _HookBinding(passOn);
    addTearDown(left.dispose);
    addTearDown(right.dispose);

    left.counter.set(1);

    expect(banner.sources, hasLength(greaterThan(1)));
    expect(banner.sources.last, same(error));
  });

  test('reporting a failed refresh does not start that refresh again', () {
    final errors = <Object>[];
    late final _HookBinding failing;
    ViewModel.initialize(
      config: ViewModelConfig(
        // The handler changes what the failing binding watches. The limit makes
        // the case fail instead of hang when nothing else stops them.
        onError: (error, _, __) {
          errors.add(error);
          if (errors.length < 1000) failing.counter.set(errors.length + 1);
        },
      ),
    );
    final failure = StateError('refresh');
    failing = _HookBinding((_) => throw failure);
    addTearDown(failing.dispose);

    failing.counter.set(1);

    expect(errors, [failure]);
  });

  test('refreshes that fail again because of the error handler stop', () {
    var errors = 0;
    late final _HookBinding first;
    ViewModel.initialize(
      config: ViewModelConfig(
        // Each report changes what both failing bindings watch, up to the same
        // limit.
        onError: (_, __, ___) {
          if (++errors <= 1000) first.counter.set(errors + 1);
        },
      ),
    );
    first = _HookBinding((_) => throw StateError('first'));
    addTearDown(first.dispose);
    final second = _HookBinding((_) => throw StateError('second'));
    addTearDown(second.dispose);

    first.counter.set(1);

    expect(errors, inInclusiveRange(2, 1000));
  });

  test('a failing or disposed binding does not stop the other refreshes', () {
    final errors = <(Object, ErrorType)>[];
    ViewModel.initialize(
      config: ViewModelConfig(
        onError: (error, _, type) => errors.add((error, type)),
      ),
    );
    final failure = StateError('refresh');
    final failing = _HookBinding((_) => throw failure);
    var disposedUpdates = 0;
    final disposed = _HookBinding((_) => disposedUpdates++);
    var updates = 0;
    final healthy = _HookBinding((_) => updates++);
    addTearDown(failing.dispose);
    addTearDown(disposed.dispose);
    addTearDown(healthy.dispose);
    healthy.listen(_counterSpec, onChanged: disposed.dispose);

    healthy.counter.set(1);

    expect(errors, [(failure, ErrorType.listener)]);
    expect(disposedUpdates, 0);
    expect(updates, 1);
  });

  test('a binding disposed while a recycle waits is not refreshed', () {
    var disposedUpdates = 0;
    late final _HookBinding disposed;
    final disposing = _HookBinding((_) => disposed.dispose());
    disposed = _HookBinding((_) => disposedUpdates++);
    addTearDown(disposing.dispose);
    addTearDown(disposed.dispose);

    disposing.recycle(disposing.counter);

    expect(disposed.isDisposed, isTrue);
    expect(disposedUpdates, 0);
  });

  test('a ViewModel that forwards another notifier refreshes its owner', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final source = binding.watch(_forwardingSpec).source;

    source.value = 1;
    source.value = 2;
    expect(binding.updates, 2);
  });

  test('a forwarded change made inside onUpdate does not call it again', () {
    var updates = 0;
    final binding = _HookBinding((it) {
      updates++;
      it.read(_forwardingSpec).source.value++;
    });
    addTearDown(binding.dispose);
    final source = binding.watch(_forwardingSpec).source;

    source.value = 1;

    expect(updates, 1);
    expect(source.value, 2);
  });

  test('a listener removed by an earlier one is skipped', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final called = <String>[];
    late final Function() cancelState;
    late final Function() cancel;
    final counter = binding.counter
      ..listenState(onChanged: (_, __) => cancelState());
    cancelState = counter.listenState(
      onChanged: (_, __) => called.add('removed state listener'),
    );
    counter
      ..listenState(onChanged: (_, __) => called.add('state listener'))
      ..listen(onChanged: () => cancel());
    cancel = counter.listen(onChanged: () => called.add('removed listener'));
    counter.listen(onChanged: () => called.add('listener'));

    counter.set(1);

    expect(called, ['state listener', 'listener']);
  });

  test('a listener that disposes the ViewModel ends the notification', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final called = <String>[];
    binding.counter
      ..listen(onChanged: () => called.add('before'))
      ..listen(onChanged: binding.dispose)
      ..listen(onChanged: () => called.add('after'))
      ..notifyListeners();

    expect(called, ['before']);
  });

  test('state listeners keep duplicate registrations independent', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    var calls = 0;
    void callback(int previous, int current) => calls++;

    final cancel = binding.counter.listenState(onChanged: callback);
    binding.counter.listenState(onChanged: callback);
    binding.counter.set(1);
    expect(calls, 2);

    cancel();
    binding.counter.set(2);
    expect(calls, 3);

    binding.counter.removeStateListener(callback);
    binding.counter.set(3);
    expect(calls, 3);
  });

  test('cancelling twice keeps another registration of the listener', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final calls = <String>[];
    void notified() => calls.add('listen');
    void changed(int previous, int current) => calls.add('listenState');
    void selected(int previous, int current) => calls.add('listenStateSelect');
    for (final register in [
      () => binding.counter.listen(onChanged: notified),
      () => binding.counter.listenState(onChanged: changed),
      () => binding.counter
          .listenStateSelect<int>(selector: (it) => it, onChanged: selected),
    ]) {
      final cancel = register();
      register();
      cancel();
      cancel();
    }

    binding.counter.set(1);
    expect(calls, ['listenState', 'listenStateSelect', 'listen']);
  });

  test('a listener added as a method tear-off can be removed as one', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final calls = _Calls();

    binding.counter
      ..addListener(calls.notified)
      ..removeListener(calls.notified)
      ..listenState(onChanged: calls.changed)
      ..removeStateListener(calls.changed)
      ..set(1);

    expect(calls.count, 0);
    expect(binding.counter.hasListeners, isFalse);
  });

  test('a state listener counts as a listener', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final removes = [
      binding.counter.listenState(onChanged: (_, __) {}),
      binding.counter.listenStateSelect(
        selector: (state) => state.isEven,
        onChanged: (_, __) {},
      ),
    ];

    removes.first();
    expect(binding.counter.hasListeners, isTrue);
    removes.last();
    expect(binding.counter.hasListeners, isFalse);
  });

  test('a disposed ViewModel releases its listeners', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final counter = binding.counter
      ..addListener(() {})
      ..listenState(onChanged: (_, __) {});
    expect(counter.hasListeners, isTrue);

    binding.dispose();

    // A late timer or Future can still hold the ViewModel, and would keep the
    // page behind every remaining listener in memory.
    expect(counter.hasListeners, isFalse);
  });

  test('notifying many state listeners does not rescan them', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    var calls = 0;
    for (var i = 0; i < 20000; i++) {
      binding.counter.listenState(onChanged: (_, __) => calls++);
    }

    final watch = Stopwatch()..start();
    binding.counter.set(1);

    expect(calls, 20000);
    // Milliseconds. Searching the list for each listener takes several seconds.
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('listen through a watched diamond reaches the final derived value', () {
    final binding = _TestBinding();
    addTearDown(binding.dispose);
    final totals = <int>[];
    expect(binding.total.state, 0);
    binding.listenState<_ListeningTotalViewModel, int>(
      _totalSpec,
      onChanged: (previous, current) => totals.add(current),
    );
    binding.updates = 0;

    binding.counter.set(1);

    // Both branches recompute. Explicit listeners see both values, while the
    // root only needs one refresh request to display the final state.
    expect(totals, [1, 2]);
    expect(binding.total.state, 2);
    expect(binding.updates, 1);
  });
}
