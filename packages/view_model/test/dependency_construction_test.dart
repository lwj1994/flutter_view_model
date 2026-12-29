import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/src/view_model/binding_zone.dart'
    show ViewModelBindingHandler;
import 'package:view_model/src/view_model/view_model_binding.dart'
    show ViewModelDependencyBinding;
import 'package:view_model/view_model.dart';

class _SelfRecursiveViewModel with ViewModel {
  _SelfRecursiveViewModel() {
    viewModelBinding.read(_selfRecursiveSpec);
  }
}

final _selfRecursiveSpec = ViewModelSpec<_SelfRecursiveViewModel>(
  builder: _SelfRecursiveViewModel.new,
);

class _KeyedSelfRecursiveViewModel with ViewModel {
  _KeyedSelfRecursiveViewModel() {
    viewModelBinding.read(_keyedSelfRecursiveSpec);
  }
}

final _keyedSelfRecursiveSpec = ViewModelSpec<_KeyedSelfRecursiveViewModel>(
  builder: _KeyedSelfRecursiveViewModel.new,
  key: 'keyed-self-recursive',
);

class _OnCreateRecursiveViewModel with ViewModel {
  @override
  void onCreate(InstanceArg arg) {
    super.onCreate(arg);
    viewModelBinding.read(_onCreateRecursiveSpec);
  }
}

final _onCreateRecursiveSpec = ViewModelSpec<_OnCreateRecursiveViewModel>(
  builder: _OnCreateRecursiveViewModel.new,
);

class _IndirectAViewModel with ViewModel {
  _IndirectAViewModel() {
    viewModelBinding.read(_indirectBSpec);
  }
}

class _IndirectBViewModel with ViewModel {
  _IndirectBViewModel() {
    viewModelBinding.read(_indirectASpec);
  }
}

final _indirectASpec = ViewModelSpec<_IndirectAViewModel>(
  builder: _IndirectAViewModel.new,
);

final _indirectBSpec = ViewModelSpec<_IndirectBViewModel>(
  builder: _IndirectBViewModel.new,
);

class _RollbackChildViewModel with ViewModel {
  _RollbackChildViewModel() {
    created++;
  }

  static int created = 0;
  static int disposed = 0;

  @override
  void dispose() {
    disposed++;
    super.dispose();
  }
}

final _rollbackChildSpec = ViewModelSpec<_RollbackChildViewModel>(
  builder: _RollbackChildViewModel.new,
);

class _ThrowingParentViewModel with ViewModel {
  _ThrowingParentViewModel() {
    viewModelBinding.read(_rollbackChildSpec);
    throw StateError('parent construction failed');
  }
}

final _throwingParentSpec = ViewModelSpec<_ThrowingParentViewModel>(
  builder: _ThrowingParentViewModel.new,
  key: 'throwing-parent',
);

/// Resolves [children] in its constructor and records every binding it joins.
class _OwnedViewModel with ViewModel {
  _OwnedViewModel(this.name, List<ViewModelFactory<_OwnedViewModel>> children) {
    children.forEach(viewModelBinding.read);
  }

  static final joined = <(String name, String bindingId)>[];

  final String name;

  @override
  void onBind(InstanceArg arg, String bindingId) {
    super.onBind(arg, bindingId);
    joined.add((name, bindingId));
  }
}

ViewModelFactory<_OwnedViewModel> _ownedSpec(
  String name, [
  List<ViewModelFactory<_OwnedViewModel>> children = const [],
]) =>
    ViewModelSpec(
      builder: () => _OwnedViewModel(name, children),
      key: ('owned', name),
    );

/// Resolves its dependency on the first use.
class _LazyParentViewModel with ViewModel {
  _OwnedViewModel get child => viewModelBinding.read(_ownedSpec('lazy'));
}

class _AtomicParentViewModel with ViewModel {
  _RollbackChildViewModel get child =>
      viewModelBinding.read(_rollbackChildSpec);
}

final _atomicParentSpec = ViewModelSpec<_AtomicParentViewModel>(
  builder: _AtomicParentViewModel.new,
  key: 'atomic-parent',
);

class _SourceViewModel extends StateViewModel<int> {
  _SourceViewModel() : super(state: 0) {
    addDispose(() => cleanups++);
  }

  static int cleanups = 0;

  /// Created on the first use, and not by a spec.
  static final global = _SourceViewModel();

  void set(int value) => setState(value);

  _RollbackChildViewModel get child =>
      viewModelBinding.read(_rollbackChildSpec);
}

final _sourceSpec = ViewModelSpec<_SourceViewModel>(
  builder: _SourceViewModel.new,
  key: 'source',
);

/// Runs [refresh] for every update.
class _RefreshingBinding with ViewModelBinding {
  _RefreshingBinding(this.refresh);

  final void Function() refresh;

  @override
  void onUpdate() {
    super.onUpdate();
    refresh();
  }
}

/// Runs a script inside its constructor.
class _ScriptedViewModel with ViewModel {
  _ScriptedViewModel(void Function(_ScriptedViewModel self) script) {
    script(this);
  }

  _AtomicParentViewModel get service =>
      viewModelBinding.read(_atomicParentSpec);

  _RollbackChildViewModel get child =>
      viewModelBinding.read(_rollbackChildSpec);

  void cleanUpWith(void Function() block) => addDispose(block);
}

/// Changes the source whenever it is built.
class _LoaderViewModel with ViewModel {
  _LoaderViewModel() {
    viewModelBinding.read(_sourceSpec).set(++built);
  }

  static int built = 0;
}

final _loaderSpec = ViewModelSpec<_LoaderViewModel>(
  builder: _LoaderViewModel.new,
  key: 'loader',
  aliveForever: true,
);

class _RuntimeCycleAViewModel with ViewModel {
  _RuntimeCycleBViewModel get dependency =>
      viewModelBinding.read(_runtimeCycleBSpec);
}

class _RuntimeCycleBViewModel with ViewModel {
  _RuntimeCycleAViewModel get dependency =>
      viewModelBinding.read(_runtimeCycleASpec);
}

final _runtimeCycleASpec = ViewModelSpec<_RuntimeCycleAViewModel>(
  builder: _RuntimeCycleAViewModel.new,
  key: 'runtime-cycle-a',
);

final _runtimeCycleBSpec = ViewModelSpec<_RuntimeCycleBViewModel>(
  builder: _RuntimeCycleBViewModel.new,
  key: 'runtime-cycle-b',
);

class _LongCycleAViewModel with ViewModel {
  _LongCycleBViewModel get dependency => viewModelBinding.read(_longCycleBSpec);
}

class _LongCycleBViewModel with ViewModel {
  _LongCycleCViewModel get dependency => viewModelBinding.read(_longCycleCSpec);
}

class _LongCycleCViewModel with ViewModel {
  _LongCycleAViewModel get dependency => viewModelBinding.read(_longCycleASpec);
}

final _longCycleASpec = ViewModelSpec<_LongCycleAViewModel>(
  builder: _LongCycleAViewModel.new,
  key: 'long-runtime-cycle-a',
);

final _longCycleBSpec = ViewModelSpec<_LongCycleBViewModel>(
  builder: _LongCycleBViewModel.new,
  key: 'long-runtime-cycle-b',
);

final _longCycleCSpec = ViewModelSpec<_LongCycleCViewModel>(
  builder: _LongCycleCViewModel.new,
  key: 'long-runtime-cycle-c',
);

class _DependencyUpdateParentViewModel with ViewModel {
  void invokeGenericBindingUpdate() {
    final binding = viewModelBinding as ViewModelDependencyBinding;
    // ignore: invalid_use_of_protected_member
    binding.onUpdate();
  }
}

final _dependencyUpdateParentSpec =
    ViewModelSpec<_DependencyUpdateParentViewModel>(
  builder: _DependencyUpdateParentViewModel.new,
  key: 'dependency-update-parent',
);

class _ThrowingUnbindChildViewModel with ViewModel {
  @override
  void onUnbind(InstanceArg arg, String bindingId) {
    super.onUnbind(arg, bindingId);
    throw StateError('child onUnbind failed');
  }
}

final _throwingUnbindChildSpec = ViewModelSpec<_ThrowingUnbindChildViewModel>(
  builder: _ThrowingUnbindChildViewModel.new,
);

class _ThrowingUnbindParentViewModel with ViewModel {
  _ThrowingUnbindChildViewModel get child =>
      viewModelBinding.read(_throwingUnbindChildSpec);
}

final _throwingUnbindParentSpec = ViewModelSpec<_ThrowingUnbindParentViewModel>(
  builder: _ThrowingUnbindParentViewModel.new,
  key: 'throwing-unbind-parent',
);

void main() {
  setUp(() {
    ViewModel.reset();
    _RollbackChildViewModel.created = 0;
    _RollbackChildViewModel.disposed = 0;
    _OwnedViewModel.joined.clear();
    _LoaderViewModel.built = 0;
    _SourceViewModel.cleanups = 0;
  });
  tearDown(ViewModel.reset);

  test('dependencies of a constructor join the resolving page at once', () {
    final page = ViewModelBinding();
    addTearDown(page.dispose);

    page.read(ViewModelSpec<_OwnedViewModel>(
      builder: () {
        // A complete resolution inside the builder must not end this one.
        page.read(_ownedSpec('argument'));
        return _OwnedViewModel('parent', [
          _ownedSpec('first', [_ownedSpec('nested')]),
          _ownedSpec('second'),
        ]);
      },
    ));

    final joined = _OwnedViewModel.joined;
    expect(
      [
        for (final (name, id) in joined)
          if (id == page.id) name,
      ],
      ['argument', 'first', 'nested', 'second', 'parent'],
    );
    expect(joined.where((it) => it.$1 == 'nested'), hasLength(2),
        reason: 'its parent and the page');
  });

  test('a parent used by another constructor keeps its own owners', () {
    final app = ViewModelBinding();
    addTearDown(app.dispose);
    final page = ViewModelBinding();
    addTearDown(page.dispose);
    final service = app.read(
      ViewModelSpec<_LazyParentViewModel>(builder: _LazyParentViewModel.new),
    );

    page.read(ViewModelSpec<_OwnedViewModel>(
      builder: () {
        service.child;
        return _OwnedViewModel('page', const []);
      },
    ));

    final owners = [
      for (final (name, id) in _OwnedViewModel.joined)
        if (name == 'lazy') id,
    ];
    expect(owners, contains(app.id));
    expect(owners, isNot(contains(page.id)));
  });

  test('a retained parent without owners joins no page that uses it', () {
    final startup = ViewModelBinding();
    final page = ViewModelBinding();
    addTearDown(startup.dispose);
    addTearDown(page.dispose);
    final service = startup.read(ViewModelSpec<_LazyParentViewModel>(
      builder: _LazyParentViewModel.new,
      key: 'service',
      aliveForever: true,
    ));
    startup.dispose();

    page.read(ViewModelSpec<_OwnedViewModel>(
      builder: () {
        // The first use of the service creates its dependency.
        service.child;
        return _OwnedViewModel('page', const []);
      },
    ));

    expect(service.child.refHandler.externalOwners, isEmpty);
  });

  test('a global ViewModel joins no page whose builder creates it', () {
    final page = ViewModelBinding();
    addTearDown(page.dispose);
    _LazyParentViewModel? global;

    page.read(ViewModelSpec<_OwnedViewModel>(
      builder: () {
        (global = _LazyParentViewModel()).child;
        return _OwnedViewModel('page', const []);
      },
    ));

    expect(global!.child.refHandler.externalOwners, isEmpty);
  });

  test('a constructor can change a ViewModel that its resolver watches', () {
    late final _RefreshingBinding host;
    final seen = <int>[];
    host = _RefreshingBinding(() {
      host.read(_loaderSpec);
      seen.add(host.read(_sourceSpec).state);
    });
    addTearDown(host.dispose);
    host.watch(_sourceSpec);

    host.read(_loaderSpec);

    expect(_LoaderViewModel.built, 1);
    expect(seen, [1]);
  });

  group('a refresh that the constructor causes', () {
    test('can close the resolving binding', () {
      late final _RefreshingBinding page;
      page = _RefreshingBinding(() => page.dispose());
      page.watch(_sourceSpec);

      expect(() => page.watch(_loaderSpec), throwsA(isA<ViewModelError>()));

      final loader = ViewModel.readCached<_LoaderViewModel>(key: 'loader');
      expect(loader.hasListeners, isFalse);
      expect(loader.refHandler.owners, isEmpty);
    });

    test('can release the new ViewModel', () {
      late final _RefreshingBinding page;
      page = _RefreshingBinding(() {
        page.unbind(ViewModel.readCached<_LoaderViewModel>(key: 'loader'));
      });
      addTearDown(page.dispose);
      page.watch(_sourceSpec);

      final loader = page.read(_loaderSpec);

      expect(_LoaderViewModel.built, 1);
      expect(loader.refHandler.owners, [same(page)]);
    });

    /// Resolves the loader while another binding recycles it [times] times.
    _LoaderViewModel resolveWhileRecycled({required int times}) {
      final page = ViewModelBinding();
      addTearDown(page.dispose);
      late final _RefreshingBinding other;
      other = _RefreshingBinding(() {
        if (_LoaderViewModel.built > times) return;
        other.recycle(ViewModel.readCached<_LoaderViewModel>(key: 'loader'));
      });
      addTearDown(other.dispose);
      other.watch(_sourceSpec);
      final loader = page.read(_loaderSpec);
      expect(page.read(_loaderSpec), same(loader));
      return loader;
    }

    test('can recycle the new ViewModel', () {
      final loader = resolveWhileRecycled(times: 1);

      expect(_LoaderViewModel.built, 2);
      expect(loader.isDisposed, isFalse);
    });

    test('cannot recycle it forever', () {
      expect(
        () => resolveWhileRecycled(times: 100),
        throwsA(isA<ViewModelError>().having((e) => '$e', 'message',
            contains('_LoaderViewModel was released while'))),
      );
      expect(_LoaderViewModel.built, 2);
    });
  });

  test('a builder runs in the Zone of its caller', () {
    final binding = ViewModelBinding();
    addTearDown(binding.dispose);
    late final Zone builderZone;
    binding.read(ViewModelSpec<_RollbackChildViewModel>(
      builder: () {
        builderZone = Zone.current;
        return _RollbackChildViewModel();
      },
    ));

    // Timers and subscriptions started by a constructor keep their Zone alive.
    // A Zone made for this resolution would retain the binding and its page.
    expect(builderZone, same(Zone.current));
  });

  test('a failed builder restores the previous construction context', () {
    final page = ViewModelBinding();
    addTearDown(page.dispose);

    page.read(ViewModelSpec<_OwnedViewModel>(
      builder: () {
        expect(() => page.read(_throwingParentSpec), throwsStateError);
        return _OwnedViewModel('parent', [_ownedSpec('child')]);
      },
    ));
    expect(
      [
        for (final (name, id) in _OwnedViewModel.joined)
          if (id == page.id) name,
      ],
      ['child', 'parent'],
      reason: 'the child joins the page while its parent is being built',
    );

    expect(() => page.read(_throwingParentSpec), throwsStateError);
    expect(
      () => ViewModelBindingHandler().binding,
      throwsA(isA<ViewModelError>()),
      reason: 'no builder is running any more',
    );
  });

  test('unkeyed self recursion fails with a construction lineage error', () {
    final owner = ViewModelBinding();

    expect(
      () => owner.read(_selfRecursiveSpec),
      throwsA(
        isA<ViewModelError>().having(
          (error) => error.toString(),
          'message',
          contains('Circular ViewModel construction'),
        ),
      ),
    );

    owner.dispose();
  });

  test('unkeyed indirect recursion fails without overflowing the stack', () {
    final owner = ViewModelBinding();

    expect(
      () => owner.read(_indirectASpec),
      throwsA(
        isA<ViewModelError>().having(
          (error) => error.toString(),
          'message',
          allOf(
              contains('_IndirectAViewModel'), contains('_IndirectBViewModel')),
        ),
      ),
    );

    owner.dispose();
  });

  test('keyed self recursion compares the explicit construction key', () {
    final owner = ViewModelBinding();

    expect(
      () => owner.read(_keyedSelfRecursiveSpec),
      throwsA(
        isA<ViewModelError>().having(
          (error) => error.toString(),
          'message',
          allOf(
            contains('Circular ViewModel construction'),
            contains('keyed-self-recursive'),
          ),
        ),
      ),
    );

    owner.dispose();
  });

  test('onCreate cycle follows onError and keeps the existing lifecycle policy',
      () {
    final errors = <(Object, ErrorType)>[];
    ViewModel.initialize(
      config: ViewModelConfig(
        onError: (error, stackTrace, type) => errors.add((error, type)),
      ),
    );
    final owner = ViewModelBinding();

    final viewModel = owner.read(_onCreateRecursiveSpec);

    expect(viewModel.isDisposed, isFalse);
    expect(
      errors.single.$1,
      isA<ViewModelError>().having(
        (error) => error.toString(),
        'message',
        contains('Circular ViewModel construction'),
      ),
    );
    expect(errors.single.$2, ErrorType.lifecycle);

    owner.dispose();
    expect(viewModel.isDisposed, isTrue);
  });

  test('failed builder rolls back children created by its dependency scope',
      () {
    final owner = ViewModelBinding();

    expect(
      () => owner.read(_throwingParentSpec),
      throwsA(isA<StateError>()),
    );
    expect(_RollbackChildViewModel.created, 1);
    expect(_RollbackChildViewModel.disposed, 1);

    owner.dispose();
  });

  // Async work that the constructor had started goes on after the failure.
  test('a ViewModel whose constructor failed counts as disposed', () {
    final owner = ViewModelBinding();
    addTearDown(owner.dispose);
    late final _ScriptedViewModel failed;
    final cleanups = <String>[];
    expect(
      () => owner.read(ViewModelSpec<_ScriptedViewModel>(
        builder: () => _ScriptedViewModel((self) {
          failed = self;
          self.cleanUpWith(() => cleanups.add('early'));
          throw StateError('constructor failed');
        }),
      )),
      throwsStateError,
    );
    expect(cleanups, ['early']);
    expect(failed.isDisposed, isTrue);

    failed.cleanUpWith(() => cleanups.add('late'));
    expect(cleanups, ['early', 'late']);
    // Nothing would release a dependency any more.
    expect(() => failed.child, throwsA(isA<ViewModelError>()));
    expect(_RollbackChildViewModel.created, 0);
  });

  test('a failed constructor keeps the scope of a ViewModel it used', () {
    final app = ViewModelBinding();
    addTearDown(app.dispose);
    final page = ViewModelBinding();
    addTearDown(page.dispose);
    final service = app.read(_atomicParentSpec);

    expect(
      () => page.read(ViewModelSpec<_ScriptedViewModel>(
        builder: () => _ScriptedViewModel((self) {
          // The first use of the scope that belongs to the service.
          self.service.child;
          throw StateError('page failed');
        }),
      )),
      throwsA(isA<StateError>()),
    );

    final child = service.child;
    expect(_RollbackChildViewModel.created, 1);
    expect(child.isDisposed, isFalse);
    expect(child.refHandler.owners, isNot(contains(same(page))));

    app.dispose();
    expect(child.isDisposed, isTrue);
  });

  test('a failed constructor does not end a global ViewModel it created', () {
    final page = ViewModelBinding();
    addTearDown(page.dispose);
    expect(
      () => page.read(ViewModelSpec<_ScriptedViewModel>(
        builder: () => _ScriptedViewModel((_) {
          _SourceViewModel.global.child;
          throw StateError('page failed');
        }),
      )),
      throwsStateError,
    );

    final global = _SourceViewModel.global;
    expect(global.isDisposed, isFalse);
    expect(_SourceViewModel.cleanups, 0);
    global.set(1);
    expect(global.state, 1);
    expect(global.child.isDisposed, isFalse);
    expect(_RollbackChildViewModel.created, 1);
  });

  test('a ViewModel whose constructor failed stays disposed when it is asked',
      () {
    final page = ViewModelBinding();
    addTearDown(page.dispose);
    _ScriptedViewModel? failed;
    bool? wasDisposed;
    final spec = ViewModelSpec<_ScriptedViewModel>(
      builder: () => _ScriptedViewModel((self) {
        wasDisposed = failed?.isDisposed;
        if (failed != null) return;
        failed = self;
        throw StateError('constructor failed');
      }),
    );
    expect(() => page.read(spec), throwsStateError);
    page.read(spec);

    expect(wasDisposed, isTrue);
    expect(failed!.isDisposed, isTrue);
    expect(() => failed!.child, throwsA(isA<ViewModelError>()));
  });

  // A service locator keeps the object that it created for the first builder.
  test('a nested builder can be the first to use what a failed one created',
      () {
    final page = ViewModelBinding();
    addTearDown(page.dispose);
    final cleanups = <String>[];
    _ScriptedViewModel? located;
    final spec = ViewModelSpec<_ScriptedViewModel>(builder: () {
      final viewModel = located;
      if (viewModel == null) {
        located = _ScriptedViewModel((_) {});
        throw StateError('builder failed');
      }
      page.read(ViewModelSpec<_LazyParentViewModel>(builder: () {
        viewModel.child;
        viewModel.cleanUpWith(() => cleanups.add('cleaned up'));
        return _LazyParentViewModel();
      }));
      return viewModel;
    });
    expect(() => page.read(spec), throwsStateError);

    final viewModel = page.read(spec);
    expect(viewModel.isDisposed, isFalse);
    expect(cleanups, isEmpty);

    page.dispose();
    expect(cleanups, ['cleaned up']);
    expect(_RollbackChildViewModel.disposed, _RollbackChildViewModel.created);
  });

  for (final usesItFirst in [true, false]) {
    test(
        'a builder can return what an earlier, failed one created '
        '(uses it first: $usesItFirst)', () {
      final page = ViewModelBinding();
      addTearDown(page.dispose);
      final cleanups = <String>[];
      _ScriptedViewModel? located;
      var fails = true;
      final spec = ViewModelSpec<_ScriptedViewModel>(builder: () {
        final viewModel = located ??= _ScriptedViewModel((_) {});
        if (fails || usesItFirst) {
          viewModel.child;
          viewModel.cleanUpWith(() => cleanups.add('fails: $fails'));
        }
        if (fails) throw StateError('builder failed');
        return viewModel;
      });
      expect(() => page.read(spec), throwsStateError);
      expect(located!.isDisposed, isTrue);
      expect(cleanups, ['fails: true']);
      expect(_RollbackChildViewModel.disposed, 1);

      fails = false;
      final viewModel = page.read(spec);
      expect(viewModel, same(located));
      expect(viewModel.isDisposed, isFalse);
      expect(viewModel.child.refHandler.owners, contains(same(page)));
      expect(cleanups, hasLength(1));

      page.dispose();
      expect(viewModel.isDisposed, isTrue);
      expect(cleanups, hasLength(usesItFirst ? 2 : 1));
      expect(_RollbackChildViewModel.created, 2);
      expect(_RollbackChildViewModel.disposed, 2);
    });
  }

  test('a scope follows its own constructor, not a nested one', () {
    final app = ViewModelBinding();
    addTearDown(app.dispose);
    // [self] is under construction when a nested builder first uses its scope.
    ViewModelSpec<_ScriptedViewModel> spec({required bool nestedFails}) =>
        ViewModelSpec(
          builder: () => _ScriptedViewModel((self) {
            try {
              app.read(ViewModelSpec<_LazyParentViewModel>(builder: () {
                self.child;
                if (nestedFails) throw StateError('nested failed');
                return _LazyParentViewModel();
              }));
            } on StateError {
              return;
            }
            throw StateError('outer failed');
          }),
        );

    final survivor = app.read(spec(nestedFails: true));
    expect(survivor.child.isDisposed, isFalse);
    expect(_RollbackChildViewModel.created, 1);

    final page = ViewModelBinding();
    addTearDown(page.dispose);
    expect(
      () => page.read(spec(nestedFails: false)),
      throwsA(isA<StateError>()),
    );
    expect(_RollbackChildViewModel.created, 2);
    expect(_RollbackChildViewModel.disposed, 1);
  });

  test('runtime indirect ownership cycle is rejected atomically', () {
    final owner = ViewModelBinding();
    final a = owner.read(_runtimeCycleASpec);
    final b = owner.read(_runtimeCycleBSpec);

    expect(a.dependency, same(b));
    expect(
      () => b.dependency,
      throwsA(
        isA<ViewModelError>().having(
          (error) => error.toString(),
          'message',
          contains('Circular ViewModel dependency'),
        ),
      ),
    );

    expect(a.isDisposed, isFalse);
    expect(b.isDisposed, isFalse);
    owner.dispose();
    expect(a.isDisposed, isTrue);
    expect(b.isDisposed, isTrue);
  });

  test('runtime cycle detection traverses multiple dependency bindings', () {
    final owner = ViewModelBinding();
    final a = owner.read(_longCycleASpec);
    final b = owner.read(_longCycleBSpec);
    final c = owner.read(_longCycleCSpec);

    expect(a.dependency, same(b));
    expect(b.dependency, same(c));
    expect(
      () => c.dependency,
      throwsA(
        isA<ViewModelError>().having(
          (error) => error.toString(),
          'message',
          contains('Circular ViewModel dependency'),
        ),
      ),
    );

    owner.dispose();
    expect(a.isDisposed, isTrue);
    expect(b.isDisposed, isTrue);
    expect(c.isDisposed, isTrue);
  });

  test('generic dependency binding updates remain a no-op', () {
    final owner = ViewModelBinding();
    final parent = owner.read(_dependencyUpdateParentSpec);

    expect(parent.invokeGenericBindingUpdate, returnsNormally);
    expect(parent.isDisposed, isFalse);

    owner.dispose();
    expect(parent.isDisposed, isTrue);
  });

  test('recycle prevents the disposed parent from resolving dependencies', () {
    final owner = ViewModelBinding();
    final parent = owner.read(_atomicParentSpec);
    parent.child;

    owner.recycle(parent);

    expect(parent.isDisposed, isTrue);
    expect(
      () => parent.child,
      throwsA(
        isA<ViewModelError>().having(
          (error) => error.toString(),
          'message',
          contains('Cannot resolve dependencies from a disposed'),
        ),
      ),
    );

    owner.dispose();
  });

  test('child onUnbind errors do not interrupt dependency disposal', () {
    final reportedErrors = <(Object, ErrorType)>[];
    ViewModel.initialize(
      config: ViewModelConfig(
        onError: (error, stackTrace, type) {
          reportedErrors.add((error, type));
        },
      ),
    );
    final owner = ViewModelBinding();
    addTearDown(owner.dispose);
    final parent = owner.read(_throwingUnbindParentSpec);
    final child = parent.child;

    expect(parent.isDisposed, isFalse);
    expect(child.isDisposed, isFalse);

    expect(() => owner.recycle(parent), returnsNormally);

    expect(parent.isDisposed, isTrue);
    expect(child.isDisposed, isTrue);
    expect(
      reportedErrors.any(
        (entry) =>
            entry.$1 is StateError &&
            entry.$1.toString().contains('child onUnbind failed') &&
            entry.$2 == ErrorType.lifecycle,
      ),
      isTrue,
    );
  });
}
