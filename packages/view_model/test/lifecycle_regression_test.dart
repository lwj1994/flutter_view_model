import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/view_model.dart';

class _TestBinding<VM extends ViewModel> extends ViewModelBinding {
  _TestBinding(this.spec);

  final ViewModelFactory<VM> spec;

  VM get viewModel => read(spec);
}

/// Resolves through another binding, which may outlive it.
class _FacadeBinding with ViewModelBinding {
  _FacadeBinding(this.viewModelBinding);

  @override
  final ViewModelBinding viewModelBinding;
}

class _ResourceViewModel with ViewModel {
  _ResourceViewModel(VoidCallback onDispose) {
    addDispose(onDispose);
  }
}

class _FailingSubscriptionViewModel with ViewModel {
  _FailingSubscriptionViewModel(
    Stream<int> events,
    void Function(int) onEvent,
    VoidCallback onDispose,
  ) {
    final subscription = events.listen(onEvent);
    addDispose(subscription.cancel);
    addDispose(onDispose);
    throw StateError('constructor failed');
  }
}

class _FailingParentViewModel with ViewModel {
  _FailingParentViewModel(
    ViewModelFactory<_ResourceViewModel> childSpec,
    VoidCallback onDispose,
  ) {
    addDispose(onDispose);
    viewModelBinding.read(childSpec);
    throw StateError('parent constructor failed');
  }
}

class _CounterViewModel extends StateViewModel<int> {
  _CounterViewModel() : super(state: 0);

  void set(int value) => setState(value);
}

/// Gives every resolution the next of three keys.
class _RotatingKeyFactory with ViewModelFactory<_CounterViewModel> {
  int _resolutions = 0;

  @override
  Object key() => 'rotating-${_resolutions++ % 3}';

  @override
  _CounterViewModel build() => _CounterViewModel();
}

/// Hands over a resource only after its async setup has finished.
class _LateSetupViewModel with ViewModel {
  _LateSetupViewModel(Future<void> ready, VoidCallback onDispose) {
    setup = ready.then((_) => addDispose(onDispose));
  }

  late final Future<void> setup;
}

class _CleanupViewModel with ViewModel {
  void cleanUpWith(VoidCallback block) => addDispose(block);
}

/// A custom factory whose keys never compare equal.
class _FreshKeyFactory with ViewModelFactory<_CounterViewModel> {
  @override
  Object? key() => Object();

  @override
  _CounterViewModel build() => _CounterViewModel();
}

class _FarewellViewModel with ViewModel {
  _FarewellViewModel(this.counterSpec);

  final ViewModelFactory<_CounterViewModel> counterSpec;

  _CounterViewModel get counter => viewModelBinding.read(counterSpec);

  @override
  void onDispose(InstanceArg arg) {
    counter.set(counter.state + 1);
    super.onDispose(arg);
  }
}

/// Cleans up only once its async farewell has ended.
class _AsyncFarewellViewModel extends _FarewellViewModel {
  _AsyncFarewellViewModel(super.counterSpec, this.sent, VoidCallback cleanUp) {
    addDispose(cleanUp);
  }

  final Future<void> sent;

  @override
  Future<void> onDispose(InstanceArg arg) async {
    await sent;
    super.onDispose(arg);
  }
}

/// Changes its state while it is released, like a player that stops.
class _PlayerViewModel extends _CounterViewModel {
  @override
  void onDispose(InstanceArg arg) {
    set(state + 1);
    super.onDispose(arg);
  }
}

/// Business listeners registered once, as a service does in its constructor.
class _ListeningParentViewModel with ViewModel {
  _ListeningParentViewModel(this.counterSpec, this.events) {
    viewModelBinding.listenState<_CounterViewModel, int>(
      counterSpec,
      onChanged: (_, value) => events.add(value),
    );
  }

  final ViewModelFactory<_CounterViewModel> counterSpec;
  final List<int> events;

  _CounterViewModel get counter => viewModelBinding.read(counterSpec);
}

/// Only listens, so nothing but [onUpdate] resolves a replacement here.
class _ListeningBinding with ViewModelBinding {
  _ListeningBinding(this.spec) {
    listenState<_CounterViewModel, int>(
      spec,
      onChanged: (_, value) => events.add(value),
    );
  }

  final ViewModelFactory<_CounterViewModel> spec;
  final events = <int>[];
  int updates = 0;

  @override
  void onUpdate() {
    super.onUpdate();
    updates++;
    read(spec);
  }
}

void main() {
  setUp(ViewModel.reset);
  tearDown(ViewModel.reset);

  test('cleanup registered after disposal runs immediately', () async {
    var disposals = 0;
    final ready = Completer<void>();
    final owner = _TestBinding(
      ViewModelSpec<_LateSetupViewModel>(
        builder: () => _LateSetupViewModel(ready.future, () => disposals++),
      ),
    );
    addTearDown(owner.dispose);
    final setup = owner.viewModel.setup;

    owner.dispose();
    expect(disposals, 0);

    ready.complete();
    await setup;
    expect(disposals, 1);
  });

  test('nested cleanup runs, and a late cleanup reports its error', () {
    final errors = <(Object, ErrorType)>[];
    ViewModel.initialize(
      config: ViewModelConfig(
        onError: (error, _, type) => errors.add((error, type)),
      ),
    );
    final owner = _TestBinding(
      ViewModelSpec<_CleanupViewModel>(builder: _CleanupViewModel.new),
    );
    addTearDown(owner.dispose);
    final viewModel = owner.viewModel;
    var nested = 0;
    viewModel.cleanUpWith(() => viewModel.cleanUpWith(() => nested++));

    owner.dispose();
    expect(nested, 1);

    viewModel.cleanUpWith(() => throw 'late cleanup');
    expect(errors, [('late cleanup', ErrorType.dispose)]);
  });

  test('an AutoDisposeController can be used again after dispose', () {
    final controller = AutoDisposeController();
    final events = <int>[];
    controller
      ..addDispose(() => events.add(1))
      ..dispose()
      ..addDispose(() => events.add(2));
    expect(events, [1]);

    controller.dispose();
    expect(events, [1, 2]);
  });

  test('onDispose can use a dependency before calling super', () {
    final counterSpec = ViewModelSpec<_CounterViewModel>(
      builder: _CounterViewModel.new,
      key: 'lifecycle-regression-farewell-counter',
    );
    // Another owner keeps the shared counter alive past the disposal.
    final keeper = _TestBinding(counterSpec);
    addTearDown(keeper.dispose);
    expect(keeper.viewModel.state, 0);
    final owner = _TestBinding(
      ViewModelSpec<_FarewellViewModel>(
        builder: () => _FarewellViewModel(counterSpec),
      ),
    );
    addTearDown(owner.dispose);
    expect(owner.viewModel.counter, same(keeper.viewModel));

    owner.dispose();

    expect(keeper.viewModel.state, 1);
  });

  test('an async onDispose cleans up when it calls super', () async {
    final sent = Completer<void>();
    var cleanups = 0;
    final owner = _TestBinding(
      ViewModelSpec<_AsyncFarewellViewModel>(
        builder: () => _AsyncFarewellViewModel(
          ViewModelSpec(builder: _CounterViewModel.new, key: 'async-farewell'),
          sent.future,
          () => cleanups++,
        ),
      ),
    );
    final viewModel = owner.viewModel;
    final counter = viewModel.counter;

    owner.dispose();
    await pumpEventQueue();
    expect(cleanups, 0);
    expect(viewModel.isDisposed, isFalse);
    expect(counter.isDisposed, isFalse);

    sent.complete();
    await pumpEventQueue();
    expect(counter.state, 1);
    expect(cleanups, 1);
    expect(viewModel.isDisposed, isTrue);
    expect(counter.isDisposed, isTrue);
  });

  test('a disposed binding can recycle an instance that outlives it', () {
    final counterSpec = ViewModelSpec<_CounterViewModel>(
      builder: _CounterViewModel.new,
      key: 'lifecycle-regression-outliving-counter',
    );
    final keeper = _TestBinding(counterSpec);
    addTearDown(keeper.dispose);
    const key = 'lifecycle-regression-outliving-session';
    final owner = _TestBinding(
      ViewModelSpec<_FarewellViewModel>(
        builder: () => _FarewellViewModel(counterSpec),
        key: key,
        aliveForever: true,
      ),
    );
    addTearDown(owner.dispose);
    expect(owner.viewModel.counter, same(keeper.viewModel));

    owner.dispose();
    expect(keeper.viewModel.state, 0);

    // The documented order before a reset, which itself rejects the dependency
    // that onDispose needs.
    owner.recycle(ViewModel.readCached<_FarewellViewModel>(key: key));
    expect(keeper.viewModel.state, 1);
  });

  for (final key in [null, 'lifecycle-regression-recycled-counter']) {
    test('listen* follows the replacement after recycle, key=$key', () {
      final owner = _TestBinding(
        ViewModelSpec<_CounterViewModel>(
          builder: _CounterViewModel.new,
          key: key,
        ),
      );
      addTearDown(owner.dispose);
      var notifications = 0;
      final states = <(int, int)>[];
      final selected = <(bool, bool)>[];
      owner
        ..listen(owner.spec, onChanged: () => notifications++)
        ..listenState<_CounterViewModel, int>(
          owner.spec,
          onChanged: (previous, current) => states.add((previous, current)),
        )
        ..listenStateSelect<_CounterViewModel, int, bool>(
          owner.spec,
          selector: (state) => state.isOdd,
          onChanged: (previous, current) => selected.add((previous, current)),
        );
      owner.viewModel.set(1);

      owner.recycle(owner.viewModel);
      owner.viewModel.set(3);

      // Each callback is registered once on the replacement, which starts at 0.
      expect(notifications, 2);
      expect(states, [(0, 1), (0, 3)]);
      expect(selected, [(false, true), (false, true)]);
    });
  }

  test('listen* follows a replacement that a cached lookup resolves', () {
    const key = 'lifecycle-regression-looked-up-counter';
    final spec = ViewModelSpec<_CounterViewModel>(
      builder: _CounterViewModel.new,
      key: key,
    );
    final owner = _TestBinding(spec);
    final other = _TestBinding(spec);
    addTearDown(owner.dispose);
    addTearDown(other.dispose);
    final states = <int>[];
    owner.listenState<_CounterViewModel, int>(
      spec,
      onChanged: (_, state) => states.add(state),
    );

    owner.recycle(owner.viewModel);
    // The other owner creates the replacement; this one only looks it up.
    final replacement = other.viewModel;
    expect(owner.readCached<_CounterViewModel>(key: key), same(replacement));
    replacement.set(1);

    expect(states, [1]);
  });

  test('listen* follows the right one of two instances of a type', () {
    final spec = ViewModelSpec.arg<_CounterViewModel, int>(
      builder: (_) => _CounterViewModel(),
      key: (id) => ('lifecycle-regression-item', id),
    );
    final owner = ViewModelBinding();
    addTearDown(owner.dispose);
    final events = <(int, int)>[];
    for (final id in [1, 2]) {
      owner.listenState<_CounterViewModel, int>(
        spec(id),
        onChanged: (_, value) => events.add((id, value)),
      );
    }

    owner.recycle(owner.read(spec(2)));
    owner.read(spec(2)).set(5);
    owner.read(spec(1)).set(6);
    expect(events, [(2, 5), (1, 6)]);
  });

  test('a disposed binding hears nothing of the disposal of its ViewModels',
      () {
    final spec = ViewModelSpec<_PlayerViewModel>(builder: _PlayerViewModel.new);
    final binding = ViewModelBinding();
    final events = <int>[];
    binding.listenState<_PlayerViewModel, int>(
      spec,
      onChanged: (_, value) => events.add(value),
    );
    binding.dispose();
    expect(events, isEmpty);
  });

  test('reset rejects a dependency that is already resolved', () {
    final errors = <Object>[];
    ViewModel.initialize(
      config: ViewModelConfig(onError: (error, _, __) => errors.add(error)),
    );
    final counterSpec = ViewModelSpec<_CounterViewModel>(
      builder: _CounterViewModel.new,
      key: 'lifecycle-regression-reset-counter',
    );
    final owner = _TestBinding(
      ViewModelSpec<_FarewellViewModel>(
        builder: () => _FarewellViewModel(counterSpec),
      ),
    );
    addTearDown(owner.dispose);
    final viewModel = owner.viewModel..addListener(() {});
    expect(viewModel.counter.state, 0);

    ViewModel.reset();
    expect(errors.single, isA<ViewModelError>());
    // The error ends only the override, not the cleanup of the ViewModel.
    expect(viewModel.isDisposed, isTrue);
    expect(viewModel.hasListeners, isFalse);
  });

  test('listen* stays on its type when another type uses the same key', () {
    const key = 'lifecycle-regression-typed-counter';
    final owner = _TestBinding(
      ViewModelSpec<_CounterViewModel>(
        builder: _CounterViewModel.new,
        key: key,
      ),
    );
    addTearDown(owner.dispose);
    final states = <int>[];
    owner.listenState<_CounterViewModel, int>(
      owner.spec,
      onChanged: (_, state) => states.add(state),
    );

    // The type argument is part of the identity, so this is another instance.
    final other = owner.read<StateViewModel<int>>(
      ViewModelSpec<StateViewModel<int>>(
        builder: _CounterViewModel.new,
        key: key,
      ),
    );
    expect(other, isNot(same(owner.viewModel)));
    owner.viewModel.set(1);

    expect(states, [1]);
  });

  test('a binding that only listens can follow a recycle from onUpdate', () {
    final owner = _TestBinding(
      ViewModelSpec<_CounterViewModel>(
        builder: _CounterViewModel.new,
        key: 'lifecycle-regression-listen-only-counter',
      ),
    );
    addTearDown(owner.dispose);
    final service = _ListeningBinding(owner.spec);
    addTearDown(service.dispose);

    owner.recycle(owner.viewModel);
    owner.viewModel.set(1);

    expect(service.events, [1]);
  });

  test('a parent keeps listening after its child is recycled', () {
    final counterSpec = ViewModelSpec<_CounterViewModel>(
      builder: _CounterViewModel.new,
      key: 'lifecycle-regression-recycled-child',
    );
    final events = <int>[];
    final owner = _TestBinding(
      ViewModelSpec<_ListeningParentViewModel>(
        builder: () => _ListeningParentViewModel(counterSpec, events),
      ),
    );
    addTearDown(owner.dispose);
    owner.viewModel.counter.set(1);

    owner.recycle(owner.viewModel.counter);
    owner.viewModel.counter.set(2);

    expect(events, [1, 2]);
  });

  test('listen* follows a replacement resolved during the recycle', () {
    // The recycled counter still changes while it is disposed.
    final counterSpec = ViewModelSpec<_CounterViewModel>(
      builder: _PlayerViewModel.new,
      key: 'lifecycle-regression-reentrant-child',
    );
    // The parent holds the counter first, so it hears the recycle first. Its
    // notification makes the owner resolve the replacement while the owner is
    // still attached to the recycled counter.
    final owner = _TestBinding(
      ViewModelSpec<_ListeningParentViewModel>(
        builder: () => _ListeningParentViewModel(counterSpec, []),
      ),
    );
    addTearDown(owner.dispose);
    final events = <int>[];
    owner
      ..listen(owner.spec, onChanged: () => owner.read(counterSpec).set(5))
      ..listenState<_CounterViewModel, int>(
        counterSpec,
        onChanged: (_, value) => events.add(value),
      );

    owner.recycle(owner.read(counterSpec));
    expect(events, [5]);

    owner.read(counterSpec).set(6);
    expect(events, [5, 6]);
  });

  test('listen* registers under the key its instance was resolved with', () {
    final owner = _TestBinding(_FreshKeyFactory());
    final keeper = ViewModelBinding();
    addTearDown(owner.dispose);
    addTearDown(keeper.dispose);
    var notifications = 0;
    owner.listen(owner.spec, onChanged: () => notifications++);
    final counter = keeper.readCached<_CounterViewModel>()..set(1);
    expect(notifications, 1);

    owner.unbind(counter);
    counter.set(2);
    expect(notifications, 1);
  });

  test('listen* on a binding that resolves through another one ends with it',
      () {
    final owner = _TestBinding(
      ViewModelSpec<_CounterViewModel>(builder: _CounterViewModel.new),
    );
    addTearDown(owner.dispose);
    final facade = _FacadeBinding(owner);
    addTearDown(facade.dispose);
    var notifications = 0;
    facade.listen(owner.spec, onChanged: () => notifications++);
    owner.viewModel.set(1);
    expect(notifications, 1);

    facade.dispose();
    // The other binding is still alive, but nothing would end a new listener.
    expect(
      () => facade.listen(owner.spec, onChanged: () => notifications++),
      throwsA(isA<ViewModelError>()),
    );
    owner.viewModel.set(2);
    expect(notifications, 1);
  });

  test('listen* of a facade follows the instance it attaches itself', () {
    final spec = ViewModelSpec<_CounterViewModel>(
      builder: _CounterViewModel.new,
      key: 'lifecycle-regression-facade-counter',
    );
    final owner = _TestBinding(spec);
    addTearDown(owner.dispose);
    final facade = _FacadeBinding(owner);
    addTearDown(facade.dispose);
    final states = <(String, int)>[];
    void listen(String name) => facade.listenState<_CounterViewModel, int>(
          spec,
          onChanged: (_, state) => states.add((name, state)),
        );
    listen('first');
    facade.read(spec).set(1);

    facade.recycle(owner.viewModel);
    listen('second');
    facade.read(spec).set(2);
    final expected = [('first', 1), ('first', 2), ('second', 2)];
    expect(states, unorderedEquals(expected));

    facade.unbind(owner.viewModel);
    owner.viewModel.set(3);
    expect(states, unorderedEquals(expected));
  });

  test('a facade that adopts one instance still ends its other listeners', () {
    final spec = ViewModelSpec.arg<_CounterViewModel, int>(
      builder: (_) => _CounterViewModel(),
      key: (id) => ('lifecycle-regression-facade-item', id),
    );
    final owner = ViewModelBinding();
    addTearDown(owner.dispose);
    final facade = _FacadeBinding(owner);
    final events = <(int, int)>[];
    for (final id in [1, 2]) {
      facade.listenState<_CounterViewModel, int>(
        spec(id),
        onChanged: (_, value) => events.add((id, value)),
      );
    }

    // From here on the facade holds the first one itself.
    facade
      ..read(spec(1))
      ..dispose();
    owner.read(spec(1)).set(5);
    owner.read(spec(2)).set(6);
    expect(events, isEmpty);
  });

  for (final release in <String, void Function(_TestBinding)>{
    'unbind': (owner) => owner.unbind(owner.viewModel),
    'dispose': (owner) => owner.dispose(),
  }.entries) {
    test('listen* of a facade ends with its instance, ${release.key}', () {
      final spec = ViewModelSpec<_CounterViewModel>(
        builder: _CounterViewModel.new,
        key: 'lifecycle-regression-released-counter',
      );
      final owner = _TestBinding(spec);
      addTearDown(owner.dispose);
      final facade = _FacadeBinding(owner);
      addTearDown(facade.dispose);
      final states = <int>[];
      facade.listenState<_CounterViewModel, int>(
        spec,
        onChanged: (_, state) => states.add(state),
      );
      final released = owner.viewModel;

      release.value(owner);
      expect(released.isDisposed, isTrue);
      facade.read(spec).set(1);
      expect(states, isEmpty);
    });
  }

  test('listen* of a facade stays on its instance when the key changes', () {
    final factory = _RotatingKeyFactory();
    final owner = ViewModelBinding();
    addTearDown(owner.dispose);
    final facade = _FacadeBinding(owner);
    addTearDown(facade.dispose);
    final states = <int>[];
    facade.listenState<_CounterViewModel, int>(
      factory,
      onChanged: (_, state) => states.add(state),
    );
    final listened = owner.readCached<_CounterViewModel>(key: 'rotating-0');

    for (var resolved = 0; resolved < 3; resolved++) {
      facade.read(factory).set(-1);
    }
    expect(states, [-1]);
    listened.set(1);
    expect(states, [-1, 1]);
  });

  test('listen* of a facade ignores its own unkeyed instance', () {
    final owner = _TestBinding(
      ViewModelSpec<_CounterViewModel>(builder: _CounterViewModel.new),
    );
    addTearDown(owner.dispose);
    final facade = _FacadeBinding(owner);
    addTearDown(facade.dispose);
    final states = <int>[];
    facade.listenState<_CounterViewModel, int>(
      owner.spec,
      onChanged: (_, state) => states.add(state),
    );

    final own = facade.read(owner.spec);
    expect(own, isNot(same(owner.viewModel)));
    own.set(10);
    owner.viewModel.set(1);

    expect(states, [1]);
  });

  test('unbind and reset end a listen* registration', () {
    final spec = ViewModelSpec<_CounterViewModel>(
      builder: _CounterViewModel.new,
      key: 'lifecycle-regression-ended-counter',
      aliveForever: true,
    );
    final owner = _TestBinding(spec);
    addTearDown(owner.dispose);
    var notifications = 0;

    owner.listen(spec, onChanged: () => notifications++);
    owner.unbind(owner.viewModel);
    owner.viewModel.set(1);
    expect(notifications, 0);

    owner.listen(spec, onChanged: () => notifications++);
    ViewModel.reset();
    owner.viewModel.set(1);
    expect(notifications, 0);

    // The same holds while it waits for the replacement of a recycled instance.
    owner.listen(spec, onChanged: () => notifications++);
    owner.recycle(owner.viewModel);
    ViewModel.reset();
    owner.viewModel.set(1);
    expect(notifications, 0);
  });

  test('reset does not refresh a binding that is still alive', () {
    final service = _ListeningBinding(
      ViewModelSpec<_CounterViewModel>(
        builder: _CounterViewModel.new,
        key: 'lifecycle-regression-reset-counter',
      ),
    );
    addTearDown(service.dispose);

    // Its onUpdate resolves the counter, which a running reset rejects.
    ViewModel.reset();

    expect(service.updates, 0);
  });

  for (final watch in [false, true]) {
    test(
      'disposed binding rejects ${watch ? 'watch' : 'read'} tag batches',
      () {
        var disposals = 0;
        final owner = _TestBinding(
          ViewModelSpec<_ResourceViewModel>(
            builder: () => _ResourceViewModel(() => disposals++),
            key: 'lifecycle-regression-tagged-resource',
            tag: 'lifecycle-regression-tag',
          ),
        );
        final disposedBinding = ViewModelBinding();
        addTearDown(owner.dispose);
        addTearDown(disposedBinding.dispose);

        expect(owner.viewModel.refHandler.owners, [owner]);
        disposedBinding.dispose();

        expect(
          () => watch
              ? disposedBinding.watchCachesByTag<_ResourceViewModel>(
                  'lifecycle-regression-tag',
                )
              : disposedBinding.readCachesByTag<_ResourceViewModel>(
                  'lifecycle-regression-tag',
                ),
          throwsA(isA<ViewModelError>()),
        );

        expect(owner.viewModel.refHandler.owners, [owner]);
        expect(owner.viewModel.hasListeners, isFalse);
        owner.dispose();
        expect(disposals, 1);
      },
    );
  }

  test('failed constructor cancels its registered subscription', () {
    final events = StreamController<int>.broadcast(sync: true);
    addTearDown(events.close);
    final received = <int>[];
    var disposals = 0;
    final owner = _TestBinding(
      ViewModelSpec<_FailingSubscriptionViewModel>(
        builder: () => _FailingSubscriptionViewModel(
          events.stream,
          received.add,
          () => disposals++,
        ),
      ),
    );
    addTearDown(owner.dispose);

    expect(() => owner.viewModel, throwsA(isA<StateError>()));
    expect(disposals, 1);
    events.add(1);
    expect(received, isEmpty);

    owner.dispose();
    ViewModel.reset();
    expect(disposals, 1);
  });

  test('successful construction keeps cleanup until normal disposal', () {
    var disposals = 0;
    final owner = _TestBinding(
      ViewModelSpec<_ResourceViewModel>(
        builder: () => _ResourceViewModel(() => disposals++),
      ),
    );
    addTearDown(owner.dispose);

    expect(owner.viewModel.isDisposed, isFalse);
    expect(disposals, 0);

    owner.dispose();
    owner.dispose();
    expect(disposals, 1);
  });

  test('failed parent cleans its resources and committed child once', () {
    var parentDisposals = 0;
    var childDisposals = 0;
    final childSpec = ViewModelSpec<_ResourceViewModel>(
      builder: () => _ResourceViewModel(() => childDisposals++),
    );
    final owner = _TestBinding(
      ViewModelSpec<_FailingParentViewModel>(
        builder: () =>
            _FailingParentViewModel(childSpec, () => parentDisposals++),
      ),
    );
    addTearDown(owner.dispose);

    expect(() => owner.viewModel, throwsA(isA<StateError>()));
    expect(parentDisposals, 1);
    expect(childDisposals, 1);

    owner.dispose();
    ViewModel.reset();
    expect(parentDisposals, 1);
    expect(childDisposals, 1);
  });

  test('rollback after untracked disposal does not repeat cleanup', () {
    var disposals = 0;
    final owner = _TestBinding(
      ViewModelSpec<_ResourceViewModel>(
        builder: () {
          ViewModel.reset();
          return _ResourceViewModel(() => disposals++);
        },
      ),
    );
    addTearDown(owner.dispose);

    expect(() => owner.viewModel, throwsA(isA<ViewModelError>()));
    expect(disposals, 1);

    owner.dispose();
    ViewModel.reset();
    expect(disposals, 1);
  });
}
