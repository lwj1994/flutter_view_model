import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/view_model.dart';

class _Counter extends StateViewModel<int> {
  _Counter() : super(state: 0);

  void increment() => setState(state + 1);
}

final _counterSpec = ViewModelSpec<_Counter>(
  key: 'first-frame-counter',
  builder: _Counter.new,
);

/// Shows the counter through every kind of host, above a page that changes it.
class _App extends StatefulWidget {
  const _App();

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> with ViewModelStateMixin {
  @override
  Widget build(BuildContext context) {
    final counter = viewModelBinding.watch(_counterSpec);
    // A constant page, so that only its own host builds it again.
    const page = _Page();
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(children: [
        Text('state ${counter.state}'),
        page,
        const _StatelessHostParent(),
        StateViewModelSelector<int, int>(
          viewModel: counter,
          selector: (state) => state,
          builder: (_, state) => Column(children: [
            Text('selector $state'),
            page,
          ]),
        ),
        StateViewModelValueWatcher<int>(
          viewModel: counter,
          selectors: [(state) => state],
          builder: (state) => Column(children: [
            Text('watcher $state'),
            page,
          ]),
        ),
      ]),
    );
  }
}

class _StatelessHostParent extends StatefulWidget {
  const _StatelessHostParent();

  @override
  State<_StatelessHostParent> createState() => _StatelessHostParentState();
}

class _StatelessHostParentState extends State<_StatelessHostParent> {
  final _host = _StatelessHost();

  @override
  Widget build(BuildContext context) => _host;
}

class _StatelessHost extends StatelessWidget with ViewModelStatelessMixin {
  @override
  Widget build(BuildContext context) => Column(children: [
        Text('stateless ${viewModelBinding.watch(_counterSpec).state}'),
        const _Page(),
      ]);
}

/// Starts loading when it is opened, as many pages do.
class _Page extends StatefulWidget {
  const _Page();

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with ViewModelStateMixin {
  @override
  void initState() {
    super.initState();
    _phases.add(SchedulerBinding.instance.schedulerPhase);
    viewModelBinding.read(_counterSpec).increment();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

final _phases = <SchedulerPhase>[];

List<String> _shownTexts() {
  final texts = <String>[];
  void visit(Element element) {
    if (element.widget case Text(:final data?)) texts.add(data);
    element.visitChildren(visit);
  }

  visit(WidgetsBinding.instance.rootElement!);
  return texts;
}

void main() {
  tearDown(ViewModel.reset);

  // A plain test: `testWidgets` builds the first tree inside of a frame, which
  // `runApp` does not.
  test('the first frame of an app shows what its pages changed in initState',
      () async {
    WidgetsFlutterBinding.ensureInitialized();
    final errors = <Object>[];
    final reportError = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details.exception);
    addTearDown(() => FlutterError.onError = reportError);

    final firstFrame = <String>[];
    WidgetsBinding.instance
        .addPostFrameCallback((_) => firstFrame.addAll(_shownTexts()));
    runApp(const _App());
    await WidgetsBinding.instance.endOfFrame;

    expect(errors, isEmpty);
    expect(_phases, everyElement(SchedulerPhase.idle));
    expect(_phases, hasLength(4));
    expect(firstFrame, ['state 4', 'stateless 4', 'selector 4', 'watcher 4']);
  });
}
