import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/src/view_model/util.dart';
import 'package:view_model/view_model.dart';

class _MissingVm with ViewModel {}

class _Page extends StatefulWidget {
  const _Page();

  @override
  State<_Page> createState() => _PageState();
}

/// Has no `initState` of its own, so no frame of it is on the stack that
/// creates the binding.
class _PageState extends State<_Page> with ViewModelStateMixin {
  String get bindingName => viewModelBinding.getName();
  String get bindingId => viewModelBinding.id;

  @override
  Widget build(BuildContext context) => const SizedBox();
}

class _StatelessPage extends StatelessWidget with ViewModelStatelessMixin {
  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  var assertionsEnabled = false;
  assert(() {
    assertionsEnabled = true;
    return true;
  }());
  setUp(ViewModel.reset);
  tearDown(ViewModel.reset);

  test('assertion mode matches the requested debug or release conditions', () {
    expect(assertionsEnabled, kDebugMode);
  });

  test('binding names use only the runtime type outside debug mode', () {
    final owner = ViewModelBinding();
    addTearDown(owner.dispose);
    expect(owner.getName(),
        kDebugMode ? contains('ViewModelBinding') : 'ViewModelBinding');
    if (!kDebugMode) {
      var captured = false;
      final locator = StackPathLocator(captureTrace: () {
        captured = true;
        throw StateError('Non-debug names must not capture a stack.');
      });
      expect(locator.getCurrentObjectPath(), isEmpty);
      expect(locator.ready, isFalse);
      // The locator catches what capturing throws.
      expect(captured, isFalse);
    }
  });

  testWidgets('a page is named by its class only in debug mode',
      (tester) async {
    await tester.pumpWidget(const _Page());
    final page = tester.state<_PageState>(find.byType(_Page));
    expect(page.bindingName,
        kDebugMode ? startsWith('_PageState#') : 'WidgetViewModelBinding');
    expect(page.bindingId, startsWith(page.bindingName));

    await tester.pumpWidget(_StatelessPage());
    final widget = tester.widget<_StatelessPage>(find.byType(_StatelessPage));
    expect(widget.getViewModelBindingName(),
        kDebugMode ? startsWith('_StatelessPage#') : 'WidgetViewModelBinding');
  });

  testWidgets('missing cached builder asserts or reports and renders empty',
      (tester) async {
    final errors = <(Object, ErrorType)>[];
    ViewModel.initialize(
        config: ViewModelConfig(
      onError: (error, _, type) => errors.add((error, type)),
    ));
    await tester.pumpWidget(CachedViewModelBuilder<_MissingVm>(
      shareKey: 'missing',
      builder: (_) => const Text('unexpected'),
    ));
    if (assertionsEnabled) {
      expect(tester.takeException(), isA<ViewModelError>());
      expect(errors, isEmpty);
    } else {
      expect(tester.takeException(), isNull);
      expect(errors.single.$1, isA<ViewModelError>());
      expect(errors.single.$1.toString(), contains('missing'));
      expect(errors.single.$2, ErrorType.listener);
      expect(find.byType(SizedBox), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
