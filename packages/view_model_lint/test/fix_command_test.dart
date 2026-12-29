import 'dart:io';

import 'package:test/test.dart';

const _framework = '''
mixin ViewModel {
  ViewModelBinding get viewModelBinding => ViewModelBinding();
}
class ViewModelBinding {
  T read<T extends ViewModel>(ViewModelFactory<T> spec) => spec.build();
  T watch<T extends ViewModel>(ViewModelFactory<T> spec) => spec.build();
  void dispose() {}
}
mixin ViewModelStateMixin {
  final ViewModelBinding viewModelBinding = ViewModelBinding();
}
abstract class StateViewModel<S> with ViewModel {}
class StateViewModelValueWatcher<S> {
  StateViewModelValueWatcher({required StateViewModel<S> viewModel});
}
abstract class ViewModelFactory<T> { T build(); }
class ViewModelSpec<T extends ViewModel> extends ViewModelFactory<T> {
  final T Function() builder;
  ViewModelSpec({required this.builder, Object? key, bool aliveForever = false});
  @override
  T build() => builder();
}
''';

const _before = '''
import 'package:view_model/view_model.dart';

class A with ViewModel {}

class B with ViewModel {}

class C extends B {}

class S extends StateViewModel<int> {}

final binding = ViewModelBinding();
final authSpec = ViewModelSpec(
  builder: A.new,
  aliveForever: true,
);
final stateSpec = ViewModelSpec(builder: S.new);
final ViewModelFactory<StateViewModel<int>> widened = stateSpec;
final cached = binding.read(authSpec);

class Page with ViewModelStateMixin {
  A get first => viewModelBinding.read(ViewModelSpec(builder: A.new));
  B get second => viewModelBinding.read(ViewModelSpec(builder: C.new));
  Object get watcher =>
      StateViewModelValueWatcher(viewModel: viewModelBinding.watch(stateSpec));
  late Object later;
  void init() {
    later = binding.read(stateSpec);
  }
}

class Other with ViewModelStateMixin {
  A get first => viewModelBinding.read(ViewModelSpec(builder: A.new));
}
''';

// Both extractions insert after `Page`, so the second waits for round two, as
// does the one of `Other`, which needs another name. The next round must not
// resolve `_bSpec` as a `C`: that is another instance.
const _after = '''
import 'package:view_model/view_model.dart';

class A with ViewModel {}

class B with ViewModel {}

class C extends B {}

class S extends StateViewModel<int> {}

final binding = ViewModelBinding();
final authSpec = ViewModelSpec(
  builder: A.new,
  key: 'auth',
  aliveForever: true,
);
final stateSpec = ViewModelSpec(builder: S.new);
final ViewModelFactory<StateViewModel<int>> widened = stateSpec;
A get cached => binding.read(authSpec);

class Page with ViewModelStateMixin {
  A get first => viewModelBinding.read(_aSpec);
  B get second => viewModelBinding.read(_bSpec);
  Object get watcher =>
      StateViewModelValueWatcher(viewModel: viewModelBinding.read(stateSpec));
  late Object later;
  void init() {
    later = binding.read<S>(stateSpec);
  }
}

final ViewModelSpec<B> _bSpec = ViewModelSpec(builder: C.new);

final ViewModelSpec<A> _aSpec = ViewModelSpec(builder: A.new);

class Other with ViewModelStateMixin {
  A get first => viewModelBinding.read(_aSpec2);
}

final ViewModelSpec<A> _aSpec2 = ViewModelSpec(builder: A.new);
''';

void main() {
  test(
    'fix command applies quick fixes in rounds and leaves the rest',
    () async {
      final root = Directory.systemTemp.createTempSync('view_model_lint_fix_');
      addTearDown(() => root.deleteSync(recursive: true));
      void write(String path, String content) {
        final file = File('${root.path}/$path');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(content);
      }

      final pluginPath = Directory.current.absolute.path;
      write('framework/pubspec.yaml', '''
name: view_model
environment:
  sdk: '>=3.10.0 <4.0.0'
''');
      write('framework/lib/view_model.dart', _framework);
      write('app/pubspec.yaml', '''
name: fix_consumer
environment:
  sdk: '>=3.10.0 <4.0.0'
dependencies:
  view_model:
    path: ../framework
''');
      write('app/analysis_options.yaml', '''
plugins:
  view_model_lint:
    path: '$pluginPath'
''');
      write('app/lib/main.dart', _before);
      final app = '${root.path}/app';
      // The server otherwise leaves the compiled plugin in `~/.dartServer`.
      final environment = {
        'ANALYZER_STATE_LOCATION_OVERRIDE': '${root.path}/state',
      };
      Future<ProcessResult> dart(List<String> arguments) => Process.run(
        Platform.resolvedExecutable,
        arguments,
        workingDirectory: pluginPath,
        environment: environment,
      );
      String output(ProcessResult result) =>
          '${result.stdout}\n${result.stderr}';

      final get = await Process.run(Platform.resolvedExecutable, [
        'pub',
        'get',
      ], workingDirectory: app);
      expect(get.exitCode, 0, reason: output(get));

      final dryRun = await dart(['run', 'bin/fix.dart', '--dry-run', app]);
      expect(dryRun.exitCode, 0, reason: output(dryRun));
      expect(
        dryRun.stdout,
        allOf(
          contains('5 fixes available in 1 files.'),
          contains('Check cached lookups of another type'),
        ),
        reason: output(dryRun),
      );
      expect(File('$app/lib/main.dart').readAsStringSync(), _before);

      final run = await dart(['run', 'bin/fix.dart', app]);
      expect(run.exitCode, 0, reason: output(run));
      expect(
        run.stdout,
        allOf(
          contains('lib/main.dart:12  view_model_alive_forever_key'),
          contains("Move the spec to the top-level variable '_bSpec'"),
          contains("Write the spec's type 'S' explicitly"),
          contains('7 fixes applied in 1 files.'),
          contains('Check cached lookups of another type'),
          contains('2 view_model_lint diagnostics need a manual change'),
        ),
        reason: output(run),
      );
      expect(File('$app/lib/main.dart').readAsStringSync(), _after);

      // The next run leaves the fixed code alone. Without a type to write, it
      // has nothing to remind of.
      write('app/lib/main.dart', _after.replaceFirst("  key: 'auth',\n", ''));
      final again = await dart(['run', 'bin/fix.dart', app]);
      expect(
        again.stdout,
        allOf(
          contains('1 fixes applied in 1 files.'),
          isNot(contains('Check cached lookups')),
          contains('2 view_model_lint diagnostics need a manual change'),
        ),
        reason: output(again),
      );
      expect(File('$app/lib/main.dart').readAsStringSync(), _after);

      final done = await dart(['run', 'bin/fix.dart', app]);
      expect(
        done.stdout,
        allOf(
          contains('0 fixes applied in 0 files.'),
          isNot(contains('reported no view_model_lint diagnostics')),
          contains('2 view_model_lint diagnostics need a manual change'),
        ),
        reason: output(done),
      );

      final analyzed = await Process.run(
        Platform.resolvedExecutable,
        ['analyze', '--format=machine'],
        workingDirectory: app,
        environment: environment,
      );
      final codes = {
        for (final line in '${analyzed.stdout}'.split('\n'))
          if (line.split('|') case [_, _, final code, ...]) code.toLowerCase(),
      };
      expect(codes, {
        'view_model_cached_instance',
        'view_model_spec_type_mismatch',
      }, reason: output(analyzed));

      final usage = await dart(['run', 'bin/fix.dart', '--bad']);
      expect(usage.exitCode, 64);
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );

  test('fix command says when the analysis reports no diagnostics', () async {
    final root = Directory.systemTemp.createTempSync('view_model_lint_fix_');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/pubspec.yaml').writeAsStringSync('''
name: no_plugin
environment:
  sdk: '>=3.10.0 <4.0.0'
''');
    File('${root.path}/main.dart').writeAsStringSync('void main() {}');

    final run = await Process.run(Platform.resolvedExecutable, [
      'run',
      'bin/fix.dart',
      root.path,
    ]);

    expect(run.exitCode, 0, reason: '${run.stderr}');
    expect(
      run.stdout,
      allOf(
        contains('0 fixes applied in 0 files.'),
        contains('dart analyze reported no view_model_lint diagnostics.'),
      ),
    );
  });
}
