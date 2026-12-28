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

/// Hands out a cancellation that fails.
class _Stubborn with ViewModel {
  @override
  Function() listen({required VoidCallback onChanged}) => () => throw 'cancel';
}

/// Records every hook, or throws its name.
class _Observer extends ViewModelLifecycle {
  _Observer([this.log]);
  final List<String>? log;

  void _run(String hook) {
    if (log case final log?) return log.add(hook);
    throw hook;
  }

  @override
  void onCreate(ViewModel viewModel, InstanceArg arg) => _run('create');
  @override
  void onBind(ViewModel viewModel, InstanceArg arg, String id) => _run('bind');
  @override
  void onUnbind(ViewModel viewModel, InstanceArg arg, String id) =>
      _run('unbind');
  @override
  void onDispose(ViewModel viewModel, InstanceArg arg) => _run('dispose');
}

void main() {
  late List<(Object, ErrorType)> errors;
  setUp(() {
    ViewModel.reset();
    errors = [];
    ViewModel.initialize(
      config: ViewModelConfig(
        onError: (error, _, type) => errors.add((error, type)),
      ),
    );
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
    addTearDown(ViewModel.addLifecycle(_Observer(log)));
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

  test('a throwing observer does not stop the next one', () {
    final log = <String>[];
    addTearDown(ViewModel.addLifecycle(_Observer()));
    addTearDown(ViewModel.addLifecycle(_Observer(log)));
    final host = ViewModelBinding()..read(ViewModelSpec(builder: _Counter.new));
    host.dispose();
    expect(log, ['create', 'bind', 'unbind', 'dispose']);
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
