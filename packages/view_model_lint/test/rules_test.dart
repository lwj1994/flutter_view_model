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
    defineReflectiveTests(LateUseTest);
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
class InstanceArg {}
mixin ViewModel implements ViewModelBindingHost {
  ViewModelBinding get viewModelBinding => throw UnimplementedError();
  bool get isDisposed => false;
  void addDispose(Function() block) {}
  Future<void> update(Function() block) async => block();
  void onDispose(InstanceArg arg) {}
  void dispose() {}
  void Function() listen({required void Function() onChanged}) => () {};
  static T readCached<T extends ViewModel>({Object? key}) =>
      throw UnimplementedError();
}
mixin class ViewModelBinding {
  ViewModelBinding get viewModelBinding => this;
  bool get isDisposed => false;
  bool get isPaused => false;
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
  void dispose() {}
}
abstract class StateViewModel<S> with ViewModel {}
class StateViewModelValueWatcher<S> {
  StateViewModelValueWatcher({required StateViewModel<S> viewModel});
}
class StateViewModelSelector<S, R> {
  StateViewModelSelector({required StateViewModel<S> viewModel,
    required R Function(S) selector});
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
  void Function() overrideWith(ViewModelSpec<T> spec) => () {};
  Future<R> runWithOverride<R>(ViewModelSpec<T> spec, Future<R> Function() body) =>
      body();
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

  Future<void> check(String source, {String? part}) async {
    final (content, diagnostics) = _marked(
      "import 'package:view_model/view_model.dart';\n$source",
    );
    final inPart = _marked("part of 'test.dart';\n$part");
    final path = '$testPackageLibPath/part.dart';
    if (part != null) newFile(path, inPart.$1);
    await assertDiagnostics(content, diagnostics);
    if (part != null) await assertDiagnosticsInFile(path, inPart.$2);
  }

  /// [source] without its marks, and the diagnostics that they expect.
  (String, List<ExpectedDiagnostic>) _marked(String source) {
    var content = '';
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
    return (content + source, diagnostics);
  }

  /// Expects compile errors in [source], and nothing from a rule. The analyzer
  /// also runs while code is being written.
  Future<void> checkErrorsOnly(String source) async {
    newFile(
      testFile.path,
      "import 'package:view_model/view_model.dart';\n$source",
    );
    final diagnostics = (await resolveFile(testFile.path)).diagnostics;
    expect(diagnostics.map((it) => it.diagnosticCode.severity).toSet(), {
      DiagnosticSeverity.ERROR,
    });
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

  Future<void> test_values_that_contain_a_resolution() => check('''
class Child with ViewModel { void load() {} }
final spec = ViewModelSpec(builder: Child.new);
final other = ViewModelSpec(builder: Child.new, key: 'other');
class Host with ViewModel {
  Host(this.flag, this.fallback);
  final bool flag;
  final Child Function() fallback;
  late final cascade = [[viewModelBinding.read(spec)]]..load();
  late final either =
      flag ? [[viewModelBinding.read(spec)]] : [[viewModelBinding.read(other)]];
  late final chosen = switch (flag) {
    true => [[viewModelBinding.read(spec)]],
    false => fallback(),
  };
  late final found =
      [[viewModelBinding.maybeWatchCached<Child>()]] ?? [[viewModelBinding.read(spec)]];
  late final cast = [[viewModelBinding.read(spec)]] as Object;
  Child? assigned;
  void init() {
    assigned = [[viewModelBinding.read(spec)]]..load();
    final local = viewModelBinding.read(spec)..load();
    local.load();
  }
  late final isMissing = viewModelBinding.maybeWatchCached<Child>() == null;
  late final kind =
      viewModelBinding.maybeWatchCached<Child>() == null ? flag : !flag;
  late final hash = viewModelBinding.maybeWatchCached<Child>()?.hashCode ?? 0;
  late final list = [1]..add(viewModelBinding.read(spec).hashCode);
  late final binding = ViewModelBinding()..read(spec);
  late final name = switch (viewModelBinding.read(spec)) { _ => 'child' };
  Child get child => viewModelBinding.read(spec)..load();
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

  Future<void> test_type_parameters_of_a_base_class() => check('''
abstract class Page<VM extends ViewModel, Sub extends VM, T>
    with ViewModelStateMixin {
  ViewModelSpec<VM> get spec;
  ViewModelSpec<Sub> get subSpec;
  T convert(ViewModel viewModel);
  late final VM first = [[viewModelBinding.watch(spec)]];
  late final Sub second = [[viewModelBinding.read(subSpec)]];
  VM? third;
  void init() { third = [[viewModelBinding.maybeWatchCached<VM>()]]; }
  VM get current => viewModelBinding.watch(spec);
  late final T data = convert(viewModelBinding.read(spec));
}
''');

  Future<void> test_type_parameters_whose_bounds_form_a_cycle() =>
      checkErrorsOnly('''
class Page<V extends V> with ViewModelStateMixin {
  late final V viewModel = viewModelBinding.readCached<V>();
}
class Pair<A extends B, B extends A> with ViewModelStateMixin {
  A get first => viewModelBinding.readCached<A>();
}
''');

  Future<void> test_fix_writes_a_type_parameter() => checkFix(
    ViewModelRuleKind.cachedInstance,
    '''
abstract class Page<VM extends ViewModel> with ViewModelStateMixin {
  ViewModelSpec<VM> get spec;
  late final vm = [[viewModelBinding.watch(spec)]];
}
''',
    '''
abstract class Page<VM extends ViewModel> with ViewModelStateMixin {
  ViewModelSpec<VM> get spec;
  VM get vm => viewModelBinding.watch(spec);
}
''',
  );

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
      'viewModelBinding.read(spec(pair))',
      'viewModelBinding.read(spec(this.lazy))',
      'viewModelBinding.read(spec(parent.id))',
      'viewModelBinding.read(spec(hidden))',
      'viewModelBinding.read(spec(code))',
      'viewModelBinding.read(spec(counted))',
      'viewModelBinding.read(spec(switch (parent) { Page(:final id) => id }))',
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
        'viewModelBinding.read(spec(nextId))',
        'viewModelBinding.read(spec(this.created))',
        'viewModelBinding.read(spec(parent.created))',
        'viewModelBinding.read(spec(assigned))',
        'viewModelBinding.read(spec(local))',
        'viewModelBinding.read(spec(later))',
        'viewModelBinding.read(spec(numbers))',
        'viewModelBinding.read(spec(-count++))',
        'viewModelBinding.read(spec(caught))',
        'viewModelBinding.read(spec(switch (parent) { Page(:final local) => local }))',
      ]),
    );

    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, hasLength(23));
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
String get nextId => 'draft-\${count++}';
ViewModelBinding newBinding() => ViewModelBinding();
class Page with ViewModelStateMixin {
  Page(this.id, this.ids);
  final Object? id;
  final List<Object> ids;
  Page get parent => ids.isEmpty ? this : parent;
  Object? get pair {
    final first = ids.first;
    return (id, first);
  }
  Object? _lazy;
  Object get lazy => _lazy ??= next();
  Object get assigned => _lazy = 1;
  Object get created => (pair, '\$nextId');
  bool get hidden => !(id is int) && super.hashCode > 0;
  String get code => switch (id) {
    null => throw Exception('no id'),
    _ => 'item-' '\$id',
  };
  Object? get counted {
    Object? last;
    for (var i = 0; i < ids.length; i++) {
      last = ids[i];
    }
    return last ??= -count;
  }
  Object get local {
    Object? value;
    return value ??= next();
  }
  Object get caught {
    try {
      throw Object();
    } catch (error) {
      return error;
    }
  }
  Future<int> get later async => 1;
  Iterable<int> get numbers sync* { yield 1; }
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

  // A getter of type `Box<Object?>` would resolve another instance.
  Future<void> test_fix_writes_the_type_parameter_of_a_mixin() => checkFix(
    ViewModelRuleKind.cachedInstance,
    '''
class Box<T> with ViewModel {}
mixin Boxed<T> on ViewModelStateMixin {
  ViewModelFactory<Box<T>> get spec;
  late final box = [[viewModelBinding.read(spec)]];
}
''',
    '''
class Box<T> with ViewModel {}
mixin Boxed<T> on ViewModelStateMixin {
  ViewModelFactory<Box<T>> get spec;
  Box<T> get box => viewModelBinding.read(spec);
}
''',
  );

  Future<void> test_fix_skips_a_type_that_the_class_hides() async {
    await check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Hidden<Child> with ViewModelStateMixin {
  late final field = [[viewModelBinding.read(spec)]];
}
class Visible<T> with ViewModelStateMixin {
  late final field = [[viewModelBinding.read(spec)]];
}
''');
    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, [isNull, contains('  Child get field => ')]);
    await checkCompiles(fixed.last!);
  }

  // Dart promotes a private final field, but no getter, and no field that
  // shares its name with one.
  Future<void> test_fix_skips_a_field_that_is_read_as_a_promoted_type() async {
    await check('''
class Child with ViewModel { int get id => 1; }
class Special extends Child { void use() {} }
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
class Host {
  final Child? _found = [[binding.maybeWatchCached<Child>()]];
  final _typed = [[binding.read(spec)]];
  final Child _shared = [[binding.read(spec)]];
  int get id => _found != null ? _found.id : _shared.id;
}
void use(Host host) {
  if (host._typed is Special) host._typed.use();
}
class Token {
  Token(this._shared);
  final String? _shared;
  int get length => _shared == null ? 0 : _shared.length;
}
''');
    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, [isNull, isNull, isNull]);
  }

  Future<void> test_fix_converts_a_private_field_that_is_not_promoted() async {
    await check('''
class Child with ViewModel { int get id => 1; }
final spec = ViewModelSpec(builder: Child.new);
final binding = ViewModelBinding();
class Host {
  final _plain = [[binding.read(spec)]];
  final Child? _nullable = [[binding.maybeWatchCached<Child>()]];
  static final Child? _shared = [[binding.maybeWatchCached<Child>()]];
  int get id => _plain.id + (_nullable?.id ?? _nullable!.id) + _shared!.id;
}
class Token {
  Token(this._shared);
  final String? _shared;
  int get length => _shared == null ? 0 : _shared.length;
}
''');
    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, [
      contains('  Child get _plain => '),
      contains('  Child? get _nullable => '),
      contains('  static Child? get _shared => '),
    ]);
    for (final content in fixed) {
      await checkCompiles(content!);
    }
  }

  Future<void> test_fix_skips_a_parameter_of_a_primary_constructor() async {
    await check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Plain(ViewModelBinding binding) {
  final child = [[binding.read(spec)]];
}
class Narrowed(ViewModelBinding this.binding) {
  final ViewModelBinding? binding;
  final child = [[binding.read(spec)]];
}
class InBuilder(final ViewModelBinding binding, String id) {
  final child = [[binding.read(ViewModelSpec(
    builder: () { print(id); return Child(); }))]];
}
''');
    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, [isNull, isNull, isNull]);
  }

  Future<void> test_fix_reads_the_field_of_a_primary_constructor() async {
    await check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Declaring(final ViewModelBinding binding) {
  final child = [[binding.read(spec)]];
}
class Initializing(this.binding) {
  final ViewModelBinding binding;
  final child = [[binding.read(spec)]];
}
class InBuilder(final ViewModelBinding binding) {
  final child = [[binding.read(ViewModelSpec(builder: () {
    try { return Child(); } catch (error) { print(error); rethrow; }
  }))]];
}
''');
    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, everyElement(contains('  Child get child => binding.read(')));
    for (final content in fixed) {
      await checkCompiles(content!);
    }
  }

  // Such as before build_runner has written the part file with the spec.
  Future<void> test_fix_skips_the_type_of_an_unresolved_spec() async {
    newFile(testFile.path, '''
import 'package:view_model/view_model.dart';
class Child with ViewModel {}
class Box<T> with ViewModel {}
class Page with ViewModelStateMixin {
  late final a = viewModelBinding.read(childSpec);
  late final b = viewModelBinding.read(ViewModelSpec(builder: Missing.new));
  late final Child c = viewModelBinding.read(childSpec);
  late final d = viewModelBinding.read<Child>(childSpec);
  late final e = viewModelBinding.read<Box<Missing>>(boxSpec);
}
''');
    expect(
      await applyFixes(
        ViewModelRuleKind.cachedInstance,
        await resolveFile(testFile.path),
      ),
      [
        isNull,
        isNull,
        contains('  Child get c => viewModelBinding.read(childSpec);'),
        contains('  Child get d => viewModelBinding.read<Child>(childSpec);'),
        isNull,
      ],
    );
  }

  Future<void> test_fix_keeps_the_comments_around_the_call() => checkFix(
    ViewModelRuleKind.cachedInstance,
    '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  late final child =
      // Lives as long as the page.
      [[viewModelBinding.read(spec)]]; // shared
}
''',
    '''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  Child get child =>
      // Lives as long as the page.
      viewModelBinding.read(spec); // shared
}
''',
  );

  // A getter would also repeat what follows the call.
  Future<void> test_fix_skips_a_value_that_contains_the_call() async {
    await check('''
class Child with ViewModel { void load() {} }
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  late final cascade = [[viewModelBinding.read(spec)]]..load();
  late final found =
      [[viewModelBinding.maybeWatchCached<Child>()]] ?? [[viewModelBinding.read(spec)]];
}
''');
    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, [isNull, isNull, isNull]);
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

/// The getter fix for a field that code can use after its binding is disposed.
/// The field still has its ViewModel there, but a getter would throw.
@reflectiveTest
class LateUseTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_cached_instance';

  @override
  bool get addFlutterPackageDep => true;

  /// Expects a fix for the field in each of [sources], or in none of them. The
  /// `$` in a name keeps it apart from the names in other sources.
  Future<void> _checkFixes(
    List<String> sources, {
    required bool offered,
  }) async {
    final hosts = [
      for (final (index, source) in sources.indexed)
        source.replaceAll(r'$', '$index'),
    ];
    await check('''
import 'dart:async';
import 'package:flutter/widgets.dart';
class Child with ViewModel {
  void stop() {}
  void save(Object? value) {}
  Future<void> load() async {}
  Child get next => this;
  List<int> get items => [];
  Stream<int> get events => throw this;
}
extension on Timer { void cancel() {} }
extension<T> on Iterable<T> { void each(void Function(T) action) {} }
final spec = ViewModelSpec(builder: Child.new);
Future<int> fetch([Object? value]) async => 1;
Future<void> push(Widget page) async {}
void post(void Function() callback) {}
void use(Object? value) {}
${hosts.join('\n')}''');
    final fixed = await applyFixes(ViewModelRuleKind.cachedInstance, result);
    expect(fixed, hasLength(sources.length));
    expect([
      for (final (index, source) in sources.indexed)
        if ((fixed[index] != null) != offered) source,
    ], isEmpty);
  }

  /// A ViewModel with the field `child`, with [members], and with [rest] after
  /// it.
  static String _viewModel(String members, [String rest = '']) =>
      '''
class Host\$ with ViewModel {
  late final child = [[viewModelBinding.read(spec)]];
  $members
}
$rest''';

  /// A State with the field `child`, with [members], and with [rest] after it.
  static String _state(String members, [String rest = '']) =>
      '''
class Page\$ extends State<StatefulWidget> with ViewModelStateMixin {
  late final child = [[viewModelBinding.watch(spec)]];
  $members
${members.contains('build(') ? '' : '  Widget build(BuildContext context) => throw context;'}
}
$rest''';

  // A ViewModel releases its dependencies before it calls `dispose()`.
  Future<void> test_skips_what_the_cleanup_of_a_view_model_uses() {
    return _checkFixes(offered: false, [
      _viewModel('void dispose() { child.stop(); super.dispose(); }'),
      _viewModel('void dispose() { super.dispose(); this.child.stop(); }'),
      _viewModel('''
  void onDispose(InstanceArg arg) { super.onDispose(arg); child.stop(); }'''),
      _viewModel('void run() { addDispose(() => child.stop()); }'),
      _viewModel('''
  void stop() => child.stop();
  void run() { addDispose(stop); }'''),
    ]);
  }

  Future<void> test_skips_what_the_cleanup_uses_through_other_code() {
    return _checkFixes(offered: false, [
      _viewModel('''
  void stop() { halt(); }
  void halt() => child.stop();
  void dispose() { stop(); super.dispose(); }'''),
      _viewModel('''
  Child get alias => child;
  void dispose() { alias.stop(); super.dispose(); }'''),
      _viewModel('''
  set level(int value) { child.save(value); }
  void dispose() { level = 0; super.dispose(); }'''),
      _viewModel('''
  int get level => child.items.length;
  set level(int value) {}
  void dispose() { level += 1; super.dispose(); }'''),
      _viewModel('''
  late final count = child.items.length;
  void dispose() { use(count); super.dispose(); }'''),
      _viewModel('''
  void dispose() {
    void stop() => child.stop();
    stop();
    super.dispose();
  }'''),
      _viewModel(r'''
  void dispose() {
    final Host$(:child) = this;
    child.stop();
    super.dispose();
  }'''),
      _viewModel(r'''
  static void stop(Host$ host) => host.child.stop();
  void dispose() { stop(this); super.dispose(); }'''),
      _viewModel(
        r'void dispose() { stop$(this); super.dispose(); }',
        r'void stop$(Host$ host) => host.child.stop();',
      ),
      _viewModel(
        'void dispose() { stop(); super.dispose(); }',
        r'extension on Host$ { void stop() => child.stop(); }',
      ),
      _viewModel(
        r'void dispose() { Helper$(this).dispose(); super.dispose(); }',
        r'''
class Helper$ {
  Helper$(this.host);
  final Host$ host;
  void dispose() { host.child.stop(); }
}''',
      ),
      _viewModel('', r'''
class Sub$ extends Host$ {
  void dispose() { child.stop(); super.dispose(); }
}'''),
      _viewModel('void stop() => child.stop();', r'''
class Sub$ extends Host$ {
  void stop() { super.stop(); }
  void dispose() { stop(); super.dispose(); }
}'''),
      // Through what the class overrides.
      r'''
abstract class Base$ with ViewModel {
  void stop();
  void dispose() { stop(); super.dispose(); }
}
class Host$ extends Base$ {
  late final child = [[viewModelBinding.read(spec)]];
  void stop() => child.stop();
}''',
      r'''
abstract class Base$ with ViewModel {
  Child get child;
  void dispose() { child.stop(); super.dispose(); }
}
class Host$ extends Base$ {
  late final Child child = [[viewModelBinding.read(spec)]];
}''',
    ]);
  }

  Future<void> test_skips_what_a_part_file_uses_late() async {
    await check(
      '''
part 'part.dart';
class Child with ViewModel { void stop() {} }
final spec = ViewModelSpec(builder: Child.new);
class Host with ViewModel {
  late final child = [[viewModelBinding.read(spec)]];
}
''',
      part: '''
class Sub extends Host { void dispose() { child.stop(); super.dispose(); } }
''',
    );
    expect(
      await applyFixes(
        ViewModelRuleKind.cachedInstance,
        await resolveFile(testFile.path),
      ),
      [isNull],
    );
  }

  Future<void> test_offers_what_a_view_model_uses_before_its_disposal() {
    return _checkFixes(offered: true, [
      _viewModel('void stop() => child.stop();'),
      _viewModel(r'Host$() { child.stop(); }'),
      _viewModel('''
  void onDispose(InstanceArg arg) { child.stop(); super.onDispose(arg); }'''),
      _viewModel('void run() { addDispose(child.stop); }'),
      _viewModel('''
  bool get isEmpty => child.items.isEmpty;
  void run() { if (isEmpty) use(1); }'''),
      for (final loop in const [
        'for (final id in [1, 2]) { child.save(id); }',
        'while (child.items.isEmpty) { child.stop(); }',
        r'for (final Host$(:child) in [this]) { child.stop(); }',
      ])
        _viewModel('void run() { $loop }'),
      // Another member with the same name.
      _viewModel('void stop() => child.stop();', r'''
class Other$ {
  final child = Object();
  void stop() {}
  void dispose() { use(child); stop(); }
}
class Unrelated$ with ViewModel {
  Unrelated$(this.other);
  final Other$ other;
  void dispose() { use(other.child); other.stop(); super.dispose(); }
}'''),
      // A top-level or static binding lives as long as the app.
      r'''
final binding$ = ViewModelBinding();
class Host$ with ViewModel {
  static final child = [[binding$.read(spec)]];
  void dispose() { child.stop(); super.dispose(); }
}''',
      r'''
class App$ { static final binding = ViewModelBinding(); }
ViewModelSpec<Child> specOf$() => spec;
class Host$ with ViewModel {
  final child = [[App$.binding.read(specOf$())]];
  void dispose() { child.stop(); super.dispose(); }
}''',
    ]);
  }

  static String _run(String code) => _viewModel('''
  void apply() => child.stop();
  void check() { if (isDisposed) return; child.stop(); }
  void save(Object? value) => child.save(value);
  set level(int value) => child.save(value);
  Future<void> run(Child it) async { $code }''');

  // The binding can be disposed in the meantime.
  Future<void> test_skips_what_runs_after_a_wait() {
    return _checkFixes(offered: false, [
      for (final code in const [
        'await fetch(); child.stop();',
        'use(await fetch()); child.stop();',
        'use([await fetch(), child.items]);',
        'await fetch(); apply();',
        'save(await fetch());',
        'level = await fetch();',
        'use(child.items.fold(await fetch(), (_, it) => child.items[it]));',
        // In a branch.
        'if (await fetch() > 0) child.stop();',
        'if (child.items.isEmpty) { await fetch(); } child.stop();',
        'use(await fetch() > 0 ? child : null);',
        'switch (await fetch()) { case 1: child.stop(); }',
        // In a loop.
        'for (final id in [1, 2]) { child.save(id); await fetch(); }',
        'for (var i = 0; i < 2; i++) { await fetch(); use(child); }',
        'while (await fetch() > 0) { child.stop(); }',
        'while (true) { child.stop(); await fetch(); }',
        'for (;;) { if (kDebugMode) { await fetch(); break; } } child.stop();',
        'do { child.stop(); } while (await fetch() > 0);',
        'await for (final event in child.events) { child.save(event); }',
        'use([for (final id in [1, 2]) await fetch(child.items[id])]);',
        // After an error.
        'try { await fetch(); } catch (_) { child.stop(); }',
        'try { await fetch(); return; } finally { child.stop(); }',
        'try { return use(await fetch()); } catch (_) {} child.stop();',
        'try {} catch (_) { await fetch(); } finally { child.stop(); }',
        // A check that says nothing about what follows.
        'if (isDisposed) return; await fetch(); child.stop();',
        'if (isDisposed) { return; } else { await fetch(); } child.stop();',
        'if (!isDisposed && await fetch() > 0) child.stop();',
        'await fetch(); if (isDisposed) use(1); child.stop();',
        'await fetch(); if (!isDisposed || kDebugMode) child.stop();',
        'await fetch(); if (child.items.isEmpty || isDisposed) return;',
        'await fetch(); use((child.items.isEmpty && !isDisposed) && kDebugMode);',
        'await fetch(); if (viewModelBinding.isPaused) return; child.stop();',
        'await fetch(); if (it.isDisposed) return; child.stop();',
        'await fetch(); if (it.next.isDisposed) return; child.stop();',
      ])
        _run(code),
      for (final code in const [
        r'final Host$(:child) = hosts(await fetch()).first; child.stop();',
        r'Child it; Host$(child: it) = hosts(await fetch()).first; it.stop();',
        r'for (final Host$(:child) in hosts(await fetch())) { child.stop(); }',
        r'hosts(await fetch()).first.child.stop();',
      ])
        _viewModel('''
  List<Host\$> hosts(Object? value) => [];
  Future<void> run() async { $code }'''),
      _viewModel('Stream<int> run() async* { yield 1; child.stop(); }'),
      _viewModel('Iterable<int> run() sync* { yield 1; child.stop(); }'),
      _viewModel('''
  bool mounted = true;
  Future<void> run() async {
    await fetch();
    if (mounted) child.stop();
  }'''),
    ]);
  }

  Future<void> test_offers_what_runs_before_a_wait() {
    return _checkFixes(offered: true, [
      for (final code in const [
        'child.stop(); await fetch();',
        'await child.load();',
        'await fetch(child);',
        'child.save(await fetch());',
        'final child = this.child; await fetch(); child.stop();',
        'final (value,) = (await fetch(child),); use(value);',
        'for (final id in child.items) { await fetch(id); }',
        'await for (final event in child.events) { use(event); }',
        'use(() async { await fetch(); }); child.stop();',
        // The wait is in another branch, or leaves the function.
        'if (child.items.isEmpty) { await fetch(); } else { child.stop(); }',
        'if (child.items.isEmpty) { await fetch(); return; } child.stop();',
        'if (child.items.isEmpty) return use(await fetch()); child.stop();',
        'if (kDebugMode) { await fetch(); throw this; } child.stop();',
        'switch (1) { case 1: await fetch(); return; } child.stop();',
        'use(child.items.isEmpty ? await fetch() : child);',
        'switch (1) { case 1: await fetch(); case _: child.stop(); }',
        'use(switch (1) { 1 => await fetch(), _ => child });',
        'try {} on Error { await fetch(); } catch (_) { child.stop(); }',
      ])
        _run(code),
      _viewModel('Stream<int> run() async* { child.stop(); yield 1; }'),
    ]);
  }

  Future<void> test_offers_what_a_check_guards_after_a_wait() {
    return _checkFixes(offered: true, [
      for (final code in const [
        'await fetch(); check();',
        'await fetch(); if (isDisposed) return; child.stop();',
        'await fetch(); if (isDisposed) { use(1); return; } child.stop();',
        'await fetch(); if (!this.isDisposed) { child.stop(); }',
        'await fetch(); if (isDisposed) { use(1); } else { child.stop(); }',
        'await fetch(); use(isDisposed ? null : child);',
        'await fetch(); if (!isDisposed && kDebugMode) child.stop();',
        'await fetch(); if (isDisposed || kDebugMode) return; child.stop();',
        'await fetch(); if (!(kDebugMode || isDisposed)) child.stop();',
        'if (await fetch() > 0 && !isDisposed) child.stop();',
        'if (await fetch() > 0 || isDisposed) return; child.stop();',
        'use(await fetch() > 0 && !isDisposed && child.items.isEmpty);',
        'use(await fetch() > 0 || isDisposed || child.items.isEmpty);',
        'while (!isDisposed) { child.stop(); await fetch(); }',
        '''
for (final id in [1, 2]) {
  await fetch(id);
  if (isDisposed) break;
  child.stop();
}''',
        '''
for (final id in [1, 2]) {
  await fetch(id);
  if (isDisposed) continue;
  child.stop();
}''',
      ])
        _run(code),
    ]);
  }

  static String _callback(String code) => _viewModel('''
  void Function()? callback;
  void stop() => child.stop();
  void save(Object? value) => child.save(value);
  void run() { $code }''');

  // Nothing says when a function runs that other code keeps.
  Future<void> test_skips_a_callback_that_can_run_later() {
    return _checkFixes(offered: false, [
      for (final code in const [
        'fetch().then((it) => child.save(it));',
        'fetch().then(child.items.isEmpty ? save : use);',
        'fetch().whenComplete(stop);',
        'Future(() => child.stop());',
        'Timer(Duration.zero, () => child.stop());',
        'Timer.run(() { child.stop(); });',
        'child.events.listen((it) => child.save(it));',
        'final it = child.events.listen(save); use(it);',
        'child.next.listen(onChanged: () => child.stop());',
        'post(() => child.stop());',
        'post(this.stop);',
        'use([() => child.stop()]);',
        'callback = stop;',
        // A future cannot be cancelled.
        'final it = fetch().then(save); addDispose(() => use(it));',
      ])
        _callback(code),
      _viewModel('late final callback = () => child.stop();'),
      _viewModel('void Function() get callback => () => child.stop();'),
    ]);
  }

  Future<void> test_skips_a_callback_of_a_class_that_is_no_widget() {
    return _checkFixes(offered: false, [
      for (final host in const [
        r'class State {} class Host$ extends State',
        r'class Host$ extends DiagnosticableTree',
      ])
        '''
$host with ViewModel {
  late final child = [[viewModelBinding.read(spec)]];
  void run() { post(() => child.stop()); }
}''',
    ]);
  }

  Future<void> test_offers_a_callback_that_runs_in_place() {
    return _checkFixes(offered: true, [
      for (final code in const [
        'child.items.forEach((it) => child.save(it));',
        'child.items.forEach(save);',
        'child.items.each(save);',
        'child.items.map((it) => it).each(this.save);',
        'final host = this; child.items.forEach(host.save);',
        'use(List.generate(3, (it) => child.items[it]));',
        'use({1: child}.putIfAbsent(2, () => child));',
        'update(() => child.stop());',
        'child.update(() => child.stop());',
        'post(child.stop);',
        'post(() { if (!isDisposed) child.stop(); });',
        // Its host or its binding stops listening.
        'listen(onChanged: () => child.stop());',
        'viewModelBinding.listen(spec, onChanged: () => child.stop());',
      ])
        _callback(code),
    ]);
  }

  Future<void> test_offers_a_callback_that_the_host_cancels() {
    return _checkFixes(offered: true, [
      for (final code in const [
        'addDispose(child.events.listen((it) => child.save(it)).cancel);',
        'addDispose(child.next.listen(onChanged: () => child.stop()));',
        '''
final timer = Timer(Duration.zero, () => child.stop());
addDispose(() => timer.cancel());''',
      ])
        _callback(code),
      _viewModel('''
  StreamSubscription<int>? subscription;
  void run() { subscription = child.events.listen((it) => child.save(it)); }
  void dispose() { subscription?.cancel(); super.dispose(); }'''),
      _viewModel('''
  late final timer = Timer(Duration.zero, () => child.stop());
  void onDispose(InstanceArg arg) { timer.cancel(); super.onDispose(arg); }'''),
      _state('''
  Timer? timer;
  void run() { timer = Timer(Duration.zero, () => child.stop()); }
  void dispose() { timer?.cancel(); super.dispose(); }'''),
    ]);
  }

  Future<void> test_skips_what_a_state_can_use_after_its_disposal() {
    return _checkFixes(offered: false, [
      _state('void dispose() { super.dispose(); child.stop(); }'),
      _state('''
  void stop() => child.stop();
  void dispose() { super.dispose(); stop(); }'''),
      // The widget is gone when these run.
      _state('''
  void dispose() { post(() => child.stop()); super.dispose(); }'''),
      _state('''
  void stop() => child.stop();
  void later() { post(stop); }
  void dispose() { later(); super.dispose(); }'''),
      _state('''
  void dispose() { Timer.run(() => child.stop()); super.dispose(); }'''),
      _state('''
  Timer? timer;
  /// Starts [timer].
  void dispose() {
    timer = Timer(Duration.zero, () => child.stop());
    super.dispose();
  }'''),
      for (final code in const [
        'await fetch(); child.stop();',
        'await fetch(); post(() => child.stop());',
        'await fetch(); if (widget.key == null) return; child.stop();',
        'await fetch(); if (kDebugMode) child.stop();',
        'await fetch(); if (isDisposed) return; child.stop();',
        'fetch().then((it) { child.save(it); });',
        'Timer.run(() => child.stop());',
        'child.addDispose(() => child.stop());',
        // The page that this opens can stay for longer.
        'push(GestureDetector(onTap: () => child.stop()));',
        'fetch(() => GestureDetector(onTap: () => child.stop()));',
      ])
        _state('bool isDisposed = false; Future<void> run() async { $code }'),
    ]);
  }

  Future<void> test_offers_what_a_state_uses_while_it_is_mounted() {
    return _checkFixes(offered: true, [
      _state('void dispose() { child.stop(); super.dispose(); }'),
      _state('''
  void stop() => child.stop();
  void dispose() { stop(); super.dispose(); }'''),
      // A member that only shares its name with that of a ViewModel.
      _state('''
  void onDispose() {}
  void stop() { onDispose(); child.stop(); }'''),
      _state('''
  void stop() => child.stop();
  Widget build(BuildContext context) {
    final onLongPress = () => child.stop();
    return GestureDetector(
      onTap: () => child.stop(),
      onDoubleTap: stop,
      onLongPress: onLongPress,
    );
  }'''),
      _state('', r'''
extension on Page$ { void later() { post(() => child.stop()); } }'''),
      _viewModel('', r'''
class Tile$ extends StatelessWidget {
  Tile$(this.host);
  final Host$ host;
  Widget build(BuildContext context) =>
      GestureDetector(onTap: () => host.child.stop());
}'''),
      for (final code in const [
        'setState(() => child.stop());',
        'await fetch(); if (!mounted) return; child.stop();',
        'await fetch(); if (!context.mounted) return; child.stop();',
        'await fetch(); if (mounted) setState(() => child.stop());',
        'await fetch(); use(mounted ? child : null);',
        'await fetch(); if (viewModelBinding.isDisposed) return; child.stop();',
        'fetch().then((it) { if (mounted) child.save(it); });',
      ])
        _state('Future<void> run() async { $code }'),
    ]);
  }

  Future<void> test_skips_what_runs_after_a_binding_is_disposed() {
    return _checkFixes(offered: false, [
      for (final code in const [
        'binding.dispose(); child.stop();',
        'binding..dispose(); child.stop();',
        'close(); child.stop();',
        'await fetch(); child.stop();',
        'post(() => child.stop());',
      ])
        '''
class Host\$ {
  final binding = ViewModelBinding();
  late final child = [[binding.read(spec)]];
  void close() { binding.dispose(); }
  Future<void> run() async { $code }
}''',
      r'''
class Host$ with ViewModelBinding {
  late final child = [[read(spec)]];
  void dispose() { super.dispose(); child.stop(); }
}''',
      r'''
class Host$ with ViewModelBinding {
  late final child = [[viewModelBinding.read(spec)]];
  void run() { dispose(); child.stop(); }
}''',
      r'''
final binding$ = ViewModelBinding();
final child$ = [[binding$.read(spec)]];
void run$() { binding$.dispose(); child$.stop(); }''',
      // This binding was the only owner of the ViewModel.
      _viewModel('', r'''
final host$ = ViewModelSpec(builder: Host$.new);
void run$() {
  final binding = ViewModelBinding();
  final host = binding.read(host$);
  binding.dispose();
  host.child.stop();
}'''),
    ]);
  }

  Future<void> test_offers_what_runs_before_a_binding_is_disposed() {
    return _checkFixes(offered: true, [
      r'''
class Host$ {
  final binding = ViewModelBinding();
  late final child = [[binding.read(spec)]];
  void close() { child.stop(); binding.dispose(); }
  void run() { close(); }
}''',
      r'''
class Host$ with ViewModelBinding {
  late final child = [[read(spec)]];
  void dispose() { child.stop(); super.dispose(); }
}''',
      r'''
class Page$ extends State<StatefulWidget> {
  final binding = ViewModelBinding();
  late final child = [[binding.read(spec)]];
  void dispose() { child.stop(); binding.dispose(); super.dispose(); }
  Widget build(BuildContext context) => throw context;
}''',
      // Only the caller disposes this one.
      r'''
class Host$ {
  Host$(this.binding);
  final ViewModelBinding binding;
  late final child = [[binding.read(spec)]];
  void dispose() { child.stop(); }
}''',
      // Lives as long as the app.
      r'''
final binding$ = ViewModelBinding();
final child$ = [[binding$.read(spec)]];
Future<void> run$() async {
  await fetch();
  child$.stop();
  post(() => child$.stop());
}''',
    ]);
  }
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

  Future<void> test_fix_keeps_the_comments_of_an_argument() => checkFix(
    ViewModelRuleKind.aliveForeverKey,
    '''
class Child with ViewModel {}
final authSpec = [[ViewModelSpec(
  builder: Child.new, // The default one.
  // Lives as long as the app.
  // Its state is small.
  aliveForever: true,
)]];
''',
    '''
class Child with ViewModel {}
final authSpec = ViewModelSpec(
  builder: Child.new, // The default one.
  key: 'auth',
  // Lives as long as the app.
  // Its state is small.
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

  Future<void> test_fix_escapes_a_dollar_sign() => checkFix(
    ViewModelRuleKind.aliveForeverKey,
    r'''
class Child with ViewModel {}
final other = ViewModelSpec(builder: Child.new, key: r'$child');
final $childSpec = [[ViewModelSpec(builder: Child.new, aliveForever: true)]];
''',
    r'''
class Child with ViewModel {}
final other = ViewModelSpec(builder: Child.new, key: r'$child');
final $childSpec = ViewModelSpec(builder: Child.new, key: '\$child2', aliveForever: true);
''',
  );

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

  Future<void> test_chosen_builders_and_other_spec_classes() => check('''
class Child with ViewModel {}
class Fake extends Child {}
const demo = bool.fromEnvironment('demo');
final a = ViewModelSpec<Child>(builder: demo ? () => Fake() : (() => Child()));
final b = ViewModelSpec<Child>(builder: switch (demo) {
  true => () => Fake(),
  false => () { return Child(); },
});
class ChildSpec extends ViewModelSpec<Child> {
  ChildSpec() : super(builder: () => Child());
  ChildSpec.of({required super.builder});
}
final c = ChildSpec.of(builder: () => Child());
ViewModelSpec<Child> create({required Child Function() builder}) =>
    ViewModelSpec(builder: builder);
final d = create(builder: () => Child());
mixin ChildFactory implements ViewModelFactory<Child> {
  @override
  Child build() => Child();
}
enum Flavor implements ViewModelFactory<Child> {
  prod;
  @override
  Child build() => Child();
}
''');

  Future<void> test_builders_of_other_classes() => check('''
class Child with ViewModel {}
class Widget { Widget({required Child Function() builder}); }
class Page extends Widget {
  Page() : super(builder: () => [[Child()]]);
}
final page = Widget(builder: () => [[Child()]]);
mixin Plain { Child build() => [[Child()]]; }
enum Flavor { prod; Child build() => [[Child()]]; }
final chosen = 1 > 2 ? [[Child()]] : null;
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

  // The callback that `listen` returns can remove the old listener first.
  Future<void> test_listeners_whose_callback_is_kept() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Page with ViewModelStateMixin {
  void Function()? cancel;
  final cancels = <void Function()>[];
  void didUpdateWidget(Object old) {
    final child = viewModelBinding.read(spec);
    cancel?.call();
    cancel = child.listen(onChanged: () {});
    cancels.add(child.listen(onChanged: () {}));
    cancels.addAll([child.listen(onChanged: () {})]);
    final local = (child.listen(onChanged: () {}));
    cancels.add(local);
  }
  void didChangeDependencies() {
    cancel ??= viewModelBinding.read(spec).listen(onChanged: () {});
  }
}
''');

  Future<void> test_listeners_whose_callback_is_dropped() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Page with ViewModelStateMixin {
  void didUpdateWidget(Object old) {
    final child = viewModelBinding.read(spec);
    if (old == this) [[child.listen(onChanged: () {})]];
    old == this ? [[child.listen(onChanged: () {})]] : null;
    child[[..listen(onChanged: () {})]];
  }
  void didChangeDependencies() =>
      [[viewModelBinding.read(spec).listen(onChanged: () {})]];
  void Function() get cancel =>
      [[viewModelBinding.read(spec).listen(onChanged: () {})]];
  void Function() get stop {
    return [[viewModelBinding.read(spec).listen(onChanged: () {})]];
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

  Future<void> test_primary_constructors() => check('''
class Child with ViewModel {}
class Page([[final Child child]], {[[required final Child? other]]});
class Service([[Child child]], final int count);
class Base([[final Child child]]);
class Derived(super.child) extends Base;
class Plain(final String id, final ViewModelSpec<Child> spec);
class Holder<T extends ViewModel>(final T value);
extension type Wrapper(Child child) {}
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
class Badge with ViewModelStateMixin {
  Object build(Object context) => viewModelBinding.watch(unkeyed('\$context'));
}
class Other with ViewModelStateMixin {
  Item get item => viewModelBinding.watch(unkeyed('b'));
}
Item resolve(ViewModelBinding binding, ViewModelSpecWithArg<Item, String> spec,
    String id) => binding.read(spec(id));
''');

  Future<void> test_every_file_of_a_library() => check(
    '''
part 'part.dart';
class Item with ViewModel { Item(String id); }
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
final binding = ViewModelBinding();
Item get shared => binding.read(itemSpec('a'));
class InLibrary with ViewModel {
  Item get a => viewModelBinding.read(itemSpec('a'));
  Item get b => [[viewModelBinding.read(itemSpec('b'))]];
}
''',
    part: '''
Item get sharedInPart => [[binding.read(itemSpec('b'))]];
class InPart with ViewModel {
  Item get a => viewModelBinding.read(itemSpec('a'));
  Item get b => [[viewModelBinding.read(itemSpec('b'))]];
}
''',
  );

  Future<void> test_loops_that_take_their_element_apart() => check('''
class Item with ViewModel { Item(String id); }
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
class Records with ViewModelStateMixin {
  Object build(Object context) => [
    for (final (index, id) in [(0, 'a')])
      [[viewModelBinding.watch(itemSpec('\$index\$id'))]],
  ];
}
class Entries with ViewModelStateMixin {
  final items = <String, String>{};
  Object build(Object context) => [
    for (final MapEntry(:key) in items.entries)
      [[viewModelBinding.watch(itemSpec(key))]],
  ];
}
class Counted with ViewModelStateMixin {
  Object build(Object context) => [
    for (var (i, id) = (0, 'a'); i < 2; i++)
      [[viewModelBinding.watch(itemSpec(id))]],
  ];
}
class Once with ViewModelStateMixin {
  Object build(Object context) {
    final (first, _) = ('a', 1);
    return viewModelBinding.watch(itemSpec(first));
  }
}
''');

  Future<void> test_runs_with_a_binding_of_their_own() => check('''
class Item with ViewModel { Item(String id); }
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
void setUp(void Function() callback) {}
void test(void Function() callback) {}
void main() {
  late ViewModelBinding binding;
  setUp(() => binding = ViewModelBinding());
  test(() { binding.read(itemSpec('a')); });
  test(() { binding.read(itemSpec('b')); });
  test(() {
    final id = 'c';
    binding.read(itemSpec(id));
  });
  for (final id in ['a', 'b']) {
    test(() { binding.read(itemSpec(id)); });
    final own = ViewModelBinding();
    own.read(itemSpec(id));
  }
  var replaced = ViewModelBinding();
  for (final id in ['a', 'b']) {
    replaced.read(itemSpec(id));
    replaced = ViewModelBinding();
  }
}
void load(String id) {
  final binding = ViewModelBinding();
  binding.read(itemSpec(id));
}
void loadWith(ViewModelBinding binding, String id) =>
    binding.read(itemSpec(id));
class Host {
  late ViewModelBinding binding;
  void open(String id) {
    binding = ViewModelBinding();
    binding.read(itemSpec(id));
  }
}
''');

  Future<void> test_runs_that_share_a_binding() => check('''
class Item with ViewModel { Item(String id); }
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
void setUp(void Function() callback) {}
void test(void Function() callback) {}
void main() {
  late ViewModelBinding binding;
  setUp(() => binding = ViewModelBinding());
  test(() {
    binding.read(itemSpec('a'));
    [[binding.read(itemSpec('b'))]];
    for (final id in ['a', 'b']) {
      [[binding.read(itemSpec(id))]];
    }
    ['a', 'b'].map((id) => [[binding.read(itemSpec(id))]]);
  });
  final shared = ViewModelBinding();
  test(() { shared.read(itemSpec('a')); });
  test(() { [[shared.read(itemSpec('b'))]]; });
  test(() {
    final id = 'c';
    [[shared.read(itemSpec(id))]];
  });
  ViewModelBinding? lazy;
  for (final id in ['a', 'b']) {
    lazy ??= ViewModelBinding();
    [[lazy.read(itemSpec(id))]];
  }
}
void loadTwo(ViewModelBinding binding) {
  binding.read(itemSpec('a'));
  [[binding.read(itemSpec('b'))]];
}
class Host {
  late ViewModelBinding binding;
  void init() { binding = ViewModelBinding(); }
  Item get a => binding.read(itemSpec('a'));
  Item get b => [[binding.read(itemSpec('b'))]];
  Item item(String id) => [[binding.read(itemSpec(id))]];
}
''');

  Future<void> test_bindings_that_are_replaced() => check('''
class Item with ViewModel { Item(String id); }
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
void setUp(void Function() callback) {}
void test(void Function() callback) {}
(ViewModelBinding, int) createWithId() => (ViewModelBinding(), 1);
void main() {
  late ViewModelBinding binding;
  void create() { binding = ViewModelBinding(); }
  void restart() { binding.dispose(); create(); }
  setUp(create);
  test(() {
    binding.read(itemSpec('a'));
    binding.dispose();
    binding = ViewModelBinding();
    binding.read(itemSpec('b'));
    [[binding.read(itemSpec('c'))]];
    restart();
    binding.read(itemSpec('d'));
    [[binding.read(itemSpec('e'))]];
  });
  test(() {
    for (final id in ['a', 'b']) {
      restart();
      binding.read(itemSpec(id));
    }
  });
  late ViewModelBinding destructured;
  setUp(() { (destructured, _) = createWithId(); });
  test(() { destructured.read(itemSpec('a')); });
  test(() { destructured.read(itemSpec('b')); });
}
class Host {
  late ViewModelBinding binding;
  void init() { binding = ViewModelBinding(); }
  void run() {
    init();
    binding.read(itemSpec('a'));
    init();
    binding.read(itemSpec('b'));
  }
  void open(String id) {
    init();
    binding.read(itemSpec(id));
  }
  Item get last => binding.read(itemSpec('b'));
  Item get other => [[binding.read(itemSpec('a'))]];
}
class Opened {
  late ViewModelBinding binding;
  void open() {
    binding = ViewModelBinding();
    binding.read(itemSpec('a'));
  }
  Item get later => [[binding.read(itemSpec('b'))]];
}
class Restarted {
  var binding = ViewModelBinding();
  void restart() {
    binding.read(itemSpec('a'));
    binding = ViewModelBinding();
  }
  Item get first => binding.read(itemSpec('a'));
  void open() {
    binding = ViewModelBinding();
    [[binding.read(itemSpec('b'))]];
  }
}
''');

  Future<void> test_bindings_that_are_assigned_once() => check('''
class Item with ViewModel { Item(String id); }
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
void test(void Function() callback) {}
late final ViewModelBinding app;
Item first() => app.read(itemSpec('a'));
Item second() => [[app.read(itemSpec('b'))]];
void main() {
  app = ViewModelBinding();
  late final ViewModelBinding shared;
  shared = ViewModelBinding();
  test(() { shared.read(itemSpec('a')); });
  test(() { [[shared.read(itemSpec('b'))]]; });
}
void testWith(ViewModelBinding binding) {
  test(() { binding.read(itemSpec('a')); });
  test(() { [[binding.read(itemSpec('b'))]]; });
}
''');

  Future<void> test_bindings_of_other_classes_and_libraries() async {
    newFile('$testPackageLibPath/bindings.dart', '''
import 'package:view_model/view_model.dart';
late ViewModelBinding current;
final app = ViewModelBinding();
void init() { current = ViewModelBinding(); }
class Base { final ViewModelBinding binding = ViewModelBinding(); }
''');
    await check('''
import 'bindings.dart';
void load(String id) { [[app.read(itemSpec(id))]]; }
class Item with ViewModel { Item(String id); }
final itemSpec = ViewModelSpec.arg<Item, String>(builder: Item.new);
class First extends Base { Item get item => binding.read(itemSpec('a')); }
class Second extends Base {
  Item get item => binding.read(itemSpec('b'));
  Item get other => [[binding.read(itemSpec('c'))]];
}
class Third extends Base {}
extension on First { Item get late => [[binding.read(itemSpec('b'))]]; }
extension on Third { Item get item => binding.read(itemSpec('a')); }
extension Late on Third { Item get late => [[binding.read(itemSpec('b'))]]; }
extension Any<T extends Third> on T {
  Item get any => binding.read(itemSpec('c'));
}
Item first() => current.read(itemSpec('a'));
Item second() => current.read(itemSpec('b'));
void both() {
  current.read(itemSpec('a'));
  [[current.read(itemSpec('b'))]];
}
Item third() => [[app.read(itemSpec('a'))]];
Item fourth() => [[app.read(itemSpec('b'))]];
''');
  }

  Future<void> test_type_arguments_are_part_of_the_identity() async {
    await check('''
class Box<T> with ViewModel {}
extension type UserId(String value) {}
final ints = ViewModelSpec<Box<int>>(builder: Box.new);
final texts = ViewModelSpec<Box<String>>(builder: Box.new);
final moreTexts = ViewModelSpec<Box<String>>(builder: Box.new);
final ids = ViewModelSpec<Box<UserId>>(builder: Box.new);
class Page with ViewModelStateMixin {
  Box<int> get a => viewModelBinding.read(ints);
  Box<String> get b => viewModelBinding.read(texts);
  Box<String> get c => [[viewModelBinding.read(moreTexts)]];
  Box<UserId> get d => [[viewModelBinding.read(ids)]];
}
''');
    expect(result.diagnostics.map((it) => it.message), [
      startsWith('Unkeyed Box<String> resolutions'),
      startsWith('Unkeyed Box<String> resolutions'),
    ]);
  }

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
      StateViewModelSelector(viewModel: [[watched]], selector: (it) => it),
      StateViewModelSelector(viewModel: reader, selector: (it) => it),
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
  late ViewModelBinding shared;
  void setUp() { shared = [[ViewModelBinding()]]; }
  void test() { shared.read(spec); }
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

  Future<void> test_bindings_that_a_wrapped_reference_disposes() => check('''
class Owner extends ViewModelBinding {}
class Asserted {
  ViewModelBinding? _binding;
  void start() { _binding = ViewModelBinding(); }
  void dispose() { if (_binding != null) _binding!.dispose(); }
}
class Matched {
  ViewModelBinding? _binding;
  void start() { _binding = ViewModelBinding(); }
  void dispose() { if (_binding case final binding?) binding.dispose(); }
}
class Cascaded {
  final binding = ViewModelBinding();
  void dispose() { (binding)..onUpdate()..dispose(); }
}
class Cast {
  final Object binding = ViewModelBinding();
  void dispose() => (binding as ViewModelBinding).dispose();
}
class Chosen {
  Chosen(this.parent);
  final ViewModelBinding? parent;
  final binding = ViewModelBinding();
  void dispose() => (parent ?? binding).dispose();
}
class Host {
  final binding = ViewModelBinding();
}
void close(Host host) {
  if (host case Host(:final binding)) binding.dispose();
}
''');

  Future<void> test_bindings_that_a_new_owner_gets() => check('''
class Scopes {
  final _scopes = <String, ViewModelBinding>{};
  final _sinks = <void Function(ViewModelBinding)>[];
  ViewModelBinding? _current;
  set current(ViewModelBinding value) => _current = value;
  void open(String id) {
    _scopes[id] = ViewModelBinding();
    current = ViewModelBinding();
  }
}
(ViewModelBinding, int) record() {
  final binding = ViewModelBinding();
  return (binding, 1);
}
ViewModelBinding either(ViewModelBinding? parent, bool own) {
  final binding = ViewModelBinding();
  return own ? binding : parent!;
}
ViewModelBinding cascade() {
  final binding = ViewModelBinding();
  return binding..onUpdate();
}
Iterable<ViewModelBinding> generate() sync* {
  final binding = ViewModelBinding();
  yield binding;
}
List<ViewModelBinding?> collect(bool flag) {
  final a = ViewModelBinding();
  final b = ViewModelBinding();
  final ViewModelBinding? c = ViewModelBinding();
  return [if (flag) a, for (var i = 0; i < 1; i++) b, ?c];
}
void Function() match(Object? key) {
  final binding = ViewModelBinding();
  switch (binding) { case final it: return it.dispose; }
}
''');

  Future<void> test_uses_that_dispose_nothing() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
class Host {
  /// Resolves through [binding].
  Host() : binding = ViewModelBinding();
  ViewModelBinding? binding;
  void start() { binding = [[ViewModelBinding()]]; }
  void use(bool flag, ViewModelBinding other) {
    if (binding == null || binding is! ViewModelBinding) return;
    binding!.read(spec);
    binding?..onUpdate()..read(spec);
    (flag ? binding! : other).read(spec);
    print('\$binding \${binding.hashCode}');
    binding = null;
    binding ??= other;
  }
}
''');

  Future<void> test_field_of_another_library() async {
    newFile('$testPackageLibPath/page.dart', '''
import 'package:view_model/view_model.dart';
class Page {
  ViewModelBinding? binding;
  void dispose() => binding?.dispose();
}
''');
    await check('''
import 'page.dart';
void open(Page page) { page.binding = ViewModelBinding(); }
''');
  }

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
  final _field = [[ViewModelSpec(builder: Child.new)]];
}
''';
    await checkFix(ViewModelRuleKind.temporarySpec, source, '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  static final _field = ViewModelSpec(builder: Child.new);
}
''');
  }

  Future<void> test_fix_makes_instance_field_static_2() async {
    const source = '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  final _field = [[ViewModelSpec(builder: Child.new)]];
}
''';
    await checkFix(ViewModelRuleKind.temporarySpec, source, null, fix: 1);
  }

  Future<void> test_fix_makes_instance_field_static_3() async {
    await checkFix(ViewModelRuleKind.temporarySpec, '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  Child create() => Child();
  late final _field = [[ViewModelSpec(builder: create)]];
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
  Child get child => viewModelBinding.read(_spec);
  int get hash => _spec.hashCode;
  void init() => viewModelBinding.listen(_spec, onChanged: () => print(_spec));
}
class SubPage extends Page {
  SubPage() : super(1);
}
class Other {
  final Object _spec;
  Other(this._spec);
}
class SubOther extends Other {
  SubOther() : super(1);
  @override
  Object get _spec => super._spec;
}
Object read(Other other) => other._spec;
''';
    return checkFix(
      ViewModelRuleKind.temporarySpec,
      library('final _spec = [[ViewModelSpec(builder: create)]]'),
      library('static final _spec = ViewModelSpec(builder: create)'),
    );
  }

  // A static field is shared by all objects, and only its own class can use its
  // plain name. A field that refers to a top-level spec has no such limits.
  // Another library can use the field of `Public`.
  Future<void>
  test_fix_extracts_the_spec_of_a_field_that_cannot_be_static() async {
    await check('''
class Child with ViewModel {}
final otherSpec = ViewModelSpec(builder: Child.new);
class Public {
  final spec = [[ViewModelSpec(builder: Child.new)]];
}
class Read {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
Object read(Read page) => page._spec;
class ReadByThis {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
  Object get again => this._spec;
}
class ReadByOther {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
  bool isLike(ReadByOther other) => other._spec == _spec;
}
class Matched {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
Object? match(Object page) => switch (page) {
  Matched(:final _spec) => _spec,
  _ => null,
};
class Assigned {
  ViewModelSpec<Child> _spec = [[ViewModelSpec(builder: Child.new)]];
  void replace() => _spec = otherSpec;
}
class SetByParameter {
  ViewModelSpec<Child> _spec = [[ViewModelSpec(builder: Child.new)]];
  SetByParameter(this._spec);
}
class SetByInitializer {
  ViewModelSpec<Child> _spec = [[ViewModelSpec(builder: Child.new)]];
  SetByInitializer() : _spec = otherSpec;
}
class Base {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
class Derived extends Base {
  Object get again => _spec;
}
mixin Mixed {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
class Mixing with Mixed {
  Object get again => _spec;
}
class Extended {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
extension on Extended {
  Object get again => _spec;
}
abstract class Template {
  ViewModelSpec<Child> get _spec;
}
class Overriding extends Template {
  @override
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
class Overridden {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
class Special extends Overridden {
  @override
  final _spec = otherSpec;
}
class OverriddenByMixin {
  final _spec = [[ViewModelSpec(builder: Child.new)]];
}
mixin SpecialMixin on OverriddenByMixin {
  @override
  final _spec = otherSpec;
}
class Several {
  final _spec = [[ViewModelSpec(builder: Child.new)]], name = 'several';
}
''');
    const kind = ViewModelRuleKind.temporarySpec;
    expect(await applyFixes(kind, result), everyElement(isNull));
    for (final fixed in await applyFixes(kind, result, fix: 1)) {
      expect(fixed, contains('spec = _childSpec'));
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
  Future<void> test_fix_leaves_the_comments_behind_a_member_1() => checkFix(
    ViewModelRuleKind.temporarySpec,
    '''
class Child with ViewModel {}
final binding = ViewModelBinding();
Child get child => binding.read([[ViewModelSpec(builder: Child.new)]]); /* a */ // b

/// The next one.
final next = 1;
''',
    '''
class Child with ViewModel {}
final binding = ViewModelBinding();
Child get child => binding.read(_childSpec); /* a */ // b

final ViewModelSpec<Child> _childSpec = ViewModelSpec(builder: Child.new);

/// The next one.
final next = 1;
''',
    fix: 1,
  );

  Future<void> test_fix_leaves_the_comments_behind_a_member_2() => checkFix(
    ViewModelRuleKind.temporarySpec,
    '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  Child get child => viewModelBinding.read([[ViewModelSpec(builder: Child.new)]]);
} // Page
// The end.''',
    '''
class Child with ViewModel {}
class Page with ViewModelStateMixin {
  Child get child => viewModelBinding.read(_childSpec);
} // Page

final ViewModelSpec<Child> _childSpec = ViewModelSpec(builder: Child.new);
// The end.''',
    fix: 1,
  );

  Future<void> test_fix_extracts_a_builder_with_its_own_names() => checkFix(
    ViewModelRuleKind.temporarySpec,
    '''
class Child with ViewModel { Child(int id); }
final binding = ViewModelBinding();
Child get child => binding.read([[ViewModelSpec(builder: () {
  final (id, _) = (1, 2);
  T same<T>(T value) => value;
  try { return Child(same(id)); } catch (error) { throw Exception(error); }
})]]);
''',
    '''
class Child with ViewModel { Child(int id); }
final binding = ViewModelBinding();
Child get child => binding.read(_childSpec);

final ViewModelSpec<Child> _childSpec = ViewModelSpec(builder: () {
  final (id, _) = (1, 2);
  T same<T>(T value) => value;
  try { return Child(same(id)); } catch (error) { throw Exception(error); }
});
''',
    fix: 1,
  );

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

  // The type parameter does not reach the new variable.
  Future<void> test_fix_extracts_a_spec_of_a_type_that_the_class_hides() =>
      checkFix(
        ViewModelRuleKind.temporarySpec,
        '''
class Child with ViewModel {}
Child create() => Child();
class Page<Child> with ViewModelStateMixin {
  void init() {
    final child = viewModelBinding.read([[ViewModelSpec(builder: create)]]);
    print(child);
  }
}
''',
        '''
class Child with ViewModel {}
Child create() => Child();
class Page<Child> with ViewModelStateMixin {
  void init() {
    final child = viewModelBinding.read(_childSpec);
    print(child);
  }
}

final ViewModelSpec<Child> _childSpec = ViewModelSpec(builder: create);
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

  Future<void> test_replacements_of_a_stable_spec() => check('''
class Child with ViewModel {}
final spec = ViewModelSpec(builder: Child.new);
Future<void> main() async {
  final restore = spec.overrideWith(ViewModelSpec(builder: Child.new));
  restore();
  await spec.runWithOverride(ViewModelSpec(builder: Child.new), () async {
    ViewModelBinding().read([[ViewModelSpec(builder: Child.new)]]);
  });
  final fake = [[ViewModelSpec(builder: Child.new)]];
  spec.setProxy(fake);
}
''');

  Future<void> test_specs_that_an_initializer_chooses() => check('''
class Child with ViewModel {}
class Box<T> with ViewModel {}
const demo = bool.fromEnvironment('demo');
final either = demo
    ? ViewModelSpec(builder: Child.new)
    : (ViewModelSpec(builder: Child.new));
final proxied = ViewModelSpec(builder: Child.new)
  ..setProxy(ViewModelSpec(builder: Child.new));
ViewModelSpec<Box<T>> boxSpec<T>() => demo
    ? ViewModelSpec<Box<T>>(builder: Box.new)
    : ViewModelSpec<Box<T>>(builder: Box.new);
class Specs {
  static final child = switch (demo) {
    true => ViewModelSpec(builder: Child.new),
    false => either,
  };
  final field = demo ? [[ViewModelSpec(builder: Child.new)]] : either;
}
ViewModelSpec<Child> create() =>
    demo ? [[ViewModelSpec(builder: Child.new)]] : either;
void main() {
  final local = [[ViewModelSpec(builder: Child.new)]]..build();
  ViewModelBinding().read(local);
}
''');
}

@reflectiveTest
class SpecTypeMismatchTest extends _ViewModelTest {
  @override
  String get analysisRule => 'view_model_spec_type_mismatch';

  Future<void> test_type_parameters_whose_bounds_form_a_cycle() =>
      checkErrorsOnly('''
class Page<V extends V> with ViewModelStateMixin {
  V first(V value) => value;
  V second(V value) { return first(value); }
}
class Pair<A extends B, B extends A> {
  A first(A value) { final copy = value; return copy; }
}
''');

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

  // Here, `VM` is the type parameter of the method.
  Future<void> test_fix_skips_a_hidden_type_parameter() =>
      checkFix(ViewModelRuleKind.specTypeMismatch, '''
class Auth with ViewModel {}
abstract class Base<VM extends Auth> with ViewModelStateMixin {
  ViewModelFactory<VM> get spec;
  Auth find<VM extends Auth>() => [[viewModelBinding.watch(spec)]];
}
''', null);

  // By default, the builder writes the bound of most of these.
  Future<void> test_fix_writes_the_type_parameter_of_any_declaration() async {
    await check('''
class Auth with ViewModel {}
mixin InMixin<VM extends Auth> {
  Auth find(ViewModelBinding binding, ViewModelFactory<VM> spec) =>
      [[binding.read(spec)]];
}
extension InExtension<VM extends Auth> on ViewModelFactory<VM> {
  Auth find(ViewModelBinding binding) => [[binding.read(this)]];
}
extension type InExtensionType<VM extends Auth>(ViewModelFactory<VM> spec) {
  Auth find(ViewModelBinding binding) => [[binding.read(spec)]];
}
enum InEnum<VM extends Auth> {
  one<Auth>();
  Auth find(ViewModelBinding binding, ViewModelFactory<VM> spec) =>
      [[binding.read(spec)]];
}
Auth inFunction<VM extends Auth>(
  ViewModelBinding binding, ViewModelFactory<VM> spec) {
  Auth inner() => [[binding.read(spec)]];
  return inner();
}
Object inLocalFunction(ViewModelBinding binding) {
  Auth find<VM extends Auth>(ViewModelFactory<VM> spec) =>
      [[binding.read(spec)]];
  return find;
}
Auth Function<T extends Auth>(ViewModelFactory<T>) inClosure(
  ViewModelBinding binding) =>
    <VM extends Auth>(ViewModelFactory<VM> spec) => [[binding.read(spec)]];
''');
    for (final fixed in await applyFixes(
      ViewModelRuleKind.specTypeMismatch,
      result,
    )) {
      expect(fixed, contains('read<VM>('));
      await checkCompiles(fixed!);
    }
  }

  Future<void> test_fix_writes_the_class_around_the_call() => checkFix(
    ViewModelRuleKind.specTypeMismatch,
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {
  Auth get other => [[viewModelBinding.read(authSpec)]];
}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
''',
    '''
class Auth with ViewModel {}
class AuthImpl extends Auth {
  Auth get other => viewModelBinding.read<AuthImpl>(authSpec);
}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
''',
  );

  Future<void> test_fix_skips_a_hidden_type() =>
      checkAround(_typeParameters, name: 'AuthImpl', type: null);

  Future<void> test_fix_writes_a_type_that_nothing_hides() =>
      checkAround(_typeParameters, name: 'Other', type: 'AuthImpl');

  /// Calls inside each kind of declaration that has type parameters.
  static const _typeParameters = '''
import 'auth.dart';
class InClass<NAME> with ViewModelStateMixin {
  Auth find() => [[viewModelBinding.read(authSpec)]];
}
class InMethod with ViewModelStateMixin {
  Auth find<NAME>() => [[viewModelBinding.read(authSpec)]];
}
Auth inFunction<NAME>(ViewModelBinding binding) => [[binding.read(authSpec)]];
void inLocalFunction(ViewModelBinding binding) {
  Auth find<NAME>() => [[binding.read(authSpec)]];
  find();
}
Auth Function<T>() inClosure(ViewModelBinding binding) =>
    <NAME>() => [[binding.read(authSpec)]];
''';

  Future<void> test_fix_skips_a_hidden_prefix() =>
      checkAround(_members, name: 'auth', type: null);

  Future<void> test_fix_writes_a_prefix_that_nothing_hides() =>
      checkAround(_members, name: 'other', type: 'auth.AuthImpl');

  /// Calls next to each kind of declaration that can have the name of a prefix.
  static const _members = '''
import 'auth.dart' show Auth, authSpec;
import 'auth.dart' as auth show AuthImpl;
auth.AuthImpl? used;
class Getter with ViewModelStateMixin {
  int get NAME => 0;
  Auth find() => [[viewModelBinding.read(authSpec)]];
}
class Setter with ViewModelStateMixin {
  set NAME(int value) {}
  Auth find() => [[viewModelBinding.read(authSpec)]];
}
class Method with ViewModelStateMixin {
  void NAME() {}
  Auth find() => [[viewModelBinding.read(authSpec)]];
}
class Field with ViewModelStateMixin {
  static const NAME = 0;
  Auth find() => [[viewModelBinding.read(authSpec)]];
}
enum Constant {
  NAME;
  Auth find(ViewModelBinding binding) => [[binding.read(authSpec)]];
}
extension Extension on ViewModelBinding {
  int get NAME => 0;
  Auth find() => [[this.read(authSpec)]];
}
extension type Representation(int NAME) {
  Auth find(ViewModelBinding binding) => [[binding.read(authSpec)]];
}
Auth parameter(ViewModelBinding binding, int NAME) =>
    [[binding.read(authSpec)]];
Auth variable(ViewModelBinding binding) {
  final NAME = 0;
  return [[binding.read(authSpec)]];
}
Auth localFunction(ViewModelBinding binding) {
  void NAME() {}
  return [[binding.read(authSpec)]];
}
List<Auth> loop(ViewModelBinding binding) => [
  for (final NAME in [0]) [[binding.read(authSpec)]],
];
Auth? pattern(ViewModelBinding binding, Object value) => switch (value) {
  int NAME => [[binding.read(authSpec)]],
  _ => null,
};
Auth? caught(ViewModelBinding binding) {
  try {
    return null;
  } catch (NAME) {
    return [[binding.read(authSpec)]];
  }
}
''';

  /// Fixes the calls in [source], where the declarations around them have
  /// [name], and expects them to write [type], or no edit when it is null.
  Future<void> checkAround(
    String source, {
    required String name,
    required String? type,
  }) async {
    newFile('$testPackageLibPath/auth.dart', '''
import 'package:view_model/view_model.dart';
class Auth with ViewModel {}
class AuthImpl extends Auth {}
final authSpec = ViewModelSpec(builder: AuthImpl.new);
''');
    await check(source.replaceAll('NAME', name));
    for (final fixed in await applyFixes(
      ViewModelRuleKind.specTypeMismatch,
      result,
    )) {
      if (type == null) {
        expect(fixed, isNull);
      } else {
        expect(fixed, contains('read<$type>(authSpec)'));
        await checkCompiles(fixed!);
      }
    }
  }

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
