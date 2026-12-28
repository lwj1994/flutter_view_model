import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/src/get_instance/manager.dart';
import 'package:view_model/view_model.dart';

class ErrorThrowingViewModel extends ViewModel {
  void trigger() => notifyListeners();

  void simulateDispose() {
    // ignore: invalid_use_of_protected_member
    onDispose(const InstanceArg(key: 'simulated'));
  }
}

final _errorThrowingSpec = ViewModelSpec<ErrorThrowingViewModel>(
  builder: ErrorThrowingViewModel.new,
);

class ErrorThrowingStateViewModel extends StateViewModel<int> {
  ErrorThrowingStateViewModel() : super(state: 0);
  void trigger() => setState(state + 1);
}

class TestNotifyVM extends ViewModel {
  void addThrowingDispose() {
    // ignore: invalid_use_of_protected_member
    addDispose(() {
      throw 'Dispose Error';
    });
  }
}

class _ThrowingLifecycle extends ViewModelLifecycle {
  @override
  void onCreate(ViewModel viewModel, InstanceArg arg) {
    throw 'Lifecycle onCreate Error';
  }
}

void main() {
  setUp(() {
    ViewModel.reset();
  });

  group('Coverage Edge Cases', () {
    test('readCached throws if disposed', () {
      final vm = ErrorThrowingViewModel();
      const key = 'disposed_check_key';

      // Register with key manually to simulate cached instance
      instanceManager.getNotifier(
        factory: InstanceFactory(
          builder: () => vm,
          arg: const InstanceArg(key: key),
        ),
      );

      // Verify accessible
      expect(
          ViewModel.readCached<ErrorThrowingViewModel>(key: key), equals(vm));

      // Dispose manually (simulating a state where it is disposed but still
      // cached).
      vm.simulateDispose();

      // Should verify vm.isDisposed is true
      expect(vm.isDisposed, isTrue);

      // Now readCached should throw
      expect(
        () => ViewModel.readCached<ErrorThrowingViewModel>(key: key),
        throwsA(isA<Error>()
            .having((e) => e.toString(), 'toString', contains('is disposed'))),
      );
    });

    /// Collects what reaches [FlutterError.onError] until the test ends.
    List<FlutterErrorDetails> captureFlutterErrors() {
      final reported = <FlutterErrorDetails>[];
      final original = FlutterError.onError;
      FlutterError.onError = reported.add;
      addTearDown(() => FlutterError.onError = original);
      return reported;
    }

    /// Installs an `onError` handler and collects what it receives.
    ///
    /// The library catches what the handler throws, so an expect inside it
    /// would not fail the test.
    List<(Object, ErrorType)> captureHandledErrors([
      Iterable<ViewModelLifecycle> lifecycles = const [],
    ]) {
      final handled = <(Object, ErrorType)>[];
      ViewModel.initialize(
        config: ViewModelConfig(
          onError: (error, _, type) => handled.add((error, type)),
        ),
        lifecycles: lifecycles,
      );
      return handled;
    }

    test('onError config works for regular ViewModel listener', () {
      final reported = captureFlutterErrors();
      final handled = captureHandledErrors();
      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      final vm = binding.read(_errorThrowingSpec);
      vm.listen(onChanged: () {
        throw 'Listener Error';
      });

      vm.trigger();

      expect(handled, [('Listener Error', ErrorType.listener)]);
      // The handler replaces the default.
      expect(reported, isEmpty);
    });

    test('onError config works for StateViewModel listener', () {
      final handled = captureHandledErrors();
      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      final vm = binding.read(ViewModelSpec<ErrorThrowingStateViewModel>(
        builder: ErrorThrowingStateViewModel.new,
      ));

      // 1. Test state listener error
      vm.listenState(onChanged: (prev, curr) {
        throw 'State Listener Error';
      });

      vm.trigger();

      expect(handled, [('State Listener Error', ErrorType.listener)]);

      // Reset
      handled.clear();

      // 2. Test general listener error on StateViewModel
      vm.listen(onChanged: () {
        throw 'General Listener Error';
      });

      vm.trigger();

      expect(handled, [
        ('State Listener Error', ErrorType.listener),
        ('General Listener Error', ErrorType.listener),
      ]);
    });

    test('onError config works for dispose', () {
      final handled = captureHandledErrors();
      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      binding
          .read(ViewModelSpec<TestNotifyVM>(builder: TestNotifyVM.new))
          .addThrowingDispose();

      binding.dispose();

      expect(handled, [('Dispose Error', ErrorType.dispose)]);
    });

    test('onError config works for ErrorType.lifecycle', () {
      final handled = captureHandledErrors([_ThrowingLifecycle()]);
      final binding = ViewModelBinding();
      addTearDown(binding.dispose);

      binding.read(_errorThrowingSpec);

      expect(handled, [('Lifecycle onCreate Error', ErrorType.lifecycle)]);
    });

    test('onError config works for ErrorType.pauseResume', () async {
      final handled = captureHandledErrors();
      final provider = ViewModelBindingPauseProvider();
      addTearDown(provider.dispose);
      final controller = PauseAwareController(
        onWidgetPause: () {
          throw 'Pause Error';
        },
        onWidgetResume: () {},
        providers: [provider],
      );
      addTearDown(controller.dispose);

      provider.pause();
      await Future.delayed(Duration.zero);

      expect(handled, [('Pause Error', ErrorType.pauseResume)]);
    });

    test('a throwing onError reports both errors through FlutterError', () {
      final reported = captureFlutterErrors();

      ViewModel.initialize(
        config: ViewModelConfig(
          onError: (e, stack, type) {
            throw 'Handler Error';
          },
        ),
      );

      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      final vm = binding.read(_errorThrowingSpec);
      vm.listen(onChanged: () {
        throw 'Original Error';
      });

      // Should NOT throw — secondary catch handles it
      vm.trigger();

      expect(
        reported.map((details) => details.exception),
        ['Handler Error', 'Original Error'],
      );
      expect(
        reported.first.context.toString(),
        contains('onError callback threw'),
      );
      expect(reported.map((details) => details.stack), everyElement(isNotNull));
    });

    test(
        'errors reach FlutterError without an onError handler '
        'even when isLoggingEnabled is false', () {
      final reported = captureFlutterErrors();

      ViewModel.initialize(
        config: ViewModelConfig(isLoggingEnabled: false),
      );

      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      final vm = binding.read(_errorThrowingSpec);
      vm.listen(onChanged: () {
        throw 'Silent Error';
      });

      vm.trigger();

      expect(reported.single.exception, 'Silent Error');
      expect(reported.single.library, 'view_model');
      expect(reported.single.stack, isNotNull);
    });

    test('errors of hooks and cleanup reach FlutterError without a handler',
        () async {
      final reported = captureFlutterErrors();
      ViewModel.initialize(lifecycles: [_ThrowingLifecycle()]);
      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      binding
          .read(ViewModelSpec<TestNotifyVM>(builder: TestNotifyVM.new))
          .addThrowingDispose();
      binding.dispose();

      final provider = ViewModelBindingPauseProvider();
      addTearDown(provider.dispose);
      final controller = PauseAwareController(
        onWidgetPause: () => throw 'Pause Error',
        onWidgetResume: () {},
        providers: [provider],
      );
      addTearDown(controller.dispose);
      provider.pause();
      await Future<void>.delayed(Duration.zero);

      expect(
        reported.map((details) => details.exception),
        ['Lifecycle onCreate Error', 'Dispose Error', 'Pause Error'],
      );
    });

    test('a throwing FlutterError.onError does not stop other listeners', () {
      final original = FlutterError.onError;
      final originalDebugPrint = debugPrint;
      final logs = <String>[];
      FlutterError.onError = (_) => throw 'Reporter Error';
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      addTearDown(() {
        FlutterError.onError = original;
        debugPrint = originalDebugPrint;
      });
      var delivered = 0;
      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      final vm = binding.read(_errorThrowingSpec);
      vm.listen(onChanged: () => throw 'Original Error');
      vm.listen(onChanged: () => delivered++);

      vm.trigger();

      expect(delivered, 1);
      expect(logs.single, contains('Reporter Error'));
      expect(logs.single, contains('Original Error'));
    });

    testWidgets('an unhandled listener error fails the widget test',
        (tester) async {
      final binding = ViewModelBinding();
      addTearDown(binding.dispose);
      final vm = binding.read(_errorThrowingSpec);
      vm.listen(onChanged: () => throw 'Original Error');

      vm.trigger();

      expect(tester.takeException(), 'Original Error');
    });
  });
}
