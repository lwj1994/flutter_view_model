import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/src/get_instance/manager.dart';
import 'package:view_model/view_model.dart';
import 'package:view_model/src/view_model/util.dart';

import 'test_widget.dart';

class MyViewModelLifecycle extends ViewModelLifecycle {
  int onCreateCount = 0;
  int onDisposeCount = 0;
  int onAddWatcherCount = 0;
  int onRemoveWatcherCount = 0;
  ViewModel? lastViewModel;

  @override
  void onBind(ViewModel viewModel, InstanceArg arg, String? newWatchId) {
    debugPrint("MyViewModelLifecycle onBind $viewModel $arg $newWatchId");
    onAddWatcherCount++;
    lastViewModel = viewModel;
  }

  @override
  void onCreate(ViewModel viewModel, InstanceArg arg) {
    debugPrint("MyViewModelLifecycle onCreate $viewModel  $arg");
    onCreateCount++;
    lastViewModel = viewModel;
  }

  @override
  void onDispose(ViewModel viewModel, InstanceArg arg) {
    debugPrint("MyViewModelLifecycle onDispose $viewModel    $arg");
    onDisposeCount++;
    lastViewModel = viewModel;
  }

  @override
  void onUnbind(ViewModel viewModel, InstanceArg arg, String? removedWatchId) {
    debugPrint("MyViewModelLifecycle onUnbind $viewModel $arg $removedWatchId");
    onRemoveWatcherCount++;
    lastViewModel = viewModel;
  }
}

class ThrowingHashKey {
  const ThrowingHashKey();

  @override
  int get hashCode => throw StateError('hashCode failure');

  @override
  bool operator ==(Object other) => identical(this, other);
}

class ReentrantStateVM extends StateViewModel<int> {
  ReentrantStateVM() : super(state: 0);

  void increment() {
    setState(state + 1);
  }
}

/// Resets the library with a new configuration until the test ends.
void _configure(ViewModelConfig config) {
  void restore([ViewModelConfig? config]) {
    ViewModel.reset();
    ViewModel.initialize(
      config: config ?? ViewModelConfig(isLoggingEnabled: true),
    );
  }

  restore(config);
  addTearDown(restore);
}

/// Collects the errors that the library reports until the test ends.
List<(String, ErrorType)> _captureErrors({
  bool Function(dynamic previous, dynamic state)? equals,
}) {
  final errors = <(String, ErrorType)>[];
  _configure(ViewModelConfig(
    equals: equals,
    onError: (error, _, type) => errors.add(('$error', type)),
  ));
  return errors;
}

/// Collects what the library logs until the test ends.
List<String> _captureLogs() {
  _configure(ViewModelConfig(isLoggingEnabled: true));
  final logs = <String>[];
  final original = debugPrint;
  debugPrint = (message, {wrapWidth}) => logs.add('$message');
  addTearDown(() => debugPrint = original);
  return logs;
}

void main() {
  group('view_model lifecycle and features', () {
    late MyViewModelLifecycle lifecycleObserver;
    late Function() removeLifecycle;

    setUp(() {
      lifecycleObserver = MyViewModelLifecycle();
      ViewModel.initialize(
        config: ViewModelConfig(isLoggingEnabled: true),
      );
      removeLifecycle = ViewModel.addLifecycle(lifecycleObserver);
    });

    tearDown(() {
      removeLifecycle();
    });

    test("dispose error", () async {
      final vm = instanceManager.getNotifier(
          factory: InstanceFactory<DisposeErrorViewModel>(
        builder: () {
          return DisposeErrorViewModel();
        },
        arg: const InstanceArg(bindingId: "watchId1"),
      ));
      final vmIns = vm.instance;
      vm.unbindAll();

      await Future.delayed(const Duration(milliseconds: 100));
      assert(vm.bindingIds.isEmpty);
      assert(vmIns.isDisposed);
    });

    test("batch_set_state", () async {
      final viewModel = TestStatelessViewModel();
      var c = 0;
      viewModel.listen(onChanged: () {
        c++;
        debugPrint("batch_set_state $c");
      });

      viewModel.notifyListeners();
      viewModel.notifyListeners();
      viewModel.notifyListeners();
      await Future.delayed(const Duration(milliseconds: 100));
      assert(c == 3);
    });

    test("changeNotifier_set_state", () async {
      late final ChangeNotifierVM viewModel = ChangeNotifierVM();
      var c = 0;
      viewModel.listen(onChanged: () {
        c++;
      });
      viewModel.notifyListeners();
      viewModel.notifyListeners();
      viewModel.notifyListeners();
      await Future.delayed(const Duration(milliseconds: 100));
      assert(c == 3);
    });

    test("lifecycle callbacks", () async {
      final factory = TestStatelessViewModelFactory(keyV: 'lifecycle_test');
      final vmProvider = ViewModelSpec<TestStatelessViewModel>(
        builder: factory.build,
        key: factory.key(),
      );

      // Create (and watch)
      final vm = instanceManager.getNotifier<TestStatelessViewModel>(
        factory: InstanceFactory<TestStatelessViewModel>(
          builder: vmProvider.builder,
          arg: InstanceArg(
            key: vmProvider.key,
            bindingId: 'binder1',
          ),
        ),
      );

      expect(lifecycleObserver.onCreateCount, 1);
      expect(lifecycleObserver.onAddWatcherCount, 1);
      expect(lifecycleObserver.lastViewModel, isA<TestStatelessViewModel>());

      // Add another watcher
      vm.bind('binder2');
      expect(lifecycleObserver.onAddWatcherCount, 2);

      // Remove watcher
      vm.unbind('binder1');
      expect(lifecycleObserver.onRemoveWatcherCount, 1);

      // Remove last watcher -> dispose
      vm.unbind('binder2');
      await Future.delayed(Duration.zero);
      expect(lifecycleObserver.onDisposeCount, 1);
    });

    test("readCached and maybeReadCached", () {
      // Setup a cached instance
      final factory = InstanceFactory<TestStatelessViewModel>(
        builder: () => TestStatelessViewModel(),
        arg: const InstanceArg(key: 'cached_key'),
      );
      instanceManager.getNotifier<TestStatelessViewModel>(factory: factory);

      // maybeReadCached success
      final found =
          ViewModel.maybeReadCached<TestStatelessViewModel>(key: 'cached_key');
      expect(found, isNotNull);

      // maybeReadCached fail
      final notFound =
          ViewModel.maybeReadCached<TestStatelessViewModel>(key: 'missing_key');
      expect(notFound, isNull);

      // readCached success
      final found2 =
          ViewModel.readCached<TestStatelessViewModel>(key: 'cached_key');
      expect(found2, isNotNull);

      // readCached fail
      expect(
        () => ViewModel.readCached<TestStatelessViewModel>(key: 'missing_key'),
        throwsA(isA<ViewModelError>()),
      );
    });

    test('maybeReadCached only swallows ViewModelError', () {
      const key = ThrowingHashKey();
      expect(
        () => ViewModel.maybeReadCached<TestStatelessViewModel>(key: key),
        throwsA(isA<StateError>()),
      );
    });

    test("readCached by tag", () {
      final factory = InstanceFactory<TestStatelessViewModel>(
        builder: () => TestStatelessViewModel(),
        arg: const InstanceArg(tag: 'cached_tag'),
      );
      instanceManager.getNotifier<TestStatelessViewModel>(factory: factory);

      final found =
          ViewModel.readCached<TestStatelessViewModel>(tag: 'cached_tag');
      expect(found, isNotNull);
      expect(found.tag, 'cached_tag');

      expect(
        () => ViewModel.readCached<TestStatelessViewModel>(tag: 'missing_tag'),
        throwsA(isA<ViewModelError>()),
      );
    });

    test("update method", () async {
      final vm = TestStatelessViewModel();
      bool updated = false;
      vm.listen(onChanged: () => updated = true);

      await vm.update(() async {
        // do work
      });

      expect(updated, isTrue);
    });

    test('notifyListeners supports removing listeners during iteration', () {
      final vm = TestStatelessViewModel();
      int callbackCount = 0;
      late Function() removeSelf;
      removeSelf = vm.listen(onChanged: () {
        callbackCount++;
        removeSelf();
      });

      expect(vm.notifyListeners, returnsNormally);
      expect(callbackCount, 1);
      expect(vm.hasListeners, isFalse);
    });

    test('state listeners support removing listeners during iteration', () {
      final vm = ReentrantStateVM();
      int stateCallbacks = 0;
      int normalCallbacks = 0;

      late Function() removeStateListener;
      removeStateListener = vm.listenState(onChanged: (_, __) {
        stateCallbacks++;
        removeStateListener();
      });

      late Function() removeListener;
      removeListener = vm.listen(onChanged: () {
        normalCallbacks++;
        removeListener();
      });

      expect(vm.increment, returnsNormally);
      expect(stateCallbacks, 1);
      expect(normalCallbacks, 1);
      expect(vm.hasListeners, isFalse);
    });

    test("addDispose", () async {
      final vm = DisposeTestVM();
      bool called = false;
      vm.addDisposeCallback(() {
        called = true;
      });

      final handle = instanceManager.getNotifier(
          factory: InstanceFactory(
              builder: () => vm, arg: const InstanceArg(key: "dispose_test")));

      handle.unbindAll();
      await Future.delayed(const Duration(microseconds: 100));
      expect(called, isTrue);
    });

    test('StackPathLocator works', () {
      final locator = StackPathLocator();
      expect(locator.ready, isFalse);

      final path = locator.getCurrentObjectPath();
      expect(path, isNotNull);
      expect(locator.ready, path.isNotEmpty);

      final path2 = locator.getCurrentObjectPath();
      expect(path, path2); // Should be cached
    });
  });

  group('ChangeNotifierViewModel Specific', () {
    test('addListener delegates to listen', () {
      final vm = TestChangeNotifierViewModel();
      bool called = false;
      vm.addListener(() {
        called = true;
      });

      vm.notify();
      // Wait for stream
      expect(Future.delayed(Duration.zero).then((_) => called),
          completion(isTrue));
    });
  });

  group('ViewModelLifecycle Extended', () {
    test('addLifecycle returns remover and multiple observers work', () async {
      final l1 = TestViewModelLifecycle();
      final l2 = TestViewModelLifecycle();

      final r1 = ViewModel.addLifecycle(l1);
      final r2 = ViewModel.addLifecycle(l2);

      final vm = instanceManager.getNotifier(
        factory: InstanceFactory<TestModel>(
          builder: () => TestModel(),
          arg: const InstanceArg(key: 'multi_lifecycle_vm'),
        ),
      );

      expect(l1.onCreateCount, 1);
      expect(l2.onCreateCount, 1);

      // Test remover
      r1();

      final vm2 = instanceManager.getNotifier(
        factory: InstanceFactory<TestModel>(
          builder: () => TestModel(),
          arg: const InstanceArg(key: 'multi_lifecycle_vm_2'),
        ),
      );

      await Future.delayed(const Duration(milliseconds: 20));
      expect(l1.onCreateCount, 1); // Should not increase
      expect(l2.onCreateCount, 2); // Should increase

      r2();
    });

    test('a remover called twice keeps another registration', () {
      final observer = TestViewModelLifecycle();
      final remove = ViewModel.addLifecycle(observer);
      addTearDown(ViewModel.addLifecycle(observer));
      remove();
      remove();

      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      binding.read(ViewModelSpec(builder: TestModel.new));
      expect(observer.onCreateCount, 1);
    });
  });

  group('Coverage Edge Cases', () {
    test('ViewModel.maybeReadCached returns null on error/missing', () {
      expect(ViewModel.maybeReadCached<TestModel>(key: 'non_existent'), isNull);
    });

    test('ViewModel.removeLifecycle', () {
      final l = TestViewModelLifecycle();
      ViewModel.addLifecycle(l);
      ViewModel.removeLifecycle(l);
      // verify it's removed by creating a VM and checking counts
      final vm = instanceManager.getNotifier(
        factory: InstanceFactory<TestModel>(
          builder: () => TestModel(),
          arg: const InstanceArg(key: 'lifecycle_test_vm'),
        ),
      );
      expect(l.onCreateCount, 0);
    });

    test('ViewModel removeListener', () {
      final vm = TestModel();
      bool called = false;
      void listener() => called = true;

      vm.listen(onChanged: listener);
      vm.removeListener(listener);
      vm.notifyListeners();

      expect(called, isFalse);
    });

    test('ViewModel notifyListeners handles listener error', () {
      final errors = _captureErrors();
      final vm = TestModel();
      var delivered = 0;
      vm.listen(onChanged: () {
        throw Exception("Test Listener Error");
      });
      vm.listen(onChanged: () => delivered++);

      vm.notifyListeners();

      expect(delivered, 1);
      expect(errors, [('Exception: Test Listener Error', ErrorType.listener)]);
    });

    test('ViewModel notifyListeners after dispose', () {
      final vm = DisposeTestVM();
      // recycle to dispose
      final handle = instanceManager.getNotifier(
          factory: InstanceFactory(
              builder: () => vm,
              arg: const InstanceArg(key: "dispose_notify")));
      handle.unbindAll();
      var calls = 0;
      vm.listen(onChanged: () => calls++);

      vm.notifyListeners();

      expect(calls, 0);
    });

    test('StateViewModel edge cases', () {
      final vm = CoverageStateVM();

      // previousState initial is null
      expect(vm.previousState, isNull);

      vm.increment();
      expect(vm.previousState, 0);
      expect(vm.state, 1);

      // removeStateListener
      bool stateCalled = false;
      void stateListener(int? p, int n) => stateCalled = true;
      vm.listenState(onChanged: stateListener);
      vm.removeStateListener(stateListener);
      vm.increment();
      expect(stateCalled, isFalse);

      // setState after dispose
      final handle = instanceManager.getNotifier(
          factory: InstanceFactory(
              builder: () => vm, arg: const InstanceArg(key: "dispose_state")));
      handle.unbindAll();

      vm.forceSetState(100); // Should log and return
      expect(vm.state, 2);
    });

    test('AutoDisposeController handles error', () {
      final errors = _captureErrors();
      final vm = DisposeTestVM();
      var released = false;
      vm.addDisposeCallback(() {
        throw Exception("Dispose Error");
      });
      vm.addDisposeCallback(() => released = true);

      final handle = instanceManager.getNotifier(
          factory: InstanceFactory(
              builder: () => vm,
              arg: const InstanceArg(key: "dispose_error_auto")));

      // Should not throw
      handle.unbindAll();

      expect(released, isTrue);
      expect(vm.isDisposed, isTrue);
      expect(errors, [('Exception: Dispose Error', ErrorType.dispose)]);
    });
  });

  group('ViewModel core helpers (merged)', () {
    test('maybeReadCached returns null for missing key/tag', () {
      final resByKey = ViewModel.maybeReadCached<TestModel>(key: 'nope');
      final resByTag = ViewModel.maybeReadCached<TestModel>(tag: 'none');
      expect(resByKey, isNull);
      expect(resByTag, isNull);
    });

    test('readCached throws when disposed', () {
      final ref = _CoreRef();
      final fac = ViewModelSpec<TestModel>(
        builder: () => TestModel(),
        key: () => 'dispose_key',
      );
      final vm = ref.watch(fac);
      vm.dispose();
      expect(
        () => ViewModel.readCached<TestModel>(key: 'dispose_key'),
        throwsA(isA<ViewModelError>()),
      );
      ref.dispose();
    });

    test('update() triggers notifyListeners', () async {
      final binding = _CoreRef();
      addTearDown(binding.dispose);
      final vm = binding.read(
        ViewModelSpec<TestModel>(builder: TestModel.new),
      );
      int hit = 0;
      final disposer = vm.listen(onChanged: () => hit++);
      await vm.update(() {
        // mutate
      });
      expect(hit, 1);
      disposer();
    });

    test('update() notifies synchronously for synchronous work', () async {
      final binding = _CoreRef();
      addTearDown(binding.dispose);
      final vm = binding.read(
        ViewModelSpec<TestModel>(builder: TestModel.new),
      );
      var hits = 0;
      final disposer = vm.listen(onChanged: () => hits++);

      final completion = vm.update(() {});

      expect(hits, 1);
      await completion;
      disposer();
    });

    test('update() does not notify when work fails', () async {
      final binding = _CoreRef();
      addTearDown(binding.dispose);
      final vm = binding.read(
        ViewModelSpec<TestModel>(builder: TestModel.new),
      );
      var hits = 0;
      final disposer = vm.listen(onChanged: () => hits++);

      expect(
        () => vm.update(() => throw StateError('sync failure')),
        throwsStateError,
      );
      await expectLater(
        vm.update(() async => throw StateError('async failure')),
        throwsStateError,
      );

      expect(hits, 0);
      disposer();
    });
  });

  group('ViewModel Key Equality (merged)', () {
    test('equal key objects resolve to same instance', () {
      final viewModel1 = instanceManager
          .getNotifier(
            factory: InstanceFactory<TestModel>(
              builder: () => TestModel(),
              arg: const InstanceArg(key: _MyKey('a')),
            ),
          )
          .instance;

      final viewModel2 = instanceManager
          .getNotifier(
            factory: InstanceFactory<TestModel>(
              builder: () => TestModel(),
              arg: const InstanceArg(key: _MyKey('a')),
            ),
          )
          .instance;

      expect(identical(viewModel1, viewModel2), isTrue);
    });
  });

  group('Factory Key Change Returns Different ViewModel', () {
    test(
        'different key returns different ViewModel instance via '
        'viewModelBinding.read', () {
      final viewModelBinding = _CoreRef();

      // Create factory with key1
      const factory1 = TestViewModelFactory(keyV: 'key1');
      final vm1 = viewModelBinding.read(factory1);

      // Create factory with key2
      const factory2 = TestViewModelFactory(keyV: 'key2');
      final vm2 = viewModelBinding.read(factory2);

      // Should be different instances
      expect(identical(vm1, vm2), isFalse);
      expect(vm1.hashCode, isNot(equals(vm2.hashCode)));

      viewModelBinding.dispose();
    });

    test('same key returns same ViewModel instance via viewModelBinding.read',
        () {
      final viewModelBinding = _CoreRef();

      // Create factory with same key
      const factory1 = TestViewModelFactory(keyV: 'same_key');
      const factory2 = TestViewModelFactory(keyV: 'same_key');

      final vm1 = viewModelBinding.read(factory1);
      final vm2 = viewModelBinding.read(factory2);

      // Should be the same instance
      expect(identical(vm1, vm2), isTrue);

      viewModelBinding.dispose();
    });

    test('null key returns same ViewModel instance for same type', () {
      final viewModelBinding = _CoreRef();

      // Create factory without key (null key)
      const factory1 = TestViewModelFactory();
      const factory2 = TestViewModelFactory();

      final vm1 = viewModelBinding.read(factory1);
      final vm2 = viewModelBinding.read(factory2);

      // With null key, viewModelBinding.read shares instance for same type
      expect(identical(vm1, vm2), isTrue);

      viewModelBinding.dispose();
    });
  });

  group('ViewModelLifecycle Basic (merged)', () {
    test('lifecycle receives create/add/remove/dispose', () async {
      final lc = _LC();
      final remove = ViewModel.addLifecycle(lc);
      final ref = _CoreRef();
      final provider = ViewModelSpec<TestModel>(
        builder: () => TestModel(),
        key: () => 'basic_lifecycle',
      );
      final vm = ref.watch(provider);
      await Future.delayed(const Duration(milliseconds: 20));
      expect(lc.created >= 1, isTrue);

      // Dispose via ViewModelBinding lifecycle
      ref.recycle(vm);
      await Future.delayed(const Duration(milliseconds: 20));

      expect(lc.disposed >= 1, isTrue);

      remove();
      ref.dispose();
    });
  });

  group('Coverage Tests', () {
    test('readCached does not find a recycled instance', () {
      final ref = _CoreRef();
      addTearDown(ref.dispose);
      final fac = ViewModelSpec<TestModel>(
        builder: () => TestModel(),
        key: () => 'readCached_disposed',
      );
      final vm = ref.watch(fac);
      expect(ref.readCached<TestModel>(key: fac.key()), same(vm));

      ref.recycle(vm);

      expect(vm.isDisposed, isTrue);
      expect(
        () => ref.readCached<TestModel>(key: fac.key()),
        throwsA(isA<ViewModelError>()),
      );
    });

    test('notifyListeners after dispose safely logs', () {
      final logs = _captureLogs();
      final ref = _CoreRef();
      addTearDown(ref.dispose);
      final vm = ref.watch(ViewModelSpec<TestModel>(builder: TestModel.new));
      ref.recycle(vm);
      logs.clear();

      // Now vm is disposed.
      vm.notifyListeners();

      expect(
          logs.single, contains('TestModel: notifyListeners after Disposed'));
    });

    test('setState after dispose safely logs', () {
      final logs = _captureLogs();
      final ref = _CoreRef();
      addTearDown(ref.dispose);
      final vm = ref.watch(
        ViewModelSpec<CoverageStateVM>(builder: CoverageStateVM.new),
      );
      ref.recycle(vm);
      logs.clear();

      // Now vm is disposed.
      vm.forceSetState(123);

      expect(logs.single, contains('CoverageStateVM: setState after Disposed'));
      expect(vm.state, 0);
    });

    test('onError is called when setState fails', () {
      final reported = _captureErrors(
        equals: (a, b) => throw Exception("Config Error"),
      );
      final ref = _CoreRef();
      addTearDown(ref.dispose);
      final vm = ref.read(
        ViewModelSpec<_HandledErrorVM>(builder: _HandledErrorVM.new),
      );

      vm.forceSetState(1);

      expect(vm.errors.single.toString(), 'Exception: Config Error');
      // The override does not call super, so nothing else hears of it.
      expect(reported, isEmpty);
    });

    test('previousState getter coverage', () {
      final vm = CoverageStateVM();
      // initial previousState is null (or whatever store says, usually null)
      // We need to verify the getter is called.
      expect(vm.previousState, isNull);
      vm.increment();
      expect(vm.previousState, 0);
    });

    test('ViewModelLifecycle default methods coverage', () {
      final errors = _captureErrors();
      addTearDown(ViewModel.addLifecycle(EmptyLifecycle()));
      final ref = _CoreRef();
      addTearDown(ref.dispose);

      // Trigger onCreate and onBind
      final vm = ref.watch(ViewModelSpec<TestModel>(builder: TestModel.new));
      // Trigger onUnbind and onDispose
      ref.recycle(vm);

      expect(vm.isDisposed, isTrue);
      // The library reports what a hook throws.
      expect(errors, isEmpty);
    });

    test('setState catches error from config.equals', () {
      final errors = _captureErrors(
        equals: (a, b) => throw Exception("Config Error"),
      );
      final ref = _CoreRef();
      addTearDown(ref.dispose);
      final vm = ref.read(
        ViewModelSpec<CoverageStateVM>(builder: CoverageStateVM.new),
      );

      // Trigger setState -> calls _store.setState -> calls isSameState ->
      // calls config.equals -> throws.
      vm.forceSetState(999);

      expect(errors, [('Exception: Config Error', ErrorType.listener)]);
      expect(vm.state, 0);
    });
  });
}

class EmptyLifecycle extends ViewModelLifecycle {}

class CoverageStateVM extends StateViewModel<int> {
  CoverageStateVM() : super(state: 0);

  void increment() => setState(state + 1);

  void forceSetState(int s) => setState(s);
}

/// Handles its own errors.
class _HandledErrorVM extends CoverageStateVM {
  final errors = <Object>[];

  @override
  void onError(Object error, [StackTrace? stack]) => errors.add(error);
}

class DefaultSingletonFactory with ViewModelFactory<TestModel> {
  @override
  TestModel build() => TestModel();
}

class TestChangeNotifierViewModel extends ChangeNotifierViewModel {
  void notify() {
    notifyListeners();
  }
}

class TestViewModelLifecycle extends ViewModelLifecycle {
  int onCreateCount = 0;
  int onDisposeCount = 0;
  int onAddWatcherCount = 0;
  int onRemoveWatcherCount = 0;

  @override
  void onCreate(ViewModel viewModel, InstanceArg arg) {
    onCreateCount++;
  }

  @override
  void onDispose(ViewModel viewModel, InstanceArg arg) {
    onDisposeCount++;
  }

  @override
  void onBind(ViewModel viewModel, InstanceArg arg, String? newWatchId) {
    onAddWatcherCount++;
  }

  @override
  void onUnbind(ViewModel viewModel, InstanceArg arg, String? removedWatchId) {
    onRemoveWatcherCount++;
  }
}

class TestModel extends ViewModel {}

class DisposeTestVM extends ViewModel {
  void addDisposeCallback(VoidCallback callback) {
    addDispose(callback);
  }
}

class ChangeNotifierVM extends ChangeNotifierViewModel {}

class ChangeNotifierVMFactory with ViewModelFactory<ChangeNotifierVM> {
  String? name;

  @override
  ChangeNotifierVM build() {
    return ChangeNotifierVM();
  }
}

class _CoreRef with ViewModelBinding {}

class _MyKey {
  final String value;
  const _MyKey(this.value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is _MyKey && other.value == value);
  @override
  int get hashCode => value.hashCode;
}

class _LC implements ViewModelLifecycle {
  int created = 0;
  int addWatcher = 0;
  int removeWatcher = 0;
  int disposed = 0;

  @override
  void onCreate(ViewModel viewModel, InstanceArg arg) {
    created++;
  }

  @override
  void onBind(ViewModel viewModel, InstanceArg arg, String? newWatchId) {
    addWatcher++;
  }

  @override
  void onUnbind(ViewModel viewModel, InstanceArg arg, String? removedWatchId) {
    removeWatcher++;
  }

  @override
  void onDispose(ViewModel viewModel, InstanceArg arg) {
    disposed++;
  }
}
