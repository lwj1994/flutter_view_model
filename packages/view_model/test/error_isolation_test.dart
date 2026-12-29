import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/view_model.dart';

class _Counter extends StateViewModel<int> {
  _Counter({this.disposeError, super.equals}) : super(state: 0);

  final Object? disposeError;

  void set(int value) => setState(value);
  void cleanUpWith(VoidCallback block) => addDispose(block);

  @override
  void dispose() {
    super.dispose();
    if (disposeError case final error?) throw error;
  }
}

class _Host with ViewModelBinding {
  int updates = 0;

  @override
  void onUpdate() {
    super.onUpdate();
    updates++;
  }
}

/// The hooks of an observer, in the order of a life.
const _hooks = ['create', 'bind', 'unbind', 'dispose'];

/// Hands out a cancellation that fails.
class _Stubborn with ViewModel {
  @override
  Function() listen({required VoidCallback onChanged}) => () => throw 'cancel';
}

enum _Failure { none, beforeSuper, afterSuper }

/// Fails in `onDispose` as [failure] says, and logs its cleanup.
class _Failing with ViewModel {
  _Failing(this.failure, this.log) {
    addDispose(() => log.add('addDispose'));
  }

  final _Failure failure;
  final List<String> log;

  _Counter get child => viewModelBinding.read(_childSpec);
  static final _childSpec = ViewModelSpec(builder: _Counter.new);

  @override
  void onDispose(InstanceArg arg) {
    if (failure == _Failure.beforeSuper) throw failure;
    super.onDispose(arg);
    if (failure == _Failure.afterSuper) throw failure;
  }

  @override
  void dispose() {
    super.dispose();
    log.add('dispose()');
  }
}

/// Fails in the same way, but only after `onDispose` has returned.
class _FailingLater extends _Failing {
  _FailingLater(super.failure, super.log);

  @override
  Future<void> onDispose(InstanceArg arg) async {
    await null;
    super.onDispose(arg);
  }
}

/// Calls [onHook] with the name of every hook.
class _Observer extends ViewModelLifecycle {
  _Observer(this.onHook);
  final void Function(String hook) onHook;

  @override
  void onCreate(ViewModel viewModel, InstanceArg arg) => onHook('create');
  @override
  void onBind(ViewModel viewModel, InstanceArg arg, String id) =>
      onHook('bind');
  @override
  void onUnbind(ViewModel viewModel, InstanceArg arg, String id) =>
      onHook('unbind');
  @override
  void onDispose(ViewModel viewModel, InstanceArg arg) => onHook('dispose');
}

void main() {
  late List<(Object, ErrorType)> errors;
  void initialize() => ViewModel.initialize(
        config: ViewModelConfig(
          onError: (error, _, type) => errors.add((error, type)),
        ),
      );
  setUp(() {
    ViewModel.reset();
    errors = [];
    initialize();
  });
  tearDown(ViewModel.reset);

  test('a throwing state listener stops neither the others nor the refresh',
      () {
    final spec = ViewModelSpec(builder: _Counter.new);
    final host = _Host();
    addTearDown(host.dispose);
    final values = <int>[];
    var notifications = 0;
    host
      ..listenState<_Counter, int>(spec, onChanged: (_, __) => throw 'listener')
      ..listenState<_Counter, int>(spec, onChanged: (_, it) => values.add(it))
      ..listen(spec, onChanged: () => notifications++);

    host.watch(spec).set(1);
    expect(errors, [('listener', ErrorType.listener)]);
    expect(values, [1]);
    expect(notifications, 1);
    expect(host.updates, 1);
  });

  test('a throwing cleanup does not stop the rest of the disposal', () {
    final log = <String>[];
    ViewModel.addLifecycle(_Observer(log.add));
    final host = ViewModelBinding();
    final viewModel = host.read(
      ViewModelSpec(builder: () => _Counter(disposeError: 'dispose()')),
    );
    viewModel
      ..cleanUpWith(() => throw 'addDispose')
      ..cleanUpWith(() => log.add('cleanup'));
    log.clear();

    host.dispose();
    expect(errors, [
      ('addDispose', ErrorType.dispose),
      ('dispose()', ErrorType.dispose),
    ]);
    expect(log, ['unbind', 'cleanup', 'dispose']);
  });

  for (final MapEntry(key: name, value: create) in {
    'an onDispose': _Failing.new,
    'an async onDispose': _FailingLater.new,
  }.entries) {
    for (final failure in _Failure.values) {
      test('a ViewModel cleans up once, $name fails: ${failure.name}',
          () async {
        final log = <String>[];
        final host = ViewModelBinding();
        final viewModel = host.read(
          ViewModelSpec(builder: () => create(failure, log)),
        );
        final child = viewModel.child;
        ViewModel.addLifecycle(_Observer(log.add));

        host.dispose();
        await pumpEventQueue();
        expect(errors, [
          if (failure != _Failure.none) (failure, ErrorType.dispose),
        ]);
        expect(log, [
          'unbind', // The host leaves the ViewModel
          'unbind', // and its child.
          'addDispose',
          'unbind', // The ViewModel leaves the child,
          'dispose', // which has no owner left.
          'dispose()',
          'dispose',
        ]);
        expect(viewModel.isDisposed, isTrue);
        expect(child.isDisposed, isTrue);
      });
    }

    test('an instance that never got an owner cleans up when $name fails',
        () async {
      final log = <String>[];
      final host = ViewModelBinding();
      addTearDown(host.dispose);
      final spec = ViewModelSpec(
        builder: () {
          // The Store of the new instance is gone before it is complete.
          ViewModel.reset();
          initialize();
          return create(_Failure.beforeSuper, log);
        },
      );

      expect(() => host.read(spec), throwsA(isA<ViewModelError>()));
      await pumpEventQueue();
      expect(errors, [(_Failure.beforeSuper, ErrorType.dispose)]);
      expect(log, ['addDispose', 'dispose()']);
    });
  }

  for (final (index, change) in _hooks.indexed) {
    test('observers can come and go while "$change" is delivered', () {
      final heard = <String, List<String>>{};
      Function() observe(String name, [VoidCallback? onChange]) {
        final hooks = heard[name] = [];
        return ViewModel.addLifecycle(_Observer((hook) {
          hooks.add(hook);
          if (hook == change) onChange?.call();
        }));
      }

      late final Function() removeFirst, removeSecond;
      removeFirst = observe('first', () {
        removeFirst();
        removeSecond();
        observe('late');
      });
      removeSecond = observe('second');
      observe('third');

      ViewModelBinding()
        ..read(ViewModelSpec(builder: _Counter.new))
        ..dispose();
      expect(heard, {
        'first': _hooks.sublist(0, index + 1),
        'second': _hooks.sublist(0, index),
        'third': _hooks,
        'late': _hooks.sublist(index + 1),
      });
      expect(errors, isEmpty);
    });
  }

  test('a throwing observer does not stop the next one', () {
    final log = <String>[];
    ViewModel.addLifecycle(_Observer((hook) => throw hook));
    ViewModel.addLifecycle(_Observer(log.add));
    final host = ViewModelBinding()..read(ViewModelSpec(builder: _Counter.new));
    host.dispose();
    expect(log, _hooks);
    expect(errors, [
      ('create', ErrorType.lifecycle),
      ('bind', ErrorType.lifecycle),
      ('unbind', ErrorType.lifecycle),
      ('dispose', ErrorType.dispose),
    ]);
  });

  test('a failing cancellation leaves no other listener behind', () {
    final stubborn = ViewModelSpec(builder: _Stubborn.new);
    final shared = ViewModelSpec(builder: _Counter.new, key: 'error-isolation');
    final keeper = ViewModelBinding();
    addTearDown(keeper.dispose);
    final viewModel = keeper.read(shared);
    ViewModelBinding()
      ..watch(stubborn)
      ..watch(shared)
      ..dispose();
    expect(viewModel.hasListeners, isFalse);
    ViewModelBinding()
      ..listen(stubborn, onChanged: () {})
      ..listen(shared, onChanged: () {})
      ..dispose();
    expect(viewModel.hasListeners, isFalse);
    expect(errors, [
      ('cancel', ErrorType.dispose),
      ('cancel', ErrorType.dispose),
    ]);
  });

  test('an error of the equality check is reported', () {
    final host = ViewModelBinding();
    addTearDown(host.dispose);
    host
        .read(ViewModelSpec(
          builder: () => _Counter(equals: (_, __) => throw 'equals'),
        ))
        .set(1);
    expect(errors, [('equals', ErrorType.listener)]);
  });
}
