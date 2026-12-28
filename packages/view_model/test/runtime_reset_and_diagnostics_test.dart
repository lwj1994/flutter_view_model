import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/src/devtool/tracker.dart';
import 'package:view_model/src/get_instance/manager.dart';
import 'package:view_model/view_model.dart';

class DiagnosticViewModel with ViewModel {
  DiagnosticViewModel(this.value);

  final int value;
}

class DiagnosticFactory with ViewModelFactory<DiagnosticViewModel> {
  const DiagnosticFactory();

  @override
  DiagnosticViewModel build() => DiagnosticViewModel(1);
}

/// An argument whose equality is business code that must not run here.
class _NeverComparedArgument {
  @override
  // ignore: hash_and_equals
  bool operator ==(Object other) => throw StateError('compared');
}

/// Its text comes from application code that is not ready, such as an unloaded
/// translation.
enum _UnprintableArgument {
  a,
  b;

  @override
  String toString() => throw StateError('printed');
}

class AlwaysEqualViewModel with ViewModel {
  @override
  bool operator ==(Object other) => other is AlwaysEqualViewModel;

  @override
  int get hashCode => 0;
}

final _ownerDependencySpec = ViewModelSpec<DiagnosticViewModel>(
  builder: () => DiagnosticViewModel(42),
  key: 'owner-dependency',
);

final _sharedOwnerSpec = ViewModelSpec<_OwnerViewModel>(
  builder: _OwnerViewModel.new,
  key: 'equal-binding-shared-owner',
);

class _OwnerViewModel with ViewModel {
  DiagnosticViewModel get dependency =>
      viewModelBinding.read(_ownerDependencySpec);

  ViewModelBindingInterface get owner => viewModelBinding;
}

class _AlwaysEqualBinding with ViewModelBinding {
  _OwnerViewModel get viewModel => read(_sharedOwnerSpec);

  @override
  bool operator ==(Object other) => other is _AlwaysEqualBinding;

  @override
  int get hashCode => 0;
}

class ReentrantDisposeViewModel with ViewModel {
  ReentrantDisposeViewModel(this.binding);

  final ViewModelBinding binding;
  Object? resolutionError;

  @override
  void dispose() {
    try {
      binding.read(
        ViewModelSpec<DiagnosticViewModel>(
          builder: () => DiagnosticViewModel(99),
          key: 'created-during-reset',
        ),
      );
    } catch (error) {
      resolutionError = error;
    }
    super.dispose();
  }
}

void main() {
  late DebugPrintCallback originalDebugPrint;

  setUp(() {
    originalDebugPrint = debugPrint;
    ViewModel.reset();
  });

  tearDown(() {
    debugPrint = originalDebugPrint;
    ViewModel.reset();
  });

  test('ambiguous cached lookup silently keeps latest-instance behavior', () {
    final binding = ViewModelBinding();
    final first = binding.read(
      ViewModelSpec(
        builder: () => DiagnosticViewModel(1),
        key: 'diagnostic-1',
      ),
    );
    final second = binding.read(
      ViewModelSpec(
        builder: () => DiagnosticViewModel(2),
        key: 'diagnostic-2',
      ),
    );
    final cached = ViewModel.readCached<DiagnosticViewModel>();

    expect(cached, same(second));
    expect(cached, isNot(same(first)));
    binding.dispose();
  });

  test('different specs with the same implicit identity emit a warning', () {
    final binding = ViewModelBinding();
    var secondBuilderCalls = 0;
    final firstSpec = ViewModelSpec<DiagnosticViewModel>(
      builder: () => DiagnosticViewModel(1),
    );
    final secondSpec = ViewModelSpec<DiagnosticViewModel>(
      builder: () {
        secondBuilderCalls++;
        return DiagnosticViewModel(2);
      },
    );
    final first = binding.read(firstSpec);
    final messages = <String>[];
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };

    final collided = binding.read(secondSpec);

    expect(collided, same(first));
    expect(secondBuilderCalls, 0);
    expect(messages, contains(contains('Different factory sources')));
    expect(messages, contains(contains('explicit, distinct key')));
    binding.dispose();
  });

  test('repeated reads of one factory class do not emit false warnings', () {
    final binding = ViewModelBinding();
    final messages = <String>[];
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };

    final first = binding.read(const DiagnosticFactory());
    final second = binding.read(const DiagnosticFactory());

    expect(second, same(first));
    expect(messages, isNot(contains(contains('Different factory sources'))));
    binding.dispose();
  });

  group('unkeyed argument specs', () {
    late ViewModelBinding binding;
    late List<String> messages;

    setUp(() {
      binding = ViewModelBinding();
      messages = [];
      debugPrint = (message, {wrapWidth}) {
        if (message != null) messages.add(message);
      };
    });
    tearDown(() => binding.dispose());

    test('warn once per instance when a plain argument changes', () {
      final spec = ViewModelSpec.arg<DiagnosticViewModel, int>(
        builder: DiagnosticViewModel.new,
      );
      expect(binding.read(spec(1)).value, 1);
      expect(binding.read(spec(1)).value, 1);
      expect(messages, isEmpty);

      // The stale instance is what makes the silent case hard to notice.
      expect(binding.read(spec(2)).value, 1);
      expect(binding.read(spec(3)).value, 1);
      expect(
        messages,
        [contains('was built with 1 but is now requested with 2 in')],
      );

      binding.recycle(binding.read(spec(3)));
      expect(binding.read(spec(4)).value, 4);
      expect(messages, hasLength(1));
      binding.watch(spec(5));
      expect(messages, hasLength(2));
    });

    test('warn in the scope of a parent ViewModel as well', () {
      final spec = ViewModelSpec.arg<DiagnosticViewModel, int>(
        builder: DiagnosticViewModel.new,
      );
      final scope = binding.read(_sharedOwnerSpec).owner;
      expect(scope.read(spec(1)).value, 1);
      expect(scope.read(spec(2)).value, 1);
      expect(
        messages,
        [contains('was built with 1 but is now requested with 2 in')],
      );
    });

    test('name the value of the instance after this binding released it', () {
      final spec = ViewModelSpec.arg<DiagnosticViewModel, int>(
        builder: DiagnosticViewModel.new,
      );
      final other = ViewModelBinding();
      addTearDown(other.dispose);
      final viewModel = binding.read(spec(1));
      other.readCached<DiagnosticViewModel>();
      binding.unbind(viewModel);

      // The other binding kept the instance, so it is resolved again.
      expect(binding.read(spec(1)), same(viewModel));
      expect(messages, isEmpty);
      binding.unbind(viewModel);
      expect(binding.read(spec(2)), same(viewModel));
      expect(messages, [contains('was built with 1 but is now requested')]);
    });

    test('compare every argument but ignore rebuilt objects', () {
      final spec = ViewModelSpec.arg4<DiagnosticViewModel, int, String?,
          void Function(), List<int>>(
        builder: (value, _, __, ___) => DiagnosticViewModel(value),
      );
      binding.read(spec(1, null, () {}, [1]));
      binding.read(spec(1, null, () {}, [1]));
      expect(messages, isEmpty);

      binding.read(spec(1, 'name', () {}, [1]));
      expect(messages, [contains('was built with null')]);
    });

    test('ignore NaN and never run a custom equality', () {
      final spec = ViewModelSpec.arg2<DiagnosticViewModel, double,
          _NeverComparedArgument>(
        builder: (_, __) => DiagnosticViewModel(1),
      );
      binding.read(spec(double.nan, _NeverComparedArgument()));
      binding.read(spec(double.nan, _NeverComparedArgument()));
      expect(messages, isEmpty);
    });

    test('warn about an argument that cannot be printed', () {
      final spec = ViewModelSpec.arg<DiagnosticViewModel, _UnprintableArgument>(
        builder: (_) => DiagnosticViewModel(1),
      );
      final viewModel = binding.read(spec(_UnprintableArgument.a));
      expect(binding.read(spec(_UnprintableArgument.b)), same(viewModel));
      expect(
        messages,
        [contains("was built with Instance of '_UnprintableArgument'")],
      );
    });

    test('do not name an argument the instance was not built from', () {
      final plain = ViewModelSpec<DiagnosticViewModel>(
        builder: () => DiagnosticViewModel(0),
      );
      final spec = ViewModelSpec.arg<DiagnosticViewModel, int>(
        builder: DiagnosticViewModel.new,
      );
      binding.read(plain);
      expect(binding.read(spec(1)).value, 0);
      expect(binding.read(spec(2)).value, 0);

      binding.recycle(binding.read(plain));
      expect(binding.read(spec(3)).value, 3);
      expect(binding.read(plain).value, 3);
      expect(messages, everyElement(contains('Different factory sources')));
    });

    test('compare every argument position and every plain type', () {
      const changes = <(Object, Object)>[
        (1, 2),
        (1.5, 2.5),
        ('a', 'b'),
        (true, false),
        (TargetPlatform.iOS, TargetPlatform.android),
        (Duration.zero, Duration(seconds: 1)),
        (#a, #b),
      ];
      final arg2 = ViewModelSpec.arg2<DiagnosticViewModel, Object, Object>(
        builder: (_, __) => DiagnosticViewModel(0),
      );
      final arg3 =
          ViewModelSpec.arg3<DiagnosticViewModel, Object, Object, Object>(
        builder: (_, __, ___) => DiagnosticViewModel(0),
      );
      final arg4 = ViewModelSpec.arg4<DiagnosticViewModel, Object, Object,
          Object, Object>(
        builder: (_, __, ___, ____) => DiagnosticViewModel(0),
      );
      for (final (before, after) in [
        ...changes,
        (DateTime(2025), DateTime(2026)),
        (Uri.parse('a'), Uri.parse('b')),
        (BigInt.one, BigInt.two),
      ]) {
        String text(Object value) => value is String ? '"$value"' : '$value';
        final warning = 'was built with ${text(before)} but is now requested '
            'with ${text(after)} in';
        for (final build in [
          (Object value) => arg2(value, 0),
          (Object value) => arg2(0, value),
          (Object value) => arg3(value, 0, 0),
          (Object value) => arg3(0, value, 0),
          (Object value) => arg3(0, 0, value),
          (Object value) => arg4(value, 0, 0, 0),
          (Object value) => arg4(0, value, 0, 0),
          (Object value) => arg4(0, 0, value, 0),
          (Object value) => arg4(0, 0, 0, value),
        ]) {
          messages.clear();
          binding.read(build(before));
          binding.recycle(binding.read(build(after)));
          expect(messages, [contains(warning)]);
        }
      }
    });

    test('stay silent when a key separates or shares the instances', () {
      final perValue = ViewModelSpec.arg<DiagnosticViewModel, int>(
        builder: DiagnosticViewModel.new,
        key: (value) => ('argument-value', value),
      );
      final shared = ViewModelSpec.arg2<DiagnosticViewModel, int, int>(
        builder: (value, _) => DiagnosticViewModel(value),
        key: (_, __) => 'argument-shared',
      );
      expect(binding.read(perValue(1)).value, 1);
      expect(binding.read(perValue(2)).value, 2);
      expect(binding.read(shared(3, 0)).value, 3);
      expect(binding.read(shared(4, 0)).value, 3);
      expect(messages, isEmpty);
    });
  });

  test('a failed builder does not pollute factory collision diagnostics', () {
    final binding = ViewModelBinding();
    expect(
      () => binding.read(
        ViewModelSpec<DiagnosticViewModel>(
          builder: () => throw StateError('expected builder failure'),
        ),
      ),
      throwsStateError,
    );
    final messages = <String>[];
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };

    binding.read(
      ViewModelSpec<DiagnosticViewModel>(
        builder: () => DiagnosticViewModel(2),
      ),
    );

    expect(messages, isNot(contains(contains('Different factory sources'))));
    binding.dispose();
  });

  test('watch bookkeeping uses ViewModel identity rather than equality', () {
    final binding = _CountingBinding();
    final first = binding.watch(
      ViewModelSpec<AlwaysEqualViewModel>(
        builder: AlwaysEqualViewModel.new,
        key: 'equal-vm-1',
      ),
    );
    final second = binding.watch(
      ViewModelSpec<AlwaysEqualViewModel>(
        builder: AlwaysEqualViewModel.new,
        key: 'equal-vm-2',
      ),
    );

    first.notifyListeners();
    second.notifyListeners();

    expect(binding.updates, 2);
    binding.dispose();
  });

  test('binding IDs are unique and independent of identity hashes', () {
    final bindings = List.generate(100, (_) => ViewModelBinding());
    for (final binding in bindings) {
      addTearDown(binding.dispose);
    }
    expect({for (final binding in bindings) binding.id}, hasLength(100));
    // Identity hashes can collide, which made two owners count as one.
    for (final binding in bindings) {
      expect(binding.id, isNot(endsWith('#${identityHashCode(binding)}')));
    }
  });

  test('owners use binding identity and preserve the living primary owner', () {
    final first = _AlwaysEqualBinding();
    final second = _AlwaysEqualBinding();
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    expect(first.viewModel.refHandler.primaryOwner, same(first));
    expect(second.viewModel, same(first.viewModel));
    final owners = first.viewModel.refHandler.owners;
    expect(owners, hasLength(2));
    expect(owners[0], same(first));
    expect(owners[1], same(second));
    final dependencyBinding = first.viewModel.owner;
    expect(dependencyBinding, isNot(same(first)));
    expect(first.viewModel.owner, same(dependencyBinding));

    second.dispose();

    expect(first.viewModel.refHandler.owners, hasLength(1));
    expect(first.viewModel.refHandler.primaryOwner, same(first));
    expect(first.viewModel.owner, same(dependencyBinding));
    expect(first.viewModel.dependency.value, 42);
  });

  test('DevTools lists a dependency scope before its first dependency', () {
    final binding = _AlwaysEqualBinding();
    addTearDown(binding.dispose);
    final viewModel = binding.viewModel;
    expect(viewModel.dependencyBindingIfCreated, isNull);

    viewModel.owner;

    final scope = viewModel.dependencyBindingIfCreated!;
    final graph = DevToolTracker.instance.dependencyGraph;
    expect(graph.bindingInfos.keys, contains(scope.id));
  });

  test('diagnostic listeners cannot interrupt owner attach or detach', () {
    final reportedErrors = <(String, ErrorType)>{};
    ViewModel.initialize(
      config: ViewModelConfig(
        onError: (error, stack, type) => reportedErrors.add(('$error', type)),
      ),
    );
    final first = _AlwaysEqualBinding();
    final second = _AlwaysEqualBinding();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    final viewModel = first.viewModel;

    late VoidCallback removeSelfRemovingTrackerListener;
    removeSelfRemovingTrackerListener = DevToolTracker.instance.addListener(() {
      final hasTwoOwners = DevToolTracker
          .instance.dependencyGraph.viewModelInfos.values
          .any((info) => info.owners.length == 2);
      if (hasTwoOwners) {
        removeSelfRemovingTrackerListener();
      }
    });
    final removeThrowingTrackerListener =
        DevToolTracker.instance.addListener(() {
      throw StateError('tracker diagnostic failure');
    });
    final removeThrowingOwnerListener =
        viewModel.refHandler.addOwnerChangeListener((_, __, ___) {
      throw StateError('owner diagnostic failure');
    });

    expect(() => second.viewModel, returnsNormally);
    expect(viewModel.refHandler.owners, hasLength(2));

    expect(second.dispose, returnsNormally);

    expect(viewModel.refHandler.owners, hasLength(1));
    expect(viewModel.refHandler.primaryOwner, same(first));
    final handle = instanceManager.getNotifier<_OwnerViewModel>(
      factory: InstanceFactory(
        arg: const InstanceArg(key: 'equal-binding-shared-owner'),
      ),
    );
    expect(handle.bindingIds, [first.id]);
    expect(reportedErrors, {
      ('Bad state: tracker diagnostic failure', ErrorType.listener),
      ('Bad state: owner diagnostic failure', ErrorType.listener),
    });

    removeSelfRemovingTrackerListener();
    removeThrowingTrackerListener();
    removeThrowingOwnerListener();
  });

  test('reset disposes retained instances and restores tracking', () {
    final binding = ViewModelBinding();
    final retained = binding.read(
      ViewModelSpec(
        builder: () => DiagnosticViewModel(1),
        key: 'retained',
        aliveForever: true,
      ),
    );
    binding.dispose();
    expect(retained.isDisposed, isFalse);
    expect(instanceManager.debugStoreCount, greaterThan(0));

    ViewModel.reset();

    expect(retained.isDisposed, isTrue);
    expect(instanceManager.debugStoreCount, 0);
    expect(DevToolTracker.instance.dependencyGraph.viewModelInfos, isEmpty);

    final nextBinding = ViewModelBinding();
    nextBinding.read(
      ViewModelSpec(
        builder: () => DiagnosticViewModel(2),
        key: 'tracked-after-reset',
      ),
    );
    expect(
      DevToolTracker.instance.dependencyGraph.viewModelInfos,
      isNotEmpty,
    );
    nextBinding.dispose();
  });

  test('reset blocks reentrant instance creation', () {
    final binding = ViewModelBinding();
    final retained = binding.read(
      ViewModelSpec<ReentrantDisposeViewModel>(
        builder: () => ReentrantDisposeViewModel(binding),
        key: 'reset-reentrant',
        aliveForever: true,
      ),
    );

    ViewModel.reset();

    expect(retained.resolutionError, isA<ViewModelError>());
    expect(instanceManager.debugStoreCount, 0);
    binding.dispose();
  });

  test('reset inside a create builder disposes the detached instance', () {
    final binding = ViewModelBinding();
    addTearDown(binding.dispose);
    DiagnosticViewModel? created;

    expect(
      () => binding.read(
        ViewModelSpec<DiagnosticViewModel>(
          builder: () {
            ViewModel.reset();
            return created = DiagnosticViewModel(7);
          },
          key: 'reset-inside-create-builder',
        ),
      ),
      throwsA(
        isA<ViewModelError>()
            .having(
              (error) => error.toString(),
              'message',
              contains('Store was disposed while the factory builder'),
            )
            .having(
              (error) => error.toString(),
              'cleanup',
              contains('disposed and was not cached'),
            ),
      ),
    );

    expect(created, isNotNull);
    expect(created!.isDisposed, isTrue);
    expect(instanceManager.debugStoreCount, 0);
  });

  test('a builder can release the last instance of its type', () {
    ViewModelBinding holder(int value) => ViewModelBinding()
      ..read(ViewModelSpec<DiagnosticViewModel>(
        builder: () => DiagnosticViewModel(value),
        key: value,
      ));
    final previous = holder(1)
      ..read(ViewModelSpec<AlwaysEqualViewModel>(
        builder: AlwaysEqualViewModel.new,
      ));
    addTearDown(previous.dispose);
    final page = ViewModelBinding();
    addTearDown(page.dispose);
    final spec = ViewModelSpec<DiagnosticViewModel>(
      builder: () {
        previous.dispose();
        // Another builder of the type ends while this one still runs.
        holder(2).dispose();
        return DiagnosticViewModel(3);
      },
      key: 3,
    );

    final created = page.read(spec);

    expect(created.isDisposed, isFalse);
    expect(page.read(spec), same(created));
    // The store of the other type is gone, although a builder was running.
    expect(instanceManager.debugStoreCount, 1);
    page.dispose();
    expect(created.isDisposed, isTrue);
    expect(instanceManager.debugStoreCount, 0);
  });
}

class _CountingBinding with ViewModelBinding {
  int updates = 0;

  @override
  void onUpdate() {
    super.onUpdate();
    updates++;
  }
}
