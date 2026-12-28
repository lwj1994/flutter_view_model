// ignore_for_file: non_constant_identifier_names

import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer/src/lint/registry.dart'; // ignore: implementation_imports
import 'package:analyzer_plugin/protocol/protocol_common.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:analyzer_testing/src/analysis_rule/pub_package_resolution.dart'; // ignore: implementation_imports
import 'package:test/test.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';
import 'package:view_model_lint/src/rules.dart';

void main() {
  for (final kind in ViewModelRuleKind.values) {
    Registry.ruleRegistry.registerLintRule(ViewModelRule(kind));
  }
  defineReflectiveSuite(() {
    defineReflectiveTests(CachedTest);
    defineReflectiveTests(AliveTest);
    defineReflectiveTests(ConstructionTest);
    defineReflectiveTests(CycleTest);
    defineReflectiveTests(ListenInBuildTest);
    defineReflectiveTests(InstanceHandoffTest);
    defineReflectiveTests(IdentityCollisionTest);
    defineReflectiveTests(SelectorWithWatchTest);
    defineReflectiveTests(UndisposedBindingTest);
    defineReflectiveTests(TemporarySpecTest);
    defineReflectiveTests(SpecTypeMismatchTest);
    defineReflectiveTests(CachedLookupTest);
  });
}

abstract class _ViewModelTest extends AnalysisRuleTest {
  @override
  void setUp() {
    newPackage('other')
      ..addFile('lib/src/auth.dart', '''
import 'package:view_model/view_model.dart';
class Auth with ViewModel {}
''')
      ..addFile('lib/other.dart', '''
import 'src/auth.dart';
Auth create() => Auth();
''');
    newPackage('view_model_annotation').addFile(
      'lib/view_model_annotation.dart',
      'class GenSpec { const GenSpec(); }',
    );
    newPackage('view_model').addFile('lib/view_model.dart', '''
abstract interface class ViewModelBindingHost {}
mixin ViewModel implements ViewModelBindingHost {
  ViewModelBinding get viewModelBinding => throw UnimplementedError();
  void Function() listen({required void Function() onChanged}) => () {};
  static T readCached<T extends ViewModel>({Object? key}) =>
      throw UnimplementedError();
}
class ViewModelBinding {
  T read<T extends ViewModel>(ViewModelFactory<T> spec) => spec.build();
  T watch<T extends ViewModel>(ViewModelFactory<T> spec) => spec.build();
  T readCached<T extends ViewModel>({Object? key, Object? tag}) =>
      throw UnimplementedError();
  T? maybeWatchCached<T extends ViewModel>({Object? key, Object? tag}) => null;
  List<T> readCachesByTag<T extends ViewModel>(Object tag) => [];
  void listen<T extends ViewModel>(ViewModelFactory<T> spec,
    {required void Function() onChanged}) {}
  void listenState<T extends StateViewModel<S>, S>(ViewModelFactory<T> spec,
    {required void Function(S, S) onChanged}) {}
  void listenStateSelect<T extends StateViewModel<S>, S, R>(
    ViewModelFactory<T> spec, {required R Function(S) selector,
    required void Function(R, R) onChanged}) {}
  void onUpdate() {}
  void dispose() {}
}
extension ViewModelBindingHostExtension on ViewModelBindingHost {
  VM watchViewModel<VM extends ViewModel>(
    {required ViewModelFactory<VM> factory}) => factory.build();
  VM readViewModel<VM extends ViewModel>(
    {required ViewModelFactory<VM> factory}) => factory.build();
  void listenViewModel<VM extends ViewModel>(
    {required ViewModelFactory<VM> factory,
    required void Function() onChanged}) {}
  void listenViewModelState<VM extends StateViewModel<S>, S>(
    {required ViewModelFactory<VM> factory,
    required void Function(S, S) onChanged}) {}
  void listenViewModelStateSelect<VM extends StateViewModel<S>, S, R>(
    {required ViewModelFactory<VM> factory, required R Function(S) selector,
    required void Function(R, R) onChanged}) {}
}
mixin ViewModelStateMixin implements ViewModelBindingHost {
  late final ViewModelBinding viewModelBinding = ViewModelBinding();
}
abstract class StateViewModel<S> with ViewModel {}
class StateViewModelValueWatcher<S> {
  StateViewModelValueWatcher({required StateViewModel<S> viewModel});
}
class ViewModelBuilder<T extends ViewModel> {
  ViewModelBuilder(ViewModelFactory<T> provider, {Object? key});
}
abstract mixin class ViewModelFactory<T> { T build(); }
class ViewModelSpec<T extends ViewModel> extends ViewModelFactory<T> {
  ViewModelSpec({required T Function() builder, Object? key,
    Object? tag, bool aliveForever = false});
  @override
  T build() => throw UnimplementedError();
  void setProxy(ViewModelSpec<T> spec) {}
  static ViewModelSpecWithArg<T, A> arg<T extends ViewModel, A>({
    required T Function(A) builder, Object? Function(A)? key,
    bool Function(A)? aliveForever}) =>
      ViewModelSpecWithArg(builder: builder, key: key, aliveForever: aliveForever);
}
class ViewModelProvider<T extends ViewModel> extends ViewModelSpec<T> {
  ViewModelProvider({required super.builder});
}
class ViewModelSpecWithArg<T extends ViewModel, A> {
  ViewModelSpecWithArg({required T Function(A) builder, Object? Function(A)? key,
    bool Function(A)? aliveForever});
  ViewModelFactory<T> call(A arg) => throw UnimplementedError();
}
''');
    super.setUp();
  }

  Future<void> check(String source) async {
    var content = "import 'package:view_model/view_model.dart';\n";
    final diagnostics = <ExpectedDiagnostic>[];
    while (source.contains('[[')) {
      final start = source.indexOf('[[');
      final end = source.indexOf(']]', start);
      content += source.substring(0, start);
      final marked = source.substring(start + 2, end);
      diagnostics.add(lint(content.length, marked.length));
      content += marked;
      source = source.substring(end + 2);
    }
    content += source;
    await assertDiagnostics(content, diagnostics);
  }

  /// Applies fix number [fix] of [kind] to the diagnostic marked in [source]
  /// and expects [expected], or no edit when [expected] is null. An import
  /// the fix sorts before the common header is expected as [addedImport].
  Future<void> checkFix(
    ViewModelRuleKind kind,
    String source,
    String? expected, {
    int fix = 0,
    String addedImport = '',
  }) async {
    const header = "import 'package:view_model/view_model.dart';\n";
    final start = source.indexOf('[[');
    final end = source.indexOf(']]');
    final content =
        header +
        source.substring(0, start) +
        source.substring(start + 2, end) +
        source.substring(end + 2);
    await assertDiagnostics(content, [
      lint(header.length + start, end - start - 2),
    ]);
    final fixed = await applyFix(kind, result, fix: fix);
    expect(fixed, expected == null ? null : addedImport + header + expected);
    if (fixed != null) await checkCompiles(fixed);
  }

  /// The content of [unit] after fix number [fix] for its only diagnostic of
  /// [kind], or null without an edit.
  Future<String?> applyFix(
    ViewModelRuleKind kind,
    ResolvedUnitResult unit, {
    int fix = 0,
  }) async => (await applyFixes(kind, unit, fix: fix)).single;

  /// The result of [applyFix] for each diagnostic of [kind] on its own.
  Future<List<String?>> applyFixes(
    ViewModelRuleKind kind,
    ResolvedUnitResult unit, {
    int fix = 0,
  }) async {
    final library = await unit.session.getResolvedLibrary(
      unit.path,
    ) as ResolvedLibraryResult;
    final fixed = <String?>[];
    for (final diagnostic in unit.diagnostics) {
      if (diagnostic.diagnosticCode.lowerCaseName != viewModelCodeName(kind)) {
        continue;
      }
      final context = CorrectionProducerContext.createResolved(
        libraryResult: library,
        unitResult: unit,
        diagnostic: diagnostic,
        selectionOffset: diagnostic.offset,
        selectionLength: diagnostic.length,
      );
      final builder = ChangeBuilder(session: unit.session);
      await viewModelFixes[kind]![fix](context: context).compute(builder);
      final edits = builder.sourceChange.edits;
      fixed.add(
        edits.isEmpty
            ? null
            : SourceEdit.applySequence(unit.content, edits.single.edits),
      );
    }
    return fixed;
  }

  var _fixedFiles = 0;

  /// Expects that [content] has no compile error.
  Future<void> checkCompiles(String content) async {
    // A file of its own: the analysis of a changed file can be stale.
    final path = '$testPackageLibPath/fixed_${_fixedFiles++}.dart';
    newFile(path, content);
    final errors = (await resolveFile(path)).diagnostics
        .where((it) => it.diagnosticCode.severity == DiagnosticSeverity.ERROR);
    expect(errors, isEmpty, reason: content);
  }
}

@reflectiveTest
class CachedTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_cached_instance';

  Future<void> test_fields_assignments_and_top_level() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
final global = [[binding.read(spec)]];
class Host {
  late final child = [[binding.watch(spec)]];
  Child? other;
  Host() : other = [[binding.read(spec)]];
  void init() { other = [[binding.read(spec)]]; }
}
''');

  Future<void> test_getters_locals_callbacks_and_transformed_results() =>
      check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
class Host {
  Child get child => binding.watch(spec);
  final callback = () => binding.read(spec);
  late final text = binding.read(spec).toString();
  Child use() { final child = binding.read(spec); return child; }
}
''');

  Future<void> test_block_getter_local_declarations() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  Child get child {
    final session = viewModelBinding.read(spec);
    session.toString();
    return session;
  }
  Child get observed {
    final session = viewModelBinding.watch(spec);
    return session;
  }
}
''');

  Future<void> test_block_getter_and_method_local_assignments() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  Child get child {
    Child session;
    session = viewModelBinding.read(spec);
    return session;
  }
  Child resolve() {
    Child session;
    session = viewModelBinding.watch(spec);
    return session;
  }
}
''');

  Future<void> test_block_getter_field_assignments() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  late Child session;
  Child get child {
    this.session = [[viewModelBinding.read(spec)]];
    session = [[viewModelBinding.watch(spec)]];
    return session;
  }
}
''');

  Future<void> test_cached_and_extension_resolutions() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Page with ViewModelStateMixin {
  late final a = [[watchViewModel(factory: spec)]];
  late final b = [[viewModelBinding.readCached<Child>(key: 'b')]];
  late final c = [[viewModelBinding.maybeWatchCached<Child>(key: 'c')]];
  late final d = viewModelBinding.readCachesByTag<Child>('d');
}
''');

  Future<void> test_fix_field_becomes_getter() => checkFix(
    ViewModelRuleKind.cachedInstance,
    '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  /// The child.
  late final Child child = [[viewModelBinding.read(spec)]];
}
''',
    '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  /// The child.
  Child get child => viewModelBinding.read(spec);
}
''',
  );

  Future<void> test_fix_inferred_top_level_and_static_fields_1() async {
    await checkFix(
      ViewModelRuleKind.cachedInstance,
      '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
final global = [[binding.watch(spec)]];
''',
      '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
Child get global => binding.watch(spec);
''',
    );
  }

  Future<void> test_fix_inferred_top_level_and_static_fields_2() async {
    await checkFix(
      ViewModelRuleKind.cachedInstance,
      '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
class Host {
  static final shared = [[binding.read(spec)]];
}
''',
      '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
class Host {
  static Child get shared => binding.read(spec);
}
''',
    );
  }

  Future<void> test_fix_skips_assignments_and_mutable_fields_1() async {
    await checkFix(ViewModelRuleKind.cachedInstance, '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
class Host {
  Child? child;
  void init() { child = [[binding.read(spec)]]; }
}
''', null);
  }

  Future<void> test_fix_skips_assignments_and_mutable_fields_2() async {
    await checkFix(ViewModelRuleKind.cachedInstance, '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  late Child child = [[viewModelBinding.read(spec)]];
}
''', null);
  }

  Future<void> test_fix_keeps_a_call_that_finds_the_same_instance() async {
    const calls = [
      'viewModelBinding.read(spec(id))',
      'viewModelBinding.read(spec((id)!))',
      'viewModelBinding.read(spec(this.id ?? ids[0]))',
      'viewModelBinding.read(spec(id == null ? 1 : ids.first as int))',
      r"viewModelBinding.read(spec('user-$id'))",
      'viewModelBinding.read(spec((id, name: id)))',
      'viewModelBinding.read(spec(const [1]))',
      'viewModelBinding.read(Specs.of(id))',
      'viewModelBinding.read(ChildFactory(id))',
      'viewModelBinding.read(ViewModelSpec(builder: () => Child(id), key: id))',
      'this.viewModelBinding.read(spec(viewModelBinding.read(spec(1)).id))',
    ];
    await check(_callSource(calls));

    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    for (final (index, call) in calls.indexed) {
      expect(fixed[index], contains('  Child get field$index => $call;'));
    }
  }

  // A getter would resolve another instance on every access.
  Future<void> test_fix_skips_a_call_that_can_find_another_instance() async {
    await check(
      _callSource(const [
        'viewModelBinding.read(spec(Object()))',
        'viewModelBinding.read(spec((1, Object())))',
        'viewModelBinding.read(spec(next()))',
        'viewModelBinding.read(spec(id.toString()))',
        'viewModelBinding.read(spec(count++))',
        'viewModelBinding.read(spec(++count))',
        'viewModelBinding.read(spec([id]))',
        'viewModelBinding.read(spec(() => id))',
        'viewModelBinding.read(Specs.of(next()))',
        'viewModelBinding.read(ChildFactory(next()))',
        'viewModelBinding.read(ViewModelSpec(builder: Child.new, key: Object()))',
        'viewModelBinding.readCached<Child>(key: next())',
        'newBinding().read(spec(1))',
      ]),
    );

    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, hasLength(13));
    expect(fixed, everyElement(isNull));
  }

  /// A class with a field for each of [calls].
  static String _callSource(List<String> calls) =>
      '''
class Child with ViewModel { Child([this.id]); final Object? id; }
final spec = ViewModelSpec.arg<Child, Object?>(
  builder: Child.new, key: (id) => id);
class Specs {
  static ViewModelSpec<Child> of(Object? id) =>
    ViewModelSpec(builder: Child.new, key: id);
}
class ChildFactory extends ViewModelFactory<Child> {
  ChildFactory(this.id);
  final Object? id;
  @override
  Child build() => Child(id);
}
var count = 0;
Object next() => Object();
ViewModelBinding newBinding() => ViewModelBinding();
class Page with ViewModelStateMixin {
  Page(this.id, this.ids);
  final Object? id;
  final List<Object> ids;
${[for (final (index, call) in calls.indexed) '  late final field$index = [[$call]];'].join('\n')}
}
''';

  // `Object get auth` would resolve a `ViewModel`, which throws.
  Future<void> test_fix_skips_a_private_type_of_another_library() async {
    newFile('$testPackageLibPath/specs.dart', '''
import 'package:view_model/view_model.dart';
class _Auth with ViewModel {}
final authSpec = ViewModelSpec(builder: _Auth.new);
''');
    await checkFix(ViewModelRuleKind.cachedInstance, '''
import 'specs.dart';
class Page with ViewModelStateMixin {
  late final auth = [[viewModelBinding.read(authSpec)]];
}
''', null);
  }

  Future<void> test_same_method_name_is_not_framework() => check('''
class Child with ViewModel {}
class Other { Child read() => Child(); }
final child = Other().read();
''');

  Future<void> test_suppression() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
// ignore: view_model_cached_instance
final child = ViewModelBinding().read(spec);
''');
}

@reflectiveTest
class AliveTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_alive_forever_key';

  Future<void> test_missing_and_null_keys() => check('''
class Child with ViewModel {}
final a = [[ViewModelSpec(builder: Child.new, aliveForever: true)]];
final b = [[ViewModelSpec(builder: Child.new, aliveForever: true, key: null)]];
final c = [[ViewModelSpec.arg<Child, int>(
  builder: (_) => Child(), aliveForever: (_) => true, key: (_) => null)]];
''');

  Future<void> test_fix_adds_key_from_variable_name_1() async {
    await checkFix(
      ViewModelRuleKind.aliveForeverKey,
      '''
class Child with ViewModel {}
final authSpec = [[ViewModelSpec(builder: Child.new, aliveForever: true)]];
''',
      '''
class Child with ViewModel {}
final authSpec = ViewModelSpec(builder: Child.new, key: 'auth', aliveForever: true);
''',
    );
  }

  Future<void> test_fix_adds_key_from_variable_name_2() async {
    await checkFix(
      ViewModelRuleKind.aliveForeverKey,
      '''
class Child with ViewModel {}
final retained = [[ViewModelSpec(builder: Child.new, aliveForever: true, key: null)]];
''',
      '''
class Child with ViewModel {}
final retained = ViewModelSpec(builder: Child.new, aliveForever: true, key: 'retained');
''',
    );
  }

  Future<void> test_fix_adds_argument_key_1() async {
    await checkFix(
      ViewModelRuleKind.aliveForeverKey,
      '''
class Child with ViewModel {}
final userCacheSpec = [[ViewModelSpec.arg<Child, int>(
  builder: (_) => Child(), aliveForever: (_) => true)]];
''',
      '''
class Child with ViewModel {}
final userCacheSpec = ViewModelSpec.arg<Child, int>(
  builder: (_) => Child(), key: (arg) => ('userCache', arg), aliveForever: (_) => true);
''',
    );
  }

  Future<void> test_fix_adds_argument_key_2() async {
    await checkFix(
      ViewModelRuleKind.aliveForeverKey,
      '''
class Child with ViewModel {}
final cache = [[ViewModelSpecWithArg<Child, int>(
  builder: (_) => Child(), aliveForever: (_) => true, key: (_) => null)]];
''',
      '''
class Child with ViewModel {}
final cache = ViewModelSpecWithArg<Child, int>(
  builder: (_) => Child(), aliveForever: (_) => true, key: (arg) => ('cache', arg));
''',
    );
  }

  Future<void> test_fix_keeps_one_argument_per_line() => checkFix(
    ViewModelRuleKind.aliveForeverKey,
    '''
class Child with ViewModel {}
final authSpec = [[ViewModelSpec(
  builder: Child.new,
  aliveForever: true,
)]];
''',
    '''
class Child with ViewModel {}
final authSpec = ViewModelSpec(
  builder: Child.new,
  key: 'auth',
  aliveForever: true,
);
''',
  );

  // With an equal key, both specs would find the instance of the first one.
  Future<void> test_fix_adds_a_key_that_no_spec_of_the_type_has() async {
    newFile('$testPackageLibPath/part.dart', '''
part of 'test.dart';
final inPart = ViewModelSpec(builder: Child.new, key: 'part');
''');
    await check('''
part 'part.dart';
class Child with ViewModel {}
class Other with ViewModel {}
const constant = 'constant';
final a = ViewModelSpec(builder: Child.new, key: 'plain');
final b = ViewModelSpec(builder: Child.new, key: 'plain2', tag: 'other');
final c = ViewModelSpec(builder: Child.new, key: constant);
final d = ViewModelSpec.arg<Child, int>(
  builder: (_) => Child(), key: (id) => ('record', id));
final e = ViewModelSpec(builder: Other.new, key: 'other');
final cached = ViewModelBinding().readCached<Child>(key: 'cached');
class Specs {
  static final plain = [[ViewModelSpec(builder: Child.new, aliveForever: true)]];
  static final constant = [[ViewModelSpec(builder: Child.new, aliveForever: true)]];
  static final record = [[ViewModelSpec.arg<Child, int>(
    builder: (_) => Child(), aliveForever: (_) => true)]];
  static final part = [[ViewModelSpec(builder: create, aliveForever: true)]];
  static final other = [[ViewModelSpec(builder: Child.new, aliveForever: true)]];
  static final cached = [[ViewModelSpec(builder: Child.new, aliveForever: true)]];
  static Child create() => Child();
}
''');

    final keys = [
      for (final fixed in await applyFixes(
        ViewModelRuleKind.aliveForeverKey,
        result,
      ))
        RegExp('key: (.*), aliveForever').firstMatch(fixed!)!.group(1),
    ];
    expect(keys, [
      "'plain3'",
      "'constant2'",
      "(arg) => ('record2', arg)",
      "'part2'",
      "'other'",
      "'cached'",
    ]);
  }

  // One key for every `id` would share the instance of the first one.
  Future<void> test_fix_skips_a_spec_that_uses_its_scope() =>
      checkFix(ViewModelRuleKind.aliveForeverKey, '''
class Child with ViewModel { Child(this.id); final int id; }
final binding = ViewModelBinding();
Child child(int id) => binding.read(
  [[ViewModelSpec(builder: () => Child(id), aliveForever: true)]]);
''', null);

  Future<void> test_unkeyed_parameterized_specs_are_allowed() => check('''
class Child with ViewModel {}
final a = ViewModelSpec.arg<Child, String>(builder: (_) => Child());
final b = ViewModelSpecWithArg<Child, int>(builder: (_) => Child(), key: null);
final c = ViewModelSpec.arg<Child, int>(builder: (_) => Child(), key: (_) => null);
''');

  Future<void> test_valid_and_unknown_keys() => check('''
class Child with ViewModel {}
final a = ViewModelSpec(builder: Child.new, aliveForever: true, key: 'child');
final b = ViewModelSpec(builder: Child.new);
ViewModelSpec<Child> dynamicKey(Object? key) =>
  ViewModelSpec(builder: Child.new, aliveForever: true, key: key);
final c = ViewModelSpec.arg<Child, int>(
  builder: (_) => Child(), aliveForever: (_) => true, key: (id) => id);
final d = ViewModelSpec(builder: Child.new, aliveForever: false);
final e = ViewModelSpec.arg<Child, int>(
  builder: (_) => Child(), aliveForever: (_) => false);
''');
}

@reflectiveTest
class ConstructionTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_unmanaged_construction';

  Future<void> test_generated_spec_factory() => check('''
import 'package:view_model_annotation/view_model_annotation.dart';
@GenSpec()
class Child with ViewModel {
  Child._();
  factory Child.spec() => Child._();
}
final spec = ViewModelSpec(builder: Child.spec);
''');

  Future<void> test_direct_and_wrong_callback() => check('''
class Child with ViewModel {}
final a = [[Child()]];
final b = ViewModelSpec(builder: Child.new, key: [[Child()]]);
final c = ViewModelSpec.arg<Child, int>(builder: ChildFactory.build,
  key: (_) => [[Child()]]);
class ChildFactory {
  static Child build(int value) => [[Child()]];
}
''');

  Future<void> test_managed_builders_factories_and_other_types() => check('''
class Child with ViewModel {}
final a = ViewModelSpec(builder: () => Child());
final b = ViewModelSpec.arg<Child, int>(builder: (_) { return Child(); });
class Factory extends ViewModelFactory<Child> {
  @override
  Child build() => Child();
}
final data = Object();
''');

  Future<void> test_inherited_view_model() => check('''
class Base with ViewModel {}
class Child extends Base {}
Child make() => [[Child()]];
''');
}

@reflectiveTest
class CycleTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_dependency_cycle';

  Future<void> test_shadowed_binding_is_not_parent_binding() => check('''
final spec = ViewModelSpec(builder: A.new);
class A with ViewModel {
  A use(ViewModelBinding viewModelBinding) => viewModelBinding.read(spec);
}
''');

  Future<void> test_cycle_and_self_cycle() => check('''
final aSpec = ViewModelSpec(builder: A.new);
final bSpec = ViewModelSpec(builder: B.new);
class A with ViewModel {
  B get child => [[viewModelBinding.read(bSpec)]];
  A get self => [[viewModelBinding.read(aSpec)]];
}
class B with ViewModel {
  A get child => [[viewModelBinding.watch(aSpec)]];
}
''');

  Future<void> test_diamond_is_not_cycle() => check('''
final bSpec = ViewModelSpec(builder: B.new);
final cSpec = ViewModelSpec(builder: C.new);
final dSpec = ViewModelSpec(builder: D.new);
class A with ViewModel {
  B get b => viewModelBinding.read(bSpec);
  C get c => viewModelBinding.watch(cSpec);
}
class B with ViewModel { D get d => viewModelBinding.read(dSpec); }
class C with ViewModel { D get d => viewModelBinding.read(dSpec); }
class D with ViewModel {}
''');

  Future<void> test_cross_library_getters() async {
    newFile('$testPackageLibPath/other.dart', '''
import 'package:view_model/view_model.dart';
import 'test.dart';
final bSpec = ViewModelSpec(builder: B.new);
class B with ViewModel { A get a => viewModelBinding.read(aSpec); }
''');
    await check('''
import 'other.dart';
final aSpec = ViewModelSpec(builder: A.new);
class A with ViewModel { B get b => [[viewModelBinding.watch(bSpec)]]; }
''');
  }

  Future<void> test_cross_library_overridden_binding_is_not_parent() async {
    newFile('$testPackageLibPath/other.dart', '''
import 'package:view_model/view_model.dart';
import 'test.dart';
final bSpec = ViewModelSpec(builder: B.new);
class B with ViewModel {
  @override
  ViewModelBinding get viewModelBinding => ViewModelBinding();
  A get a => viewModelBinding.read(aSpec);
}
''');
    await check('''
import 'other.dart';
final aSpec = ViewModelSpec(builder: A.new);
class A with ViewModel { B get b => viewModelBinding.watch(bSpec); }
''');
  }
}

@reflectiveTest
class ListenInBuildTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_listen_in_build';

  Future<void> test_build_getters_and_refresh() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Page with ViewModelStateMixin {
  Object build(Object context) {
    [[viewModelBinding.listen(spec, onChanged: () {})]];
    [[listenViewModel(factory: spec, onChanged: () {})]];
    return Object();
  }
  void didUpdateWidget(Object old) {
    [[viewModelBinding.listen(spec, onChanged: () {})]];
  }
  Child get child {
    [[viewModelBinding.read(spec).listen(onChanged: () {})]];
    return viewModelBinding.read(spec);
  }
}
class Host extends ViewModelBinding {
  @override
  void onUpdate() {
    [[listen(spec, onChanged: () {})]];
  }
}
class Parent with ViewModel {
  Child get child {
    [[viewModelBinding.listen(spec, onChanged: () {})]];
    return viewModelBinding.read(spec);
  }
}
''');

  Future<void> test_initialization_callbacks_and_other_hosts() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Page with ViewModelStateMixin {
  void initState() {
    viewModelBinding.listen(spec, onChanged: () {});
  }
  Object build(Object context) {
    void onTap() => viewModelBinding.listen(spec, onChanged: () {});
    return [onTap, () => viewModelBinding.listen(spec, onChanged: () {})];
  }
}
class Parent with ViewModel {
  Parent() {
    viewModelBinding.listen(spec, onChanged: () {});
  }
}
class Plain {
  final binding = ViewModelBinding();
  Object build() {
    binding.listen(spec, onChanged: () {});
    return Object();
  }
}
class Stream {
  void listen(void Function() onData) {}
}
Object get stream {
  Stream().listen(() {});
  return Object();
}
''');
}

@reflectiveTest
class InstanceHandoffTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_instance_handoff';

  Future<void> test_constructor_parameters() => check('''
class Child with ViewModel {}
class Page {
  final Child child;
  final Child? other;
  Page([[this.child]], {[[this.other]]});
}
class Service {
  final Object value;
  Service([[Child child]]) : value = child;
}
class Parent with ViewModel {
  Parent([[Child child]]);
}
class Base {
  Base([[Child child]]);
}
class Derived extends Base {
  Derived(super.child);
}
''');

  Future<void> test_specs_data_methods_and_type_parameters() => check('''
class Child with ViewModel {}
class Page {
  final ViewModelSpec<Child> spec;
  final String id;
  Page(this.spec, this.id);
  void render(Child child) {}
}
class Holder<T extends ViewModel> {
  Holder(T value);
}
''');
}

@reflectiveTest
class IdentityCollisionTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_identity_collision';

  Future<void> test_varying_arguments_and_distinct_specs() => check('''
class Item with ViewModel {
  Item(String id);
}
class Counter with ViewModel {}
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
final nullKey = ViewModelSpec.arg<Item, String>(
  builder: Item.new, key: (_) => null);
final aSpec = ViewModelSpec(builder: Counter.new);
final bSpec = ViewModelSpec<Counter>(builder: () => Counter());
class Page with ViewModelStateMixin {
  Item get first => viewModelBinding.watch(itemSpec('a'));
  Item get second => [[viewModelBinding.watch(itemSpec('b'))]];
  Item get third => [[viewModelBinding.read(nullKey('c'))]];
  Counter get a => viewModelBinding.read(aSpec);
  Counter get b => [[readViewModel(factory: bSpec)]];
  List<Item> items(List<String> ids) =>
      ids.map((id) => [[viewModelBinding.watch(itemSpec(id))]]).toList();
}
class Parent with ViewModel {
  Item item(String id) => [[viewModelBinding.read(itemSpec(id))]];
}
void main() {
  final binding = ViewModelBinding();
  for (final id in ['a', 'b']) {
    [[binding.read(itemSpec(id))]];
  }
}
''');

  Future<void> test_keys_repeated_arguments_and_separate_bindings() => check('''
class Item with ViewModel {
  Item(String id);
}
final keyed = ViewModelSpec.arg<Item, String>(
  builder: Item.new, key: (id) => id);
final unkeyed = ViewModelSpec.arg<Item, String>(builder: Item.new);
class Page with ViewModelStateMixin {
  final String id = 'a';
  Item get a => viewModelBinding.watch(unkeyed(id));
  Item get b => viewModelBinding.read(unkeyed(id));
  Object build(Object context) => viewModelBinding.watch(unkeyed(id));
  List<Item> all(List<String> ids) =>
      [for (final id in ids) viewModelBinding.watch(keyed(id))];
}
class Other with ViewModelStateMixin {
  Item get item => viewModelBinding.watch(unkeyed('b'));
}
Item resolve(ViewModelBinding binding, ViewModelSpecWithArg<Item, String> spec,
    String id) => binding.read(spec(id));
''');

  Future<void> test_imported_specs() async {
    newFile('$testPackageLibPath/specs.dart', '''
import 'package:view_model/view_model.dart';
class Item with ViewModel {
  Item(String id);
}
final unkeyed = ViewModelSpec.arg<Item, String>(builder: Item.new);
final keyed = ViewModelSpec.arg<Item, String>(
  builder: Item.new, key: (id) => id);
''');
    await check('''
import 'specs.dart';
class Page with ViewModelStateMixin {
  Item get a => viewModelBinding.watch(unkeyed('a'));
  Item get b => [[viewModelBinding.watch(unkeyed('b'))]];
  Item get c => viewModelBinding.watch(keyed('c'));
}
''');
  }
}

@reflectiveTest
class SelectorWithWatchTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_selector_with_watch';

  Future<void> test_fix_uses_read_1() async {
    await checkFix(
      ViewModelRuleKind.selectorWithWatch,
      '''
class Counter extends StateViewModel<int> {}
final spec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  Object build() => StateViewModelValueWatcher(
    viewModel: [[viewModelBinding.watch(spec)]]);
}
''',
      '''
class Counter extends StateViewModel<int> {}
final spec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  Object build() => StateViewModelValueWatcher(
    viewModel: viewModelBinding.read(spec));
}
''',
    );
  }

  Future<void> test_fix_uses_read_2() async {
    await checkFix(
      ViewModelRuleKind.selectorWithWatch,
      '''
class Counter extends StateViewModel<int> {}
final spec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  Object build() => StateViewModelValueWatcher(
    viewModel: [[watchViewModel(factory: spec)]]);
}
''',
      '''
class Counter extends StateViewModel<int> {}
final spec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  Object build() => StateViewModelValueWatcher(
    viewModel: readViewModel(factory: spec));
}
''',
    );
  }

  Future<void> test_fix_skips_watched_getters() =>
      checkFix(ViewModelRuleKind.selectorWithWatch, '''
class Counter extends StateViewModel<int> {}
final spec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  Counter get watched => viewModelBinding.watch(spec);
  Object build() => StateViewModelValueWatcher(viewModel: [[watched]]);
}
''', null);

  Future<void> test_watched_view_models() => check('''
class Counter extends StateViewModel<int> {}
final spec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  Counter get watched => viewModelBinding.watch(spec);
  Counter get reader => viewModelBinding.read(spec);
  Object build(Object context) {
    final local = viewModelBinding.watch(spec);
    return [
      StateViewModelValueWatcher(viewModel: [[viewModelBinding.watch(spec)]]),
      StateViewModelValueWatcher(viewModel: [[watched]]),
      StateViewModelValueWatcher(viewModel: [[local]]),
      StateViewModelValueWatcher(viewModel: [[watchViewModel(factory: spec)]]),
      StateViewModelValueWatcher(viewModel: reader),
      StateViewModelValueWatcher(viewModel: viewModelBinding.read(spec)),
    ];
  }
}
''');
}

@reflectiveTest
class UndisposedBindingTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_undisposed_binding';

  Future<void> test_undisposed_bindings() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host {
  final binding = [[ViewModelBinding()]];
}
void main() {
  final local = [[ViewModelBinding()]];
  local.read(spec);
  [[ViewModelBinding()]].read(spec);
  [[ViewModelBinding()]].onUpdate;
  [[ViewModelBinding()]];
}
''');

  Future<void> test_disposed_and_transferred_bindings() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
void addTearDown(void Function() callback) {}
void setUp(void Function() callback) {}
void tearDown(void Function() callback) {}
void keep(ViewModelBinding binding) {}
class Host {
  final binding = ViewModelBinding();
  void dispose() => binding.dispose();
}
ViewModelBinding create() => ViewModelBinding();
void main() {
  late ViewModelBinding shared;
  setUp(() => shared = ViewModelBinding());
  tearDown(() => shared.dispose());
  final torn = ViewModelBinding();
  addTearDown(torn.dispose);
  final passed = ViewModelBinding();
  keep(passed);
  ViewModelBinding()..read(spec)..dispose();
  ViewModelBinding().dispose();
  addTearDown(ViewModelBinding().dispose);
  keep(ViewModelBinding());
}
''');

  Future<void> test_app_lifetime_bindings() => check('''
class Child with ViewModel {}
class Boot extends ViewModelBinding {}
final spec = ViewModelSpec(builder: Child.new);
final global = ViewModelBinding();
final boot = Boot();
late final ViewModelBinding assigned;
class Task {
  static final binding = ViewModelBinding();
  static Boot? boot;
}
void main() {
  assigned = ViewModelBinding();
  Task.boot = Boot();
  global.read(spec);
  Task.binding.read(spec);
}
''');
}

@reflectiveTest
class TemporarySpecTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_temporary_spec';

  // Else a project that turns view_model_spec_type_mismatch off still gets it.
  Future<void> test_leaves_a_widened_spec_to_its_own_rule() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final ViewModelSpec<Auth> shared = authSpec;
''');

  Future<void> test_temporary_specs() => check('''
class Child with ViewModel {}
class Item with ViewModel {
  Item(String id);
}
class ChildFactory extends ViewModelFactory<Child> {
  @override
  Child build() => Child();
}
final specs = <Object>[ [[ViewModelSpec(builder: Child.new)]] ];
ViewModelSpec<Child> make() => [[ViewModelSpec(builder: Child.new)]];
class Page with ViewModelStateMixin {
  final field = [[ViewModelSpec(builder: Child.new)]];
  ViewModelSpec<Child> create() {
    return [[ViewModelSpec(builder: Child.new)]];
  }
  Child get child =>
      viewModelBinding.watch([[ViewModelSpec(builder: Child.new)]]);
  Item get item => viewModelBinding.read(
      [[ViewModelSpec.arg<Item, String>(builder: Item.new)]]('a'));
  Child get compat =>
      watchViewModel(factory: [[ViewModelProvider(builder: Child.new)]]);
  Child get custom => viewModelBinding.read(ChildFactory());
  Object build(Object context) {
    final local = [[ViewModelSpec(builder: Child.new)]];
    viewModelBinding.listen(local, onChanged: () {});
    return ViewModelBuilder([[ViewModelSpec(builder: Child.new)]]);
  }
}
''');

  Future<void> test_fix_makes_instance_field_static_1() async {
    const source = '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  final field = [[ViewModelSpec(builder: Child.new)]];
}
''';
    await checkFix(ViewModelRuleKind.temporarySpec, source, '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  static final field = ViewModelSpec(builder: Child.new);
}
''');
  }

  Future<void> test_fix_makes_instance_field_static_2() async {
    const source = '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  final field = [[ViewModelSpec(builder: Child.new)]];
}
''';
    await checkFix(ViewModelRuleKind.temporarySpec, source, null, fix: 1);
  }

  Future<void> test_fix_makes_instance_field_static_3() async {
    await checkFix(ViewModelRuleKind.temporarySpec, '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  Child create() => Child();
  late final field = [[ViewModelSpec(builder: create)]];
}
''', null);
  }

  Future<void> test_fix_makes_a_field_static_that_its_class_uses() {
    String library(String field) =>
        '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  final int id;
  $field;
  Page(this.id);
  static Child create() => Child();
  Child get child => viewModelBinding.read(spec);
  int get hash => spec.hashCode;
  void init() => viewModelBinding.listen(spec, onChanged: () => print(spec));
}
class SubPage extends Page {
  SubPage() : super(1);
}
class Other {
  final Object spec;
  Other(this.spec);
}
class SubOther extends Other {
  SubOther() : super(1);
  @override
  Object get spec => super.spec;
}
Object read(Other other) => other.spec;
''';
    return checkFix(
      ViewModelRuleKind.temporarySpec,
      library('final spec = [[ViewModelSpec(builder: create)]]'),
      library('static final spec = ViewModelSpec(builder: create)'),
    );
  }

  // A static field is shared by all objects, and only its own class can use its
  // plain name. A field that refers to a top-level spec has no such limits.
  Future<void>
  test_fix_extracts_the_spec_of_a_field_that_cannot_be_static() async {
    await check('''
class Child with ViewModel {}
final otherSpec = ViewModelSpec(builder: Child.new);
class Read {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
Object read(Read page) => page.spec;
class ReadByThis {
  final spec = [[ViewModelSpec(builder: Child.new)]];
  Object get again => this.spec;
}
class ReadByOther {
  final spec = [[ViewModelSpec(builder: Child.new)]];
  bool isLike(ReadByOther other) => other.spec == spec;
}
class Matched {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
Object? match(Object page) => switch (page) {
  Matched(:final spec) => spec,
  _ => null,
};
class Assigned {
  ViewModelSpec<Child> spec = [[ViewModelSpec(builder: Child.new)]];
  void replace() => spec = otherSpec;
}
class SetByParameter {
  ViewModelSpec<Child> spec = [[ViewModelSpec(builder: Child.new)]];
  SetByParameter(this.spec);
}
class SetByInitializer {
  ViewModelSpec<Child> spec = [[ViewModelSpec(builder: Child.new)]];
  SetByInitializer() : spec = otherSpec;
}
class Base {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
class Derived extends Base {
  Object get again => spec;
}
mixin Mixed {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
class Mixing with Mixed {
  Object get again => spec;
}
class Extended {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
extension on Extended {
  Object get again => spec;
}
abstract class Template {
  ViewModelSpec<Child> get spec;
}
class Overriding extends Template {
  @override
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
class Overridden {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
class Special extends Overridden {
  @override
  final spec = otherSpec;
}
class OverriddenByMixin {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
mixin SpecialMixin on OverriddenByMixin {
  @override
  final spec = otherSpec;
}
class Several {
  final spec = [[ViewModelSpec(builder: Child.new)]], name = 'several';
}
''');
    const kind = ViewModelRuleKind.temporarySpec;
    expect(await applyFixes(kind, result), everyElement(isNull));
    for (final fixed in await applyFixes(kind, result, fix: 1)) {
      expect(fixed, contains(' spec = _childSpec'));
      await checkCompiles(fixed!);
    }
  }

  Future<void> test_fix_extracts_inline_specs_1() async {
    const source = '''
class Child with ViewModel {}
final _childSpec = Object();
class Page with ViewModelStateMixin {
  Child get child => viewModelBinding.watch([[ViewModelSpec(builder: Child.new)]]);
}
''';
    await checkFix(ViewModelRuleKind.temporarySpec, source, null);
  }

  Future<void> test_fix_extracts_inline_specs_2() async {
    const source = '''
class Child with ViewModel {}
final _childSpec = Object();
class Page with ViewModelStateMixin {
  Child get child => viewModelBinding.watch([[ViewModelSpec(builder: Child.new)]]);
}
''';
    await checkFix(ViewModelRuleKind.temporarySpec, source, '''
class Child with ViewModel {}
final _childSpec = Object();
class Page with ViewModelStateMixin {
  Child get child => viewModelBinding.watch(_childSpec2);
}

final ViewModelSpec<Child> _childSpec2 = ViewModelSpec(builder: Child.new);
''', fix: 1);
  }

  Future<void> test_fix_extracts_inline_specs_3() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Item with ViewModel {
  Item(String id);
}
class Page with ViewModelStateMixin {
  Item get item => viewModelBinding.read(
      [[ViewModelSpec.arg<Item, String>(builder: Item.new)]]('a'));
}
''',
      '''
class Item with ViewModel {
  Item(String id);
}
class Page with ViewModelStateMixin {
  Item get item => viewModelBinding.read(
      _itemSpec('a'));
}

final _itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
''',
      fix: 1,
    );
  }

  // The type parameter belongs to the function type.
  Future<void> test_fix_extracts_inline_specs_4() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
typedef Sort = void Function<T extends Comparable<T>>(T);
class Box<T> with ViewModel {}
Box<Sort> create() => Box();
class Page with ViewModelStateMixin {
  Box<Sort> get box => viewModelBinding.read([[ViewModelSpec(builder: create)]]);
}
''',
      '''
typedef Sort = void Function<T extends Comparable<T>>(T);
class Box<T> with ViewModel {}
Box<Sort> create() => Box();
class Page with ViewModelStateMixin {
  Box<Sort> get box => viewModelBinding.read(_boxSpec);
}

final ViewModelSpec<Box<Sort>> _boxSpec = ViewModelSpec(builder: create);
''',
      fix: 1,
    );
  }

  // In place, the call decides the type of the spec. The type is part of
  // instance identity, so the variable keeps it.
  Future<void> test_fix_extracts_inline_specs_5() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
abstract class Auth with ViewModel {}
class AuthImpl extends Auth {}
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read([[ViewModelSpec(builder: AuthImpl.new)]]);
}
''',
      '''
abstract class Auth with ViewModel {}
class AuthImpl extends Auth {}
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read(_authSpec);
}

final ViewModelSpec<Auth> _authSpec = ViewModelSpec(builder: AuthImpl.new);
''',
      fix: 1,
    );
  }

  // Alone, `Box.new` builds a `Box<dynamic>`.
  Future<void> test_fix_extracts_inline_specs_6() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Box<T> with ViewModel {}
class Page with ViewModelStateMixin {
  Box<int> get box => viewModelBinding.read([[ViewModelSpec(builder: Box.new)]]);
}
''',
      '''
class Box<T> with ViewModel {}
class Page with ViewModelStateMixin {
  Box<int> get box => viewModelBinding.read(_boxSpec);
}

final ViewModelSpec<Box<int>> _boxSpec = ViewModelSpec(builder: Box.new);
''',
      fix: 1,
    );
  }

  // Alone, the type of `room` is missing too.
  Future<void> test_fix_extracts_inline_specs_7() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Auth with ViewModel {}
class AuthImpl extends Auth {
  AuthImpl(int room);
}
void show(ViewModelSpecWithArg<Auth, int> spec) {}
void init() => show([[ViewModelSpec.arg(builder: (room) => AuthImpl(room))]]);
''',
      '''
class Auth with ViewModel {}
class AuthImpl extends Auth {
  AuthImpl(int room);
}
void show(ViewModelSpecWithArg<Auth, int> spec) {}
void init() => show(_authSpec);

final ViewModelSpecWithArg<Auth, int> _authSpec = ViewModelSpec.arg(builder: (room) => AuthImpl(room));
''',
      fix: 1,
    );
  }

  // An argument that is evaluated once must not differ from call to call.
  Future<void> test_fix_extracts_specs_with_stable_arguments() async {
    await check('''
enum Tab { home }
const homeKey = 'home';
final token = Object();
class Keys {
  static const home = 'home';
  static final token = Object();
}
class Session {
  static String userId = '';
}
class User with ViewModel {
  User([Object? id]);
  void load() {}
}
User create() => User();
void show(ViewModelBinding binding) {
  binding.read([[ViewModelSpec(builder: User.new, key: 'home', tag: 1)]]);
  binding.read([[ViewModelSpec(builder: create, key: Tab.home)]]);
  binding.read([[ViewModelSpec(builder: User.new, key: homeKey)]]);
  binding.read([[ViewModelSpec(builder: User.new, key: Keys.home)]]);
  binding.read([[ViewModelSpec(builder: User.new, key: token)]]);
  binding.read([[ViewModelSpec(builder: User.new, key: Keys.token)]]);
  binding.read([[ViewModelSpec(builder: User.new, key: ('user', 1))]]);
  binding.read([[ViewModelSpec(builder: () => User(Session.userId))]]);
  binding.read([[ViewModelSpec(builder: () => User()..load())]]);
  binding.read([[ViewModelSpec.arg(builder: User.new, key: (id) => id)]](1));
}
''');
    const kind = ViewModelRuleKind.temporarySpec;
    final fixed = await applyFixes(kind, result, fix: 1);
    for (final (index, content) in fixed.indexed) {
      final offset = result.diagnostics[index].offset;
      final end = offset + result.diagnostics[index].length;
      final spec = result.content.substring(offset, end);
      expect(content, endsWith(' _userSpec = $spec;\n'));
      await checkCompiles(content!);
    }
  }

  Future<void> test_fix_leaves_specs_that_depend_on_their_place() async {
    await check('''
class Session {
  static String userId = '';
  static String get name => userId;
  static Object token() => Object();
}
class User with ViewModel {
  final id = Object();
  User([Object? id]);
}
class Box<T> with ViewModel {}
User Function() factory = User.new;
User me = User();
class Page<T> with ViewModelStateMixin {
  bool created = false;
  int count = 0;
  final ViewModelSpec<Box<T>> box = [[ViewModelSpec(builder: () => Box())]];
  final spec = [[ViewModelSpec(builder: User.new, key: Session.userId)]];
  void show(String? name, String title) {
    viewModelBinding
      ..read([[ViewModelSpec(builder: User.new, key: Session.userId)]])
      ..read([[ViewModelSpec(builder: User.new, key: Session.name)]])
      ..read([[ViewModelSpec(builder: User.new, key: Session.token())]])
      ..read([[ViewModelSpec(builder: User.new, key: Object())]])
      ..read([[ViewModelSpec(builder: User.new, key: me.id)]])
      ..read([[ViewModelSpec(builder: User.new, key: ('u', Session.userId))]])
      ..read([[ViewModelSpec(builder: User.new, tag: 'u\${Session.userId}')]])
      ..read([[ViewModelSpec(builder: factory)]])
      ..read([[ViewModelSpec(builder: () => User(created = true))]])
      ..read([[ViewModelSpec(builder: () => User(count++))]])
      ..read([[ViewModelSpec(builder: () => User(--count))]])
      ..read([[ViewModelSpec(builder: () => User(title.length))]])
      ..read([[ViewModelSpec(builder: () => User(title.toUpperCase()))]])
      ..read([[ViewModelSpec(builder: () => User(name?.length))]]);
  }
}
extension on ViewModelBinding {
  User create() => User();
  User get user => read([[ViewModelSpec(builder: () => create())]]);
}
''');
    const kind = ViewModelRuleKind.temporarySpec;
    expect(await applyFixes(kind, result), everyElement(isNull));
    expect(await applyFixes(kind, result, fix: 1), everyElement(isNull));
  }

  // `writeType` writes another type for these.
  Future<void> test_fix_does_not_extract_a_type_that_it_would_change() async {
    final fixed = await extractBoxes(const [
      '(String, List<String>)',
      '(int, Map<int, List<int?>>)',
      '({int id, List<int> ids})',
      '((bool, String), List<String>)',
      '(void Function(), List<void Function()>)',
      'void Function(dynamic)',
      'void Function(int, [dynamic])',
      'void Function({dynamic value})',
      'void Function((dynamic, int))',
      'List<(Map<int, List<(int,)>>,)>',
      'List<Map<int, List<void Function()>> Function()>',
    ]);
    expect(fixed, everyElement(isNull));
  }

  Future<void> test_fix_extracts_specs_with_composed_types() async {
    const types = [
      '(String, String)',
      '(List<int>, Map<int, String>)',
      '(int, {String? name})',
      '(dynamic, int)',
      'Map<String, List<String>>',
      'List<List<int>>',
      'List<Map<String, dynamic>>?',
      'void Function(Map<String, dynamic>)',
      'void Function(Function(int))',
      'dynamic Function(int, {required String name})',
      'Future<void> Function([List<int>?])',
      'T Function<T extends Object>(T)',
      'List<(List<(int,)>,)>',
      'void Function(Callback)',
      '(String, Row)',
    ];
    final fixed = await extractBoxes(types);
    for (final (index, type) in types.indexed) {
      expect(
        fixed[index],
        contains('final ViewModelSpec<Box<$type>> _boxSpec'),
      );
      await checkCompiles(fixed[index]!);
    }
  }

  /// Extracts a spec for a `Box` of each of [types].
  Future<List<String?>> extractBoxes(List<String> types) async {
    await check('''
typedef Callback = void Function(dynamic);
typedef Row = (String, List<String>);
class Box<T> with ViewModel {}
${[for (final (index, type) in types.indexed) 'Box<$type> create$index() => Box();'].join('\n')}
void show(ViewModelBinding binding) {
${[for (final index in types.indexed.map((it) => it.$1)) '  final box$index = binding.read([[ViewModelSpec(builder: create$index)]]);\n  print(box$index);'].join('\n')}
}
''');
    return applyFixes(ViewModelRuleKind.temporarySpec, result, fix: 1);
  }

  // A written type stays as it is, even if the fix could not write it.
  Future<void> test_fix_extracts_a_spec_with_a_written_type() => checkFix(
    ViewModelRuleKind.temporarySpec,
    '''
class Box<T> with ViewModel {}
void show(ViewModelBinding binding) =>
  binding.read([[ViewModelSpec<Box<(int, List<int>)>>(builder: Box.new)]]);
''',
    '''
class Box<T> with ViewModel {}
void show(ViewModelBinding binding) =>
  binding.read(_boxSpec);

final _boxSpec = ViewModelSpec<Box<(int, List<int>)>>(builder: Box.new);
''',
    fix: 1,
  );

  Future<void> test_fix_does_not_extract_a_name_of_two_imports() =>
      checkName("import 'auth.dart'; import 'other.dart';", null);

  Future<void> test_fix_does_not_extract_a_name_that_the_file_declares() =>
      checkName("import 'auth.dart'; class Auth {}", null);

  Future<void> test_fix_does_not_extract_a_hidden_name() =>
      checkName("import 'auth.dart' hide Auth; import 'other.dart';", null);

  Future<void> test_fix_does_not_extract_an_alias_of_two_imports() => checkName(
    "import 'auth.dart'; import 'other.dart' hide Auth;",
    null,
    create: 'createBox',
  );

  Future<void> test_fix_does_not_extract_a_deferred_type() => checkName(
    "import 'auth.dart' deferred as auth;",
    null,
    create: '() => auth.Auth()',
  );

  Future<void> test_fix_does_not_import_the_sources_of_a_package() =>
      checkName("import 'package:other/other.dart';", null);

  Future<void> test_fix_does_not_import_the_sources_of_the_sdk() =>
      checkName("import 'auth.dart';", null, create: 'createName');

  Future<void> test_fix_imports_a_library_of_the_sdk() => checkName(
    "import 'auth.dart';",
    'ViewModelSpec<Box<Completer<int>>> _boxSpec',
    create: 'createCompleter',
  );

  Future<void> test_fix_writes_out_a_private_alias() => checkName(
    "import 'auth.dart';",
    'ViewModelSpec<Box<(int, int)>> _boxSpec',
    create: 'createPair',
  );

  Future<void> test_fix_extracts_a_type_with_a_prefix() => checkName(
    "import 'auth.dart' as auth; import 'other.dart';",
    'ViewModelSpec<auth.Auth> _authSpec',
    create: 'auth.create',
  );

  Future<void> test_fix_imports_an_extracted_type() =>
      checkName("import 'create.dart';", 'ViewModelSpec<Auth> _authSpec');

  // `Match` would no longer be the one of `dart:core`.
  Future<void> test_fix_does_not_import_a_name_that_has_a_meaning() =>
      checkName("import 'create.dart';", null, create: 'createMatch');

  Future<void> test_fix_imports_a_name_that_the_file_declares() => checkName(
    "import 'create.dart'; class Match {}",
    'ViewModelSpec<MatchViewModel> _matchViewModelSpec',
    create: 'createMatch',
  );

  /// Extracts a spec of [create] in a file that starts with [imports], and
  /// expects a variable that is [declared] with a type and a name.
  Future<void> checkName(
    String imports,
    String? declared, {
    String create = 'create',
  }) async {
    newFile('$testPackageLibPath/auth.dart', '''
import 'dart:_internal' show ExternalName;
import 'dart:async';
import 'package:view_model/view_model.dart';
class Auth with ViewModel {}
class Box<T> with ViewModel {}
typedef Row = (int, int);
typedef _Pair = (int, int);
Auth create() => Auth();
Box<Row> createBox() => Box();
Box<_Pair> createPair() => Box();
Box<Completer<int>> createCompleter() => Box();
Box<ExternalName> createName() => Box();
''');
    newFile('$testPackageLibPath/other.dart', 'class Auth {} class Row {}');
    newFile('$testPackageLibPath/create.dart', '''
import 'src/auth.dart';
import 'src/match.dart';
Auth create() => Auth();
MatchViewModel createMatch() => MatchViewModel();
''');
    newFile('$testPackageLibPath/src/auth.dart', '''
import 'package:view_model/view_model.dart';
class Auth with ViewModel {}
''');
    newFile('$testPackageLibPath/src/match.dart', '''
import 'package:view_model/view_model.dart';
export 'package:view_model/view_model.dart' show ViewModel;
class Match {}
class MatchViewModel with ViewModel {}
''');
    newFile(testFile.path, '''
import 'package:view_model/view_model.dart';
$imports
void show(ViewModelBinding binding) {
  final it = binding.read(ViewModelSpec(builder: $create));
  print(it);
}
''');
    final fixed = await applyFix(
      ViewModelRuleKind.temporarySpec,
      await resolveFile(testFile.path),
      fix: 1,
    );
    if (declared == null) {
      expect(fixed, isNull);
    } else {
      expect(fixed, contains('final $declared = ViewModelSpec('));
      await checkCompiles(fixed!);
    }
  }

  // Dart infers `Never` here.
  Future<void> test_fix_extracts_a_spec_for_a_plain_interface() =>
      checkUntyped('Api');

  // Dart infers `ViewModel` here, which throws.
  Future<void> test_fix_extracts_a_spec_for_an_object() =>
      checkUntyped('Object');

  /// Expects a variable without the type that a getter of type [receiver] gives
  /// its spec. The next fix can then write `AuthImpl` at the call.
  Future<void> checkUntyped(String receiver) async {
    newFile(testFile.path, '''
import 'package:view_model/view_model.dart';
abstract interface class Api {}
class AuthImpl with ViewModel implements Api {}
class Page with ViewModelStateMixin {
  $receiver get api => viewModelBinding.read(ViewModelSpec(builder: AuthImpl.new));
}
''');
    expect(
      await applyFix(
        ViewModelRuleKind.temporarySpec,
        await resolveFile(testFile.path),
        fix: 1,
      ),
      endsWith(
        'final _viewModelSpec = ViewModelSpec(builder: AuthImpl.new);\n',
      ),
    );
  }

  Future<void> test_fix_extracts_a_spec_of_a_private_type() => checkFix(
    ViewModelRuleKind.temporarySpec,
    '''
class _Cart with ViewModel {}
class Page with ViewModelStateMixin {
  _Cart get cart => viewModelBinding.read([[ViewModelSpec(builder: _Cart.new)]]);
}
''',
    '''
class _Cart with ViewModel {}
class Page with ViewModelStateMixin {
  _Cart get cart => viewModelBinding.read(_cartSpec);
}

final ViewModelSpec<_Cart> _cartSpec = ViewModelSpec(builder: _Cart.new);
''',
    fix: 1,
  );

  Future<void> test_fix_does_not_extract_a_private_type() async {
    newFile('$testPackageLibPath/auth.dart', '''
import 'package:view_model/view_model.dart';
abstract class _Auth with ViewModel {}
class AuthImpl extends _Auth {}
void use(_Auth auth) {}
''');
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
import 'auth.dart';
class Page with ViewModelStateMixin {
  void init() => use(viewModelBinding.read([[ViewModelSpec(builder: AuthImpl.new)]]));
}
''',
      null,
      fix: 1,
    );
  }

  // Written now, the type would be wrong once `Missing` is resolved.
  Future<void> test_fix_does_not_extract_an_unresolved_type() async {
    newFile(testFile.path, '''
import 'package:view_model/view_model.dart';
class Box<T> with ViewModel {}
class Page with ViewModelStateMixin {
  Box<Missing> get box => viewModelBinding.read(ViewModelSpec(builder: Box.new));
}
''');
    expect(
      await applyFix(
        ViewModelRuleKind.temporarySpec,
        await resolveFile(testFile.path),
        fix: 1,
      ),
      isNull,
    );
  }

  Future<void> test_fix_does_not_extract_captured_scope_1() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Child with ViewModel {}
ViewModelSpec<Child> make(Object key) =>
    [[ViewModelSpec(builder: Child.new, key: key)]];
''',
      null,
      fix: 1,
    );
  }

  Future<void> test_fix_does_not_extract_captured_scope_2() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  Child create() => Child();
  Child get child => viewModelBinding.read([[ViewModelSpec(builder: create)]]);
}
''',
      null,
      fix: 1,
    );
  }

  Future<void> test_fix_does_not_extract_captured_scope_3() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Box<T> with ViewModel {}
class Page with ViewModelStateMixin {
  Box<T> box<T>() => viewModelBinding.read([[ViewModelSpec<Box<T>>(builder: Box<T>.new)]]);
}
''',
      null,
      fix: 1,
    );
  }

  Future<void> test_fix_does_not_extract_captured_scope_4() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Box<T> with ViewModel {}
class Page with ViewModelStateMixin {
  Box<T> box<T>() => viewModelBinding.read([[ViewModelSpec(builder: Box.new)]]);
}
''',
      null,
      fix: 1,
    );
  }

  Future<void> test_fix_does_not_extract_captured_scope_5() async {
    await checkFix(
      ViewModelRuleKind.temporarySpec,
      '''
class Box<T> with ViewModel {}
class Page with ViewModelStateMixin {
  Box<S Function<S extends T>()> box<T>() =>
      viewModelBinding.read([[ViewModelSpec(builder: Box.new)]]);
}
''',
      null,
      fix: 1,
    );
  }

  Future<void> test_global_static_generic_and_proxy_specs() => check('''
class Child with ViewModel {}
class Box<T> with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
late final lateSpec = ViewModelSpec(builder: Child.new);
final argSpec = ViewModelSpec.arg<Child, int>(builder: (_) => Child());
final provider = ViewModelProvider(builder: Child.new);
class ChildFactory extends ViewModelFactory<Child> {
  @override
  Child build() => Child();
}
final childFactory = ChildFactory();
ViewModelSpec<Box<T>> boxSpec<T>() {
  return ViewModelSpec<Box<T>>(builder: () => Box<T>());
}
ViewModelSpec<Box<T>> shortBoxSpec<T>() =>
    ViewModelSpec<Box<T>>(builder: () => Box<T>());
class Specs {
  static final child = ViewModelSpec(builder: Child.new);
  static ViewModelSpec<Box<T>> box<T>() =>
      ViewModelSpec<Box<T>>(builder: () => Box<T>());
}
void main() {
  spec.setProxy(ViewModelSpec(builder: Child.new));
  ViewModelBinding().read(spec);
}
''');
}

@reflectiveTest
class SpecTypeMismatchTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_spec_type_mismatch';

  Future<void> test_receiver_type_replaces_the_spec_type() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
class Counter extends StateViewModel<int> {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final counterSpec = ViewModelSpec(builder: Counter.new);
final roomSpec = ViewModelSpec.arg<AuthImpl, int>(builder: (_) => AuthImpl());
void use(Auth auth) {}
class Page with ViewModelStateMixin {
  Auth get auth => [[viewModelBinding.read(authSpec)]];
  Auth? get nullable => [[viewModelBinding.watch(authSpec)]];
  Auth get room => [[viewModelBinding.watch(roomSpec(1))]];
  Auth get host => [[watchViewModel(factory: authSpec)]];
  ViewModel get any => [[readViewModel(factory: authSpec)]];
  Future<Auth> later() async => [[viewModelBinding.read(authSpec)]];
  Object watcher() => StateViewModelValueWatcher<int>(
      viewModel: [[viewModelBinding.read(counterSpec)]]);
  void init() {
    use([[viewModelBinding.read(authSpec)]]);
  }
}
''');

  Future<void> test_written_type_differs_from_the_spec_type() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  void init() {
    [[viewModelBinding.read<Auth>(authSpec)]];
    [[viewModelBinding.listen<Auth>(authSpec, onChanged: () {})]];
    [[listenViewModel<Auth>(factory: authSpec, onChanged: () {})]];
  }
  Object build() => [[ViewModelBuilder<Auth>(authSpec)]];
}
''');

  // An application class may take any type argument next to a spec.
  Future<void> test_other_framework_classes_are_no_specs() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
ViewModelBuilder<Auth> build() => ViewModelBuilder<AuthImpl>(authSpec);
''');

  Future<void> test_other_generic_constructors_resolve_nothing() => check('''
class Auth with ViewModel {}
class Section<T> {
  Section(ViewModelSpec<Auth> spec, {T? title});
}
final authSpec = ViewModelSpec(builder: Auth.new);
final section = Section<String>(authSpec, title: 'Account');
''');

  Future<void> test_state_listeners() => check('''
abstract class Session extends StateViewModel<int> {}
class SessionImpl extends Session {}
final sessionSpec = ViewModelSpec(builder: SessionImpl.new);
class Page with ViewModelStateMixin {
  void init() {
    [[viewModelBinding.listenState<Session, int>(sessionSpec,
        onChanged: (_, __) {})]];
    [[viewModelBinding.listenStateSelect<Session, int, bool>(sessionSpec,
        selector: (state) => state > 0, onChanged: (_, __) {})]];
    [[listenViewModelState<Session, int>(factory: sessionSpec,
        onChanged: (_, __) {})]];
    [[listenViewModelStateSelect<Session, int, bool>(factory: sessionSpec,
        selector: (state) => state > 0, onChanged: (_, __) {})]];
    viewModelBinding.listenState(sessionSpec, onChanged: (_, __) {});
    listenViewModelState(factory: sessionSpec, onChanged: (_, __) {});
  }
}
''');

  Future<void> test_call_message() async {
    await check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Auth get auth => [[viewModelBinding.read(authSpec)]];
}
''');
    final diagnostic = result.diagnostics.single;
    expect(diagnostic.message, contains("This call resolves 'Auth'"));
    expect(diagnostic.message, contains("the spec declares 'AuthImpl'"));
    expect(diagnostic.correctionMessage, contains("'<AuthImpl>'"));
    // The type can be private to the library of the spec.
    expect(diagnostic.correctionMessage, contains('declare the spec as'));
  }

  Future<void> test_spec_after_a_named_argument() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  void init() {
    [[viewModelBinding.listen<Auth>(onChanged: () {}, authSpec)]];
    viewModelBinding.listen<AuthImpl>(onChanged: () {}, authSpec);
  }
  Object build() => [[ViewModelBuilder<Auth>(key: 1, authSpec)]];
}
''');

  Future<void> test_branches_with_different_types() => check('''
class Auth with ViewModel {}
class OAuth extends Auth {}
class GoogleAuth extends OAuth {}
class AppleAuth extends OAuth {}
final googleSpec = ViewModelSpec(builder: GoogleAuth.new);
final workSpec = ViewModelSpec(builder: GoogleAuth.new, key: 'work');
final appleSpec = ViewModelSpec(builder: AppleAuth.new);
final sharedSpec = ViewModelSpec<Auth>(builder: GoogleAuth.new);
class Page with ViewModelStateMixin {
  // No spec declares OAuth, the common type of the two.
  Auth pick(bool google) =>
      viewModelBinding.read(google ? [[googleSpec]] : [[appleSpec]]);
  Auth mixed(bool google) =>
      viewModelBinding.read(google ? [[googleSpec]] : sharedSpec);
  // Resolving ViewModel throws, whichever branch is taken.
  ViewModel any(bool google) =>
      [[viewModelBinding.read(google ? googleSpec : appleSpec)]];
  Auth same(bool work) =>
      [[viewModelBinding.read(work ? workSpec : googleSpec)]];
  Auth checked(bool google) =>
      [[viewModelBinding.read(google ? googleSpec : throw 0)]];
}
''');

  Future<void> test_matching_types() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
class Counter extends StateViewModel<int> {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final sharedSpec = ViewModelSpec<Auth>(builder: AuthImpl.new);
final counterSpec = ViewModelSpec(builder: Counter.new);
class Unrelated {
  T read<T extends Auth>(ViewModelSpec<AuthImpl> spec) => throw 0;
}
abstract class Base<VM extends Auth> with ViewModelStateMixin {
  ViewModelFactory<VM> get spec;
  VM get viewModel => viewModelBinding.watch(spec);
  T resolve<T extends ViewModel>(ViewModelFactory<T> spec) =>
      viewModelBinding.read(spec);
}
class Page with ViewModelStateMixin {
  AuthImpl get exact => viewModelBinding.read(authSpec);
  Auth get written => viewModelBinding.read<AuthImpl>(authSpec);
  Auth get shared => viewModelBinding.read(sharedSpec);
  Auth get unrelated => Unrelated().read(authSpec);
  Object watcher() => StateViewModelValueWatcher(
      viewModel: viewModelBinding.read(counterSpec));
  void init() {
    final auth = viewModelBinding.read(authSpec);
    auth.listen(onChanged: () {});
    viewModelBinding.listen(authSpec, onChanged: () {});
  }
  Object build() => ViewModelBuilder(authSpec);
}
''');

  Future<void> test_inherited_factory_type() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
class AuthFactory extends ViewModelFactory<AuthImpl> {
  @override
  AuthImpl build() => AuthImpl();
}
// Other calls can construct an equal factory.
class OtherFactory extends AuthFactory {}
final ViewModelFactory<Auth> wide = [[AuthFactory()]];
final ViewModelFactory<Auth> other = [[OtherFactory()]];
class Page with ViewModelStateMixin {
  Auth get auth => [[viewModelBinding.read(AuthFactory())]];
}
''');

  Future<void> test_spec_widened_by_a_variable() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final roomSpec = ViewModelSpec.arg<AuthImpl, int>(builder: (_) => AuthImpl());
final ViewModelFactory<Auth> topLevel = [[authSpec]];
abstract class Base {
  ViewModelFactory<Auth> get inherited;
}
class Cell extends Base {
  static final ViewModelSpec<Auth> shared = [[authSpec]];
  @override
  final inherited = [[authSpec]];
  final ViewModelFactory<Auth> spec;
  ViewModelFactory<Auth>? other;
  Cell({ViewModelFactory<Auth>? spec}) : spec = spec ?? [[authSpec]];
  void init(Map<int, ViewModelFactory<Auth>> specs) {
    other = [[authSpec]];
    other ??= ([[authSpec]]);
    specs[1] = [[authSpec]];
    ViewModelFactory<Auth> local = [[roomSpec(1)]];
    final ViewModelSpecWithArg<Auth, int> rooms = [[roomSpec]];
  }
}
''');

  Future<void> test_spec_widened_by_an_argument() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Cell {
  Cell(this.spec, {this.other});
  final ViewModelFactory<Auth> spec;
  final ViewModelFactory<Auth>? other;
}
class AuthCell extends Cell {
  AuthCell() : super([[authSpec]]);
  AuthCell.other(super.spec) : super(other: [[authSpec]]);
}
class AuthBuilder extends ViewModelBuilder<Auth> {
  AuthBuilder() : super([[authSpec]]);
}
void show(ViewModelFactory<Auth> spec) {}
class Page with ViewModelStateMixin {
  T vm<T extends ViewModel>(ViewModelFactory<T> spec) =>
      viewModelBinding.watch(spec);
  Auth get wrapped => vm([[authSpec]]);
  Auth get written => vm<Auth>([[authSpec]]);
  Object build() => Cell([[authSpec]], other: [[authSpec]]);
  void init() {
    show([[authSpec]]);
    AuthCell.other([[authSpec]]);
  }
}
''');

  Future<void> test_spec_widened_by_a_cast_branch_or_return() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final sharedSpec = ViewModelSpec<Auth>(builder: AuthImpl.new);
ViewModelFactory<Auth> function(int kind) => switch (kind) {
  0 => [[authSpec]],
  1 => sharedSpec,
  _ => kind.isOdd ? sharedSpec : [[authSpec]],
};
class Page with ViewModelStateMixin {
  bool flag = true;
  ViewModelFactory<Auth>? spec;
  ViewModelFactory<Auth> get getter => [[authSpec]];
  ViewModelFactory<Auth> method() {
    if (flag) return sharedSpec;
    return [[authSpec]];
  }
  Auth get cast =>
      viewModelBinding.read([[authSpec]] as ViewModelFactory<Auth>);
  Auth get branch => viewModelBinding.read(flag ? [[authSpec]] : sharedSpec);
  Auth get other => viewModelBinding.read(flag ? sharedSpec : [[authSpec]]);
  Auth get fallback => viewModelBinding.watch(spec ?? [[authSpec]]);
  ViewModelFactory<AuthImpl>? own;
  Auth get first => viewModelBinding.watch([[own]] ?? sharedSpec);
  Auth nested(bool a, bool b) => viewModelBinding.watch(spec ??
      [[own]] ??
      (a ? [[own]] ?? sharedSpec : (b ? sharedSpec : [[authSpec]])));
  Object build() => ViewModelBuilder(spec ?? [[authSpec]]);
}
''');

  Future<void> test_spec_widened_by_a_future() => check('''
import 'dart:async';
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
Future<ViewModelFactory<Auth>> arrow() async => [[authSpec]];
Future<ViewModelFactory<Auth>> block() async {
  return [[authSpec]];
}
FutureOr<ViewModelFactory<Auth>> either() => [[authSpec]];
Future<ViewModelFactory<AuthImpl>> kept() async => authSpec;
''');

  // The error is in the file of the specs. The calls are correct.
  Future<void> test_spec_of_an_unresolved_type() async {
    newFile('$testPackageLibPath/paged.dart', '''
import 'package:view_model/view_model.dart';
class Row {}
class Paged<T> with ViewModel {}
''');
    newFile('$testPackageLibPath/specs.dart', '''
import 'package:view_model/view_model.dart';
import 'paged.dart' hide Row;
final renamedSpec = ViewModelSpec<Renamed>(builder: Renamed.new);
final rowSpec = ViewModelSpec<Paged<Row>>(builder: Paged.new);
final rowsSpec = ViewModelSpec<Paged<List<Row>>>(builder: Paged.new);
final onRowSpec = ViewModelSpec<Paged<void Function(Row)>>(
    builder: Paged.new);
final newRowSpec = ViewModelSpec<Paged<Row Function()>>(builder: Paged.new);
final pairSpec = ViewModelSpec<Paged<(int, Row)>>(builder: Paged.new);
final namedSpec = ViewModelSpec<Paged<({Row row})>>(builder: Paged.new);
final boundSpec = ViewModelSpec<Paged<void Function<T extends Row>(T)>>(
    builder: Paged.new);
''');
    await check('''
import 'paged.dart';
import 'specs.dart';
class Auth with ViewModel {}
final ViewModelFactory<Auth> spec = renamedSpec;
final ViewModelFactory<Paged<Row>> handedOn = rowSpec;
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read(renamedSpec);
  Paged<Row> get row => viewModelBinding.read(rowSpec);
  Paged<List<Row>> get rows => viewModelBinding.read(rowsSpec);
  Paged<void Function(Row)> get onRow => viewModelBinding.read(onRowSpec);
  Paged<Row Function()> get newRow => viewModelBinding.read(newRowSpec);
  Paged<(int, Row)> get pair => viewModelBinding.read(pairSpec);
  Paged<({Row row})> get named => viewModelBinding.read(namedSpec);
  Paged<void Function<T extends Row>(T)> get bound =>
      viewModelBinding.read(boundSpec);
  Object build() => ViewModelBuilder<Paged<Row>>(rowSpec);
}
''');
  }

  // Writing the type of the other branch would break the call once the type is
  // resolved again.
  Future<void> test_branch_of_an_unresolved_type() async {
    newFile('$testPackageLibPath/auth.dart', '''
import 'package:view_model/view_model.dart';
class Auth with ViewModel {}
class AuthImpl extends Auth {}
''');
    newFile('$testPackageLibPath/specs.dart', '''
import 'package:view_model/view_model.dart';
import 'auth.dart';
final renamedSpec = ViewModelSpec<Renamed>(builder: Renamed.new);
final authSpec = ViewModelSpec(builder: AuthImpl.new);
''');
    await check('''
import 'auth.dart';
import 'specs.dart';
class Page with ViewModelStateMixin {
  Auth pick(bool flag) =>
      viewModelBinding.read(flag ? renamedSpec : [[authSpec]]);
}
''');
  }

  /// Expects [reported] diagnostics of this rule next to the [error] that Dart
  /// reports in [source].
  Future<void> checkErrors(
    String error,
    String source, {
    int reported = 0,
  }) async {
    newFile(
      testFile.path,
      "import 'package:view_model/view_model.dart';\n$source",
    );
    final names = [
      for (final diagnostic in (await resolveFile(testFile.path)).diagnostics)
        diagnostic.diagnosticCode.lowerCaseName,
    ];
    expect(names, contains(error));
    expect(names.where((name) => name == analysisRule), hasLength(reported));
  }

  Future<void> test_receiver_of_an_unresolved_type() =>
      checkErrors('undefined_class', '''
class AuthImpl with ViewModel {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Missing get getter => viewModelBinding.read(authSpec);
  Future<Missing> method() async {
    return viewModelBinding.read(authSpec);
  }
  late final Missing field = viewModelBinding.read(authSpec);
  final Missing initialized;
  Page(ViewModelBinding binding) : initialized = binding.read(authSpec);
  Object operator [](Missing auth) => auth;
  void take(Missing auth) {}
  void takeNamed({Missing? auth}) {}
  void init() {
    Missing local;
    local = viewModelBinding.read(authSpec);
    take(viewModelBinding.read(authSpec));
    takeNamed(auth: viewModelBinding.read(authSpec));
    this[viewModelBinding.read(authSpec)];
  }
  ViewModelBuilder<Missing> build() => ViewModelBuilder(authSpec);
}
Missing function(Page page) => page.viewModelBinding.read(authSpec);
''');

  // The type of the receiver counts, not that of the function around it.
  Future<void> test_receiver_in_an_unresolved_function() =>
      checkErrors('undefined_class', '''
class AuthImpl with ViewModel {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  void take(Object auth) {}
  void takeNamed({Object? auth}) {}
  Missing function() {
    final Object local = viewModelBinding.read(authSpec);
    final List<Object> all = [viewModelBinding.read(authSpec)];
    take(viewModelBinding.read(authSpec));
    takeNamed(auth: viewModelBinding.read(authSpec));
  }
}
''', reported: 4);

  // Dart rejects these calls, but they compile with the type of the spec. For
  // a plain interface it infers `Never`.
  Future<void> test_calls_that_do_not_compile() =>
      checkErrors('argument_type_not_assignable', '''
abstract interface class Api {}
class AuthImpl with ViewModel implements Api {}
class Other with ViewModel {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Scope {
  Scope({Api? api, List<Api>? apis});
}
class Page with ViewModelStateMixin {
  Api get getter => viewModelBinding.read(authSpec);
  Scope build() => Scope(
    api: viewModelBinding.read(authSpec),
    apis: [viewModelBinding.read(authSpec)],
  );
  Object written() => viewModelBinding.read<Other>(authSpec);
}
''', reported: 4);

  Future<void> test_call_with_too_many_type_arguments() =>
      checkErrors('wrong_number_of_type_arguments', '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
Object build() => ViewModelBuilder<Auth, int>(authSpec);
''');

  // An extension type is its representation type at run time.
  Future<void> test_extension_type() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
extension type Handle(AuthImpl auth) implements AuthImpl {}
extension type Inner(AuthImpl auth) implements Handle {}
final handleSpec = ViewModelSpec<Handle>(builder: () => Handle(AuthImpl()));
final innerSpec = ViewModelSpec<Inner>(builder: () => Inner(AuthImpl()));
final ViewModelFactory<AuthImpl> erased = handleSpec;
final ViewModelFactory<Auth> wide = [[handleSpec]];
class Page with ViewModelStateMixin {
  AuthImpl get same => viewModelBinding.read(handleSpec);
  Handle get outer => viewModelBinding.read(innerSpec);
  Auth get auth => [[viewModelBinding.read(handleSpec)]];
}
''');

  // Erasing this type would change it for the whole analysis.
  Future<void> test_extension_type_in_the_bound_of_a_function() async {
    const type = 'Paged<void Function<K extends Id, V extends Map<K, int>>(V)>';
    newFile('$testPackageLibPath/paged.dart', '''
import 'package:view_model/view_model.dart';
extension type Id(int value) {}
class Paged<T> with ViewModel {}
final pagedSpec = ViewModelSpec<$type>(builder: Paged.new);
''');
    await check('''
import 'paged.dart';
class Page with ViewModelStateMixin {
  ViewModel get other => [[viewModelBinding.read(pagedSpec)]];
  $type get first => viewModelBinding.read(pagedSpec);
  $type get second => viewModelBinding.read(pagedSpec);
}
''');
  }

  Future<void> test_raw_factory_declares_no_type() =>
      checkErrors('argument_type_not_assignable', '''
class Auth with ViewModel {}
final ViewModelFactory raw = ViewModelSpec(builder: Auth.new);
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read(raw);
}
''');

  Future<void> test_spec_of_a_missing_builder() =>
      checkErrors('argument_type_not_assignable', '''
class Auth with ViewModel {}
final authSpec = ViewModelSpec(builder: Missing.new);
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read(authSpec);
}
''');

  Future<void> test_call_with_an_unresolved_type() async {
    newFile('$testPackageLibPath/paged.dart', '''
import 'package:view_model/view_model.dart';
class Row {}
class Paged<T> with ViewModel {}
final rowSpec = ViewModelSpec<Paged<Row>>(builder: Paged.new);
''');
    newFile(testFile.path, '''
import 'package:view_model/view_model.dart';
import 'paged.dart' hide Row;
class Page with ViewModelStateMixin {
  Object get row => viewModelBinding.read<Paged<Row>>(rowSpec);
}
''');
    final diagnostics = (await resolveFile(testFile.path)).diagnostics;
    expect(
      [for (final it in diagnostics) it.diagnosticCode.lowerCaseName],
      ['non_type_as_type_argument'],
    );
  }

  Future<void> test_application_class_named_like_a_spec() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
class ViewModelProvider<T> {}
final own = ViewModelProvider<AuthImpl>();
final ViewModelProvider<Auth> wide = own;
''');

  Future<void> test_spec_used_with_its_own_or_no_type() => check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
class FakeAuth extends AuthImpl {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final fakeSpec = ViewModelSpec(builder: FakeAuth.new);
final sharedSpec = ViewModelSpec<Auth>(builder: AuthImpl.new);
final ViewModelFactory<AuthImpl> kept = authSpec;
// Nothing else can resolve a spec that has no other name.
final ViewModelFactory<Auth> only = ViewModelSpec<AuthImpl>(
    builder: AuthImpl.new);
final ViewModelSpecWithArg<Auth, int> onlyRooms =
    ViewModelSpec.arg<AuthImpl, int>(builder: (_) => AuthImpl());
// `read(base)` throws and the other two calls do not compile, so none of them
// can create a second instance.
final ViewModelFactory<ViewModel> base = authSpec;
final ViewModelFactory<Object> object = authSpec;
final ViewModelFactory raw = authSpec;
class Cell<VM extends Auth> {
  Cell(this.spec);
  final ViewModelFactory<VM> spec;
}
void log(Object? spec) {}
class Page with ViewModelStateMixin {
  ViewModelFactory<Auth> get shared => sharedSpec;
  // The closure returns to `putIfAbsent`, not from `pick`.
  ViewModelFactory<Auth> pick(Map<int, ViewModelFactory<AuthImpl>> own) {
    own.putIfAbsent(1, () {
      return authSpec;
    });
    return sharedSpec;
  }
  T vm<T extends ViewModel>(ViewModelFactory<T> spec) =>
      viewModelBinding.watch(spec);
  Auth get written => vm<AuthImpl>(authSpec);
  Object build() => Cell(authSpec);
  Future<void> init() async {
    log(authSpec);
    authSpec.setProxy(fakeSpec);
    viewModelBinding.read(shared as ViewModelFactory<AuthImpl>);
    return;
  }
}
''');

  Future<void> test_widened_spec_message() async {
    await check('''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final ViewModelFactory<Auth> wide = [[authSpec]];
''');
    final diagnostic = result.diagnostics.single;
    expect(diagnostic.message, contains("a spec of 'AuthImpl'"));
    expect(diagnostic.message, contains("as a spec of 'Auth'"));
    // Narrowing only this place would hide the call that still resolves Auth.
    expect(
      diagnostic.correctionMessage,
      startsWith("Declare the spec itself as 'Auth'"),
    );
    expect(diagnostic.correctionMessage, contains("keep the type 'AuthImpl'"));
    // Otherwise it is an INFO that no ignore comment suppresses.
    expect(
      ViewModelRule(ViewModelRuleKind.specTypeMismatch).diagnosticCodes,
      contains(diagnostic.diagnosticCode),
    );
  }

  Future<void> test_widened_spec_has_no_fix() =>
      checkFix(ViewModelRuleKind.specTypeMismatch, '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
ViewModelFactory<T> same<T extends ViewModel>(ViewModelFactory<T> spec) => spec;
final ViewModelFactory<Auth> wide = [[same<AuthImpl>(authSpec)]];
''', null);

  Future<void> test_fix_writes_an_omitted_type() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Auth get auth => [[viewModelBinding.read(authSpec)]];
}
''',
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read<AuthImpl>(authSpec);
}
''',
  );

  // Dart infers `Never`, so the code only compiles after the fix.
  Future<void> test_fix_writes_a_type_for_a_plain_interface() async {
    const source = '''
import 'package:view_model/view_model.dart';
abstract interface class Api {}
class AuthImpl with ViewModel implements Api {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Api get api => viewModelBinding.read(authSpec);
}
''';
    newFile(testFile.path, source);
    final fixed = await applyFix(
      ViewModelRuleKind.specTypeMismatch,
      await resolveFile(testFile.path),
    );
    expect(fixed, source.replaceFirst('read(', 'read<AuthImpl>('));
    // A file of its own: the analysis of a changed file can be stale.
    final file = newFile('$testPackageLibPath/fixed.dart', fixed!);
    expect((await resolveFile(file.path)).diagnostics, isEmpty);
  }

  Future<void> test_fix_writes_an_omitted_type_of_a_builder() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
ViewModelBuilder<Auth> build() => [[ViewModelBuilder(authSpec)]];
''',
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
ViewModelBuilder<Auth> build() => ViewModelBuilder<AuthImpl>(authSpec);
''',
  );

  Future<void> test_fix_replaces_a_written_type_1() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Object build() => [[ViewModelBuilder<Auth>(authSpec)]];
}
''',
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Object build() => ViewModelBuilder<AuthImpl>(authSpec);
}
''',
  );

  Future<void> test_fix_replaces_a_written_type_2() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Auth get auth => [[readViewModel<Auth>(factory: authSpec)]];
}
''',
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  Auth get auth => readViewModel<AuthImpl>(factory: authSpec);
}
''',
  );

  Future<void> test_fix_keeps_the_other_type_arguments() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Counter extends StateViewModel<int> {}
final counterSpec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  void init() => [[viewModelBinding.listenState<StateViewModel<int>, int>(
      counterSpec, onChanged: (_, __) {})]];
}
''',
    '''
class Counter extends StateViewModel<int> {}
final counterSpec = ViewModelSpec(builder: Counter.new);
class Page with ViewModelStateMixin {
  void init() => viewModelBinding.listenState<Counter, int>(
      counterSpec, onChanged: (_, __) {});
}
''',
  );

  // These variables accept the same later values with the narrower call.
  Future<void> test_fix_replaces_a_written_type_of_a_final_variable() =>
      checkVariable('final auth');

  Future<void> test_fix_replaces_a_written_type_of_a_typed_variable() =>
      checkVariable('Auth auth');

  Future<void> checkVariable(String declaration) => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  void init() {
    $declaration = [[viewModelBinding.read<Auth>(authSpec)]];
  }
}
''',
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  void init() {
    $declaration = viewModelBinding.read<AuthImpl>(authSpec);
  }
}
''',
  );

  // The variable would take the narrower type and reject a later assignment.
  Future<void> test_fix_skips_a_written_type_that_types_a_variable() =>
      checkFix(ViewModelRuleKind.specTypeMismatch, '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
class Guest extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
final guestSpec = ViewModelSpec(builder: Guest.new);
class Page with ViewModelStateMixin {
  void init(bool guest) {
    var auth = [[viewModelBinding.read<Auth>(authSpec)]];
    if (guest) auth = viewModelBinding.read<Guest>(guestSpec);
  }
}
''', null);

  Future<void> test_fix_skips_a_written_type_that_types_a_field() =>
      checkFix(ViewModelRuleKind.specTypeMismatch, '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
class Page with ViewModelStateMixin {
  late var auth = [[viewModelBinding.read<Auth>(authSpec)]];
}
''', null);

  // No type argument is right for both specs.
  Future<void> test_fix_skips_branches_with_different_types() =>
      checkFix(ViewModelRuleKind.specTypeMismatch, '''
class Auth with ViewModel {}
class GoogleAuth extends Auth {}
class AppleAuth extends Auth {}
final googleSpec = ViewModelSpec(builder: GoogleAuth.new);
final appleSpec = ViewModelSpec(builder: AppleAuth.new);
class Page with ViewModelStateMixin {
  ViewModel pick(bool google) =>
      [[viewModelBinding.read(google ? googleSpec : appleSpec)]];
}
''', null);

  Future<void> test_fix_writes_the_type_of_all_branches() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final homeSpec = ViewModelSpec(builder: AuthImpl.new, key: 'home');
final workSpec = ViewModelSpec(builder: AuthImpl.new, key: 'work');
class Page with ViewModelStateMixin {
  Auth pick(bool work) => [[viewModelBinding.read(work ? workSpec : homeSpec)]];
}
''',
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final homeSpec = ViewModelSpec(builder: AuthImpl.new, key: 'home');
final workSpec = ViewModelSpec(builder: AuthImpl.new, key: 'work');
class Page with ViewModelStateMixin {
  Auth pick(bool work) => viewModelBinding.read<AuthImpl>(work ? workSpec : homeSpec);
}
''',
  );

  // The type arguments of an alias are not those of the class.
  Future<void> test_fix_skips_an_alias_1() =>
      checkFix(ViewModelRuleKind.specTypeMismatch, '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
typedef AuthBuilder = ViewModelBuilder<Auth>;
Object build() => [[AuthBuilder(authSpec)]];
''', null);

  Future<void> test_fix_skips_an_alias_2() =>
      checkFix(ViewModelRuleKind.specTypeMismatch, '''
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
typedef Keyed<K, T extends ViewModel> = ViewModelBuilder<T>;
Object build() => [[Keyed<int, Auth>(authSpec)]];
''', null);

  Future<void> test_fix_writes_a_type_parameter() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
abstract class Base<VM extends Auth> with ViewModelStateMixin {
  ViewModelFactory<VM> get spec;
  Auth get auth => [[viewModelBinding.watch(spec)]];
}
''',
    '''
class Auth with ViewModel {}
abstract class Base<VM extends Auth> with ViewModelStateMixin {
  ViewModelFactory<VM> get spec;
  Auth get auth => viewModelBinding.watch<VM>(spec);
}
''',
  );

  Future<void> test_fix_imports_the_spec_type_1() => checkImport('');

  Future<void> test_fix_imports_the_spec_type_2() => checkImport('<Auth>');

  /// Expects an import for a call with the type arguments [written].
  Future<void> checkImport(String written) async {
    newFile('$testPackageLibPath/auth.dart', '''
import 'package:view_model/view_model.dart';
class Auth with ViewModel {}
class AuthImpl extends Auth {}
''');
    newFile('$testPackageLibPath/specs.dart', '''
import 'package:view_model/view_model.dart';
import 'auth.dart';
export 'auth.dart' show Auth;
final authSpec = ViewModelSpec(builder: AuthImpl.new);
''');
    await checkFix(
      ViewModelRuleKind.specTypeMismatch,
      '''
import 'specs.dart';
class Page with ViewModelStateMixin {
  Auth get auth => [[viewModelBinding.read$written(authSpec)]];
}
''',
      '''
import 'specs.dart';
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read<AuthImpl>(authSpec);
}
''',
      addedImport: "import 'package:test/auth.dart';\n",
    );
  }

  Future<void> test_fix_writes_a_private_type_of_this_library() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class _AuthImpl extends Auth {}
final _authSpec = ViewModelSpec(builder: _AuthImpl.new);
class Page with ViewModelStateMixin {
  Auth get auth => [[viewModelBinding.read(_authSpec)]];
}
''',
    '''
class Auth with ViewModel {}
class _AuthImpl extends Auth {}
final _authSpec = ViewModelSpec(builder: _AuthImpl.new);
class Page with ViewModelStateMixin {
  Auth get auth => viewModelBinding.read<_AuthImpl>(_authSpec);
}
''',
  );

  Future<void> test_fix_skips_a_private_type_of_another_library() async {
    newFile('$testPackageLibPath/specs.dart', '''
import 'package:view_model/view_model.dart';
class Auth with ViewModel {}
class _AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: _AuthImpl.new);
''');
    await checkFix(ViewModelRuleKind.specTypeMismatch, '''
import 'specs.dart';
class Page with ViewModelStateMixin {
  Auth get auth => [[viewModelBinding.read(authSpec)]];
}
''', null);
  }

  // `writeType` writes `(int, List<dynamic>)` for this type.
  Future<void> test_fix_skips_a_type_that_it_would_change() =>
      checkSkippedArgument('(int, List<int>)');

  Future<void> test_fix_skips_a_private_type_argument() =>
      checkSkippedArgument('_Row');

  Future<void> test_fix_skips_a_private_type_in_a_function_1() =>
      checkSkippedArgument('void Function(_Row)');

  Future<void> test_fix_skips_a_private_type_in_a_function_2() =>
      checkSkippedArgument('_Row Function()');

  Future<void> test_fix_skips_a_private_type_in_a_function_3() =>
      checkSkippedArgument('void Function<T extends _Row>(T)');

  Future<void> test_fix_skips_a_private_type_in_a_record_1() =>
      checkSkippedArgument('(_Row, int)');

  Future<void> test_fix_skips_a_private_type_in_a_record_2() =>
      checkSkippedArgument('({_Row row})');

  /// Expects no fix for a spec of `Paged<`[argument]`>`. `_Row` is private to
  /// the library of the spec.
  Future<void> checkSkippedArgument(String argument) async {
    newFile('$testPackageLibPath/specs.dart', '''
import 'package:view_model/view_model.dart';
class _Row {}
class Paged<T> extends StateViewModel<T> {}
final pagedSpec = ViewModelSpec<Paged<$argument>>(builder: Paged.new);
''');
    await checkFix(ViewModelRuleKind.specTypeMismatch, '''
import 'specs.dart';
class Page with ViewModelStateMixin {
  StateViewModel<Object?> get paged => [[viewModelBinding.read(pagedSpec)]];
}
''', null);
  }
}

@reflectiveTest
class CachedLookupTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_cached_lookup';

  Future<void> test_cached_queries() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Page with ViewModelStateMixin {
  Child get a => [[viewModelBinding.readCached<Child>(key: 'a')]];
  Child? get b => [[viewModelBinding.maybeWatchCached<Child>(tag: 'b')]];
  List<Child> get c => [[viewModelBinding.readCachesByTag<Child>('c')]];
  Child get d => [[ViewModel.readCached<Child>(key: 'd')]];
  Child get e => viewModelBinding.read(spec);
}
''');
}
