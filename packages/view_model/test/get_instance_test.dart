import 'dart:core';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/src/get_instance/manager.dart';
import 'package:view_model/src/get_instance/store.dart';
import 'package:view_model/src/view_model/config.dart';
import 'package:view_model/src/view_model/state_store.dart';
import 'package:view_model/src/view_model/view_model.dart';

import 'test_model.dart';

class TestLifeCycleModel implements InstanceLifeCycle {
  int onCreateCount = 0;
  int onDisposeCount = 0;
  int onAddBinderCount = 0;
  int onRemoveBinderCount = 0;
  String? lastViewModelBindingId;

  @override
  void onCreate(InstanceArg arg) {
    onCreateCount++;
  }

  @override
  void onDispose(InstanceArg arg) {
    onDisposeCount++;
  }

  @override
  void onBind(InstanceArg arg, String bindingId) {
    onAddBinderCount++;
    lastViewModelBindingId = bindingId;
  }

  @override
  void onUnbind(InstanceArg arg, String bindingId) {
    onRemoveBinderCount++;
    lastViewModelBindingId = bindingId;
  }
}

class ErrorDisposeModel implements InstanceLifeCycle {
  @override
  void onBind(InstanceArg arg, String bindingId) {}

  @override
  void onCreate(InstanceArg arg) {}

  @override
  void onDispose(InstanceArg arg) {
    throw Exception("Dispose error");
  }

  @override
  void onUnbind(InstanceArg arg, String bindingId) {}
}

class UnusedModel {}

class AutoCleanupModel {}

class AutoCleanupModelB {}

class DirectRecycleModel {}

class ThrowingUnbindModel implements InstanceLifeCycle {
  int disposeCount = 0;

  @override
  void onBind(InstanceArg arg, String bindingId) {}

  @override
  void onCreate(InstanceArg arg) {}

  @override
  void onDispose(InstanceArg arg) {
    disposeCount++;
  }

  @override
  void onUnbind(InstanceArg arg, String bindingId) {
    throw StateError('unbind failure');
  }
}

void main() {
  group('get_instance', () {
    setUp(() {
      ViewModel.initialize(config: ViewModelConfig(isLoggingEnabled: true));
    });
    test('key = null', () {
      final factory = InstanceFactory<TestModel>(
        builder: () => TestModel(),
      );
      final a = instanceManager.get<TestModel>(factory: factory);
      final b = instanceManager.get<TestModel>(factory: factory);
      final c = instanceManager.get<TestModel>(factory: factory);
      assert(a != b);
      assert(b != c);
    });

    test('aliveForever rejects a null key at the store boundary', () {
      var buildCount = 0;

      expect(
        () => instanceManager.get<TestModel>(
          factory: InstanceFactory<TestModel>(
            builder: () {
              buildCount++;
              return TestModel();
            },
            arg: const InstanceArg(aliveForever: true),
          ),
        ),
        throwsA(
          isA<ViewModelError>().having(
            (error) => error.message,
            'message',
            contains('must use an explicit key'),
          ),
        ),
      );
      expect(buildCount, 0);
    });

    test('share key', () {
      final factory = InstanceFactory<TestModel>(
          builder: () => TestModel(), arg: const InstanceArg(key: "share"));
      final a = instanceManager.get<TestModel>(factory: factory);
      final b = instanceManager.get<TestModel>(factory: factory);
      final c = instanceManager.get<TestModel>(factory: factory);
      assert(a == b);
      assert(b == c);
    });

    test('get different type', () {
      final factory = InstanceFactory<TestModel>(
          builder: () => TestModel(), arg: const InstanceArg(key: "share"));
      final factoryB = InstanceFactory<TestModelB>(
          builder: () => TestModelB(), arg: const InstanceArg(key: "share"));
      final a = instanceManager.get<TestModel>(factory: factory);
      final a1 = instanceManager.get<TestModel>(factory: factory);
      final b = instanceManager.get<TestModelB>(factory: factoryB);
      final b1 = instanceManager.get<TestModelB>(factory: factoryB);

      assert(a == a1);
      assert(b == b1);
    });

    test('recycle', () {
      final factory = InstanceFactory<TestModel>(
          builder: () => TestModel(), arg: const InstanceArg(key: "share"));
      final InstanceHandle<TestModel> a =
          instanceManager.getNotifier<TestModel>(factory: factory);

      a.unbindAll();

      final InstanceHandle<TestModel> a1 =
          instanceManager.getNotifier<TestModel>(factory: factory);
      assert(a != a1);
    });

    test('get existing instance', () {
      final factory = InstanceFactory<TestModel>(
        builder: () => TestModel(),
      );
      final b = instanceManager.get<TestModel>(factory: factory);
      final c = instanceManager.get<TestModel>();
      // assert(a != b);
      assert(c == b);
    });

    test('get existing instance by tag', () {
      final factory = InstanceFactory<TestModel>(
          builder: () => TestModel(), arg: const InstanceArg(tag: "tag"));
      final factory2 = InstanceFactory<TestModel>(
        builder: () => TestModel(),
      );
      final factory3 = InstanceFactory<TestModel>(
          builder: () => TestModel(), arg: const InstanceArg(tag: "tag3"));
      final a = instanceManager.get<TestModel>(factory: factory);
      final b = instanceManager.get<TestModel>(factory: factory2);
      final c = instanceManager.get<TestModel>(factory: factory3);
      assert(a != b);
      assert(a != c);

      final find = instanceManager.getNotifier<TestModel>(
        factory: InstanceFactory(
          arg: const InstanceArg(tag: "tag"),
        ),
      );
      assert(find.arg.tag == "tag");

      final find2 = instanceManager.getNotifier<TestModel>(
        factory: InstanceFactory(
          arg: const InstanceArg(tag: "tag3"),
        ),
      );
      assert(find2.arg.tag == "tag3");

      final find3 = instanceManager.getNotifier<TestModel>();
      assert(find3.arg.tag == "tag3");
    });

    test('get existing instance with watchId', () async {
      final factory = InstanceFactory<TestModel>(
        builder: () => TestModel(),
      );
      final a = instanceManager.getNotifier<TestModel>(factory: factory);
      print(a.index);
      final b = instanceManager.getNotifier<TestModel>(factory: factory);
      print(b.index);
      assert(a.index < b.index);
      final c = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory.binding(
        bindingId: "watchId_c",
      ));
      assert(c == b);
      b.unbindAll();
      await Future.delayed(const Duration(seconds: 1));
      assert(c.bindingIds.isEmpty);
    });

    test('find existing', () async {
      final factory = InstanceFactory<TestModel>(
        builder: () => TestModel(),
      );
      final a = instanceManager.getNotifier<TestModel>(factory: factory);
      final b = instanceManager.getNotifier<TestModel>(factory: factory);
      final c = instanceManager.getNotifier<TestModel>(factory: factory);
      final d = instanceManager.getNotifier<TestModel>(factory: factory);

      final findNewlyCreated = instanceManager.getNotifier<TestModel>();

      assert(d == findNewlyCreated);
      assert(a != b);
      assert(a != c);
      assert(a != d);
    });

    test('error handling - dynamic type', () {
      expect(
        () => instanceManager.getNotifier<dynamic>(),
        throwsA(isA<ViewModelError>().having(
          (e) => e.message.toString(),
          'message',
          contains('T is dynamic'),
        )),
      );
    });

    test('error handling - no instance found', () {
      expect(
        () => instanceManager.getNotifier<UnusedModel>(),
        throwsA(isA<ViewModelError>().having(
          (e) => e.message.toString(),
          'message',
          contains('no UnusedModel instance found'),
        )),
      );
    });

    test('error handling - factory null builder and cache null', () {
      expect(
        () => instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(arg: const InstanceArg(key: 'non_existent')),
        ),
        throwsA(isA<ViewModelError>().having(
          (e) => e.message.toString(),
          'message',
          contains('TestModel factory == null and cache is null'),
        )),
      );
    });

    test('maybeGet', () {
      final result = instanceManager.maybeGet<TestModel>(
        factory: InstanceFactory(arg: const InstanceArg(key: 'maybe_missing')),
      );
      expect(result, isNull);

      final factory = InstanceFactory<TestModel>(
        builder: () => TestModel(),
        arg: const InstanceArg(key: 'maybe_exists'),
      );
      final instance = instanceManager.maybeGet<TestModel>(factory: factory);
      expect(instance, isNotNull);
    });

    test('lifecycle callbacks', () {
      final factory = InstanceFactory<TestLifeCycleModel>(
        builder: () => TestLifeCycleModel(),
        arg: const InstanceArg(key: 'lifecycle'),
      );

      final handle =
          instanceManager.getNotifier<TestLifeCycleModel>(factory: factory);
      final model = handle.instance;

      expect(model.onCreateCount, 1);

      handle.bind('binder1');
      expect(model.onAddBinderCount, 1);
      expect(model.lastViewModelBindingId, 'binder1');

      handle.unbind('binder1');
      expect(model.onRemoveBinderCount, 1);
      expect(model.lastViewModelBindingId, 'binder1');

      // removing last binder triggers recycle
      expect(model.onDisposeCount, 1);
    });

    test('lifecycle dispose error', () {
      final factory = InstanceFactory<ErrorDisposeModel>(
        builder: () => ErrorDisposeModel(),
        arg: const InstanceArg(key: 'error_dispose'),
      );

      final handle =
          instanceManager.getNotifier<ErrorDisposeModel>(factory: factory);

      final reported = <Object>[];
      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) => reported.add(details.exception);
      addTearDown(() => FlutterError.onError = originalOnError);

      // Should not throw exception but log error
      handle.unbindAll();
      expect(reported.single.toString(), contains('Dispose error'));
      expect(handle.isDisposed, isTrue);
      expect(() => handle.instance, throwsA(isA<Error>()));
    });

    test('lifecycle unbind error is reported without blocking recycle', () {
      final handle = instanceManager.getNotifier<ThrowingUnbindModel>(
        factory: InstanceFactory<ThrowingUnbindModel>(
          builder: ThrowingUnbindModel.new,
          arg: const InstanceArg(
            key: 'error_unbind',
            bindingId: 'error_unbind_binding',
          ),
        ),
      );
      final model = handle.instance;

      expect(
        () => handle.unbind('error_unbind_binding'),
        returnsNormally,
      );
      expect(model.disposeCount, 1);
      expect(handle.isDisposed, isTrue);
    });

    test('Store.recycle covers found, missing, and disposed states', () {
      final store = Store<DirectRecycleModel>();
      final handle = store.getNotifier(
        factory: InstanceFactory<DirectRecycleModel>(
          builder: DirectRecycleModel.new,
          arg: const InstanceArg(
            key: 'direct_store_recycle',
            bindingId: 'direct_store_binding',
          ),
        ),
      );
      final model = handle.instance;

      expect(handle.containsBinding('direct_store_binding'), isTrue);
      store.recycle(model);
      expect(handle.isDisposed, isTrue);
      expect(store.isEmpty, isTrue);

      expect(
        () => store.recycle(model),
        throwsA(
          isA<ViewModelError>().having(
            (error) => error.message,
            'message',
            contains('Instance not found in store'),
          ),
        ),
      );

      store.dispose();
      expect(
        () => store.recycle(model),
        throwsA(
          isA<ViewModelError>().having(
            (error) => error.message,
            'message',
            contains('has been disposed'),
          ),
        ),
      );
    });

    test('InstanceManager.recycle rejects an unmanaged instance', () {
      expect(
        () => instanceManager.recycle(Object()),
        throwsA(
          isA<ViewModelError>().having(
            (error) => error.message,
            'message',
            contains('Instance not found in store'),
          ),
        ),
      );
    });

    test('InstanceArg equality', () {
      const arg1 = InstanceArg(key: 'k', tag: 't', bindingId: 'b');
      const arg2 = InstanceArg(key: 'k', tag: 't', bindingId: 'b');
      const arg3 = InstanceArg(key: 'k2', tag: 't', bindingId: 'b');

      expect(arg1, equals(arg2));
      expect(arg1.hashCode, equals(arg2.hashCode));
      expect(arg1, isNot(equals(arg3)));
      expect(arg1.toString(), contains('key: k'));

      final argMap = arg1.toMap();
      expect(argMap['key'], 'k');

      final argFromMap = InstanceArg.fromMap(argMap);
      expect(argFromMap, equals(arg1));
    });
  });

  group('InstanceFactory', () {
    test('copyWith works', () {
      final f1 = InstanceFactory<TestModel>(
        builder: () => TestModel(),
        arg: const InstanceArg(key: 'k1'),
      );
      final f2 = f1.copyWith(arg: const InstanceArg(key: 'k2'));
      expect(f2.arg.key, 'k2');
      expect(f2.builder, isNotNull);

      final f3 = f1.copyWith(
          factory: null); // Should keep original builder if null passed
      expect(f3.builder, isNotNull);
    });

    test('toString contains type', () {
      final f = InstanceFactory<TestModel>();
      expect(f.toString(), contains('TestModel'));
      expect(f.toString(), contains('InstanceFactory'));
    });

    test('watch factory creates correct arg', () {
      final f = InstanceFactory.binding(bindingId: 'w1');
      expect(f.arg.bindingId, 'w1');
      expect(f.builder, isNull);
    });
  });

  group('Store', () {
    test('countInstances counts cached handles and excludes recycled instances',
        () {
      final store = Store<Object>();
      addTearDown(store.dispose);

      InstanceHandle<Object> resolve(String key, {Object? tag}) {
        return store.getNotifier(
          factory: InstanceFactory<Object>(
            builder: Object.new,
            arg: InstanceArg(key: key, tag: tag),
          ),
        );
      }

      expect(store.countInstances(), 0);
      expect(store.countInstances(tag: 'shared'), 0);

      final first = resolve('first', tag: 'shared');
      final untagged = resolve('untagged');
      final second = resolve('second', tag: 'shared');

      expect(store.countInstances(), 3);
      expect(store.countInstances(tag: 'shared'), 2);
      expect(store.countInstances(tag: 'missing'), 0);
      expect(resolve('first', tag: 'shared'), same(first));
      expect(store.countInstances(), 3);
      expect(store.countInstances(tag: 'shared'), 2);

      store.recycle(second.instance);
      expect(store.countInstances(), 2);
      expect(store.countInstances(tag: 'shared'), 1);

      store.recycle(untagged.instance);
      expect(store.countInstances(), 1);
      expect(store.countInstances(tag: 'shared'), 1);

      store.recycle(first.instance);
      expect(store.countInstances(), 0);
      expect(store.countInstances(tag: 'shared'), 0);
    });
  });

  group('InstanceManager Extended', () {
    test('findNewlyInstance returns latest', () {
      // Create multiple instances of TestModel
      final factory1 = InstanceFactory<TestModel>(builder: () => TestModel());
      final h1 = instanceManager.getNotifier<TestModel>(factory: factory1);

      final factory2 = InstanceFactory<TestModel>(builder: () => TestModel());
      final h2 = instanceManager.getNotifier<TestModel>(factory: factory2);

      // Now getNotifier without factory should return h2 (latest)
      final hLatest = instanceManager.getNotifier<TestModel>();
      expect(hLatest, h2);
      expect(hLatest, isNot(h1));
    });

    test('findNewlyInstance filters by tag', () {
      final t1 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(
              builder: () => TestModel(), arg: const InstanceArg(tag: 'tagA')));
      final t2 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(
              builder: () => TestModel(), arg: const InstanceArg(tag: 'tagB')));
      final t3 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(
              builder: () => TestModel(),
              arg: const InstanceArg(tag: 'tagA')) // Newer tagA
          );

      // Find latest tagA
      final foundA = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(
              arg: const InstanceArg(tag: 'tagA')) // empty builder implies find
          );
      expect(foundA, t3);

      // Find latest tagB
      final foundB = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(arg: const InstanceArg(tag: 'tagB')));
      expect(foundB, t2);
    });

    test('index increment logic', () {
      final h1 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(builder: () => TestModel()));
      final h2 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(builder: () => TestModel()));
      final h3 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(builder: () => TestModel()));

      expect(h1.index, lessThan(h2.index));
      expect(h2.index, lessThan(h3.index));
      expect(h2.index, h1.index + 1);
      expect(h3.index, h2.index + 1);
    });

    test('getInstancesByTag returns sorted by index desc', () {
      const tag = 'sorted_tag';
      final h1 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(
              builder: () => TestModel(), arg: const InstanceArg(tag: tag)));
      final h2 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(
              builder: () => TestModel(), arg: const InstanceArg(tag: tag)));
      final h3 = instanceManager.getNotifier<TestModel>(
          factory: InstanceFactory(
              builder: () => TestModel(), arg: const InstanceArg(tag: tag)));

      final list = instanceManager.getNotifiersByTag<TestModel>(tag);
      expect(list.length, 3);
      expect(list[0], h3);
      expect(list[1], h2);
      expect(list[2], h1);
      expect(list[0].index > list[1].index, isTrue);
      expect(list[1].index > list[2].index, isTrue);
    });

    test('removes store when last instance is disposed', () async {
      final baseline = instanceManager.debugStoreCount;
      final handle = instanceManager.getNotifier<AutoCleanupModel>(
        factory: InstanceFactory<AutoCleanupModel>(
          builder: () => AutoCleanupModel(),
          arg: const InstanceArg(key: 'auto_cleanup_store_remove'),
        ),
      );

      expect(instanceManager.debugHasStoreFor<AutoCleanupModel>(), isTrue);

      handle.unbindAll();
      await Future<void>.delayed(Duration.zero);

      expect(instanceManager.debugHasStoreFor<AutoCleanupModel>(), isFalse);
      expect(instanceManager.debugStoreCount, baseline);
    });

    test('keeps store while there are still alive instances', () async {
      final handle1 = instanceManager.getNotifier<AutoCleanupModelB>(
        factory: InstanceFactory<AutoCleanupModelB>(
          builder: () => AutoCleanupModelB(),
          arg: const InstanceArg(key: 'auto_cleanup_store_keep_1'),
        ),
      );
      final handle2 = instanceManager.getNotifier<AutoCleanupModelB>(
        factory: InstanceFactory<AutoCleanupModelB>(
          builder: () => AutoCleanupModelB(),
          arg: const InstanceArg(key: 'auto_cleanup_store_keep_2'),
        ),
      );

      expect(instanceManager.debugHasStoreFor<AutoCleanupModelB>(), isTrue);

      handle1.unbindAll();
      await Future<void>.delayed(Duration.zero);
      expect(instanceManager.debugHasStoreFor<AutoCleanupModelB>(), isTrue);

      handle2.unbindAll();
      await Future<void>.delayed(Duration.zero);
      expect(instanceManager.debugHasStoreFor<AutoCleanupModelB>(), isFalse);
    });
  });
}
