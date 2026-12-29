import 'package:source_gen_test/source_gen_test.dart';
import 'package:test/test.dart';
import 'package:view_model_annotation/view_model_annotation.dart';
import 'package:view_model_annotation/view_model_annotation.dart' as vm;
import 'package:view_model_generator/src/spec_generator.dart';

import 'models.dart' as models show Loader, Repo;

// 1. Test no-args constructor
@ShouldGenerate(r'''
final noArgsSpec = ViewModelSpec<NoArgs>(builder: () => NoArgs());
''')
@genSpec
class NoArgs {
  NoArgs();
}

// 2. Test constructor with args (ensure fix works: String? name -> String name)
@ShouldGenerate(r'''
final oneArgSpec = ViewModelSpec.arg<OneArg, String>(
  builder: (String name) => OneArg(name),
);
''')
@genSpec
class OneArg {
  final String name;

  OneArg(this.name);
}

// 3. Test named args (verify isRequiredNamed logic)
@ShouldGenerate(r'''
final namedArgSpec = ViewModelSpec.arg<NamedArg, int>(
  builder: (int id) => NamedArg(id: id),
);
''')
@genSpec
class NamedArg {
  final int id;

  NamedArg({required this.id});
}

// 4. Test ignoring named constructors, only take main constructor
// (verify unnamedConstructor fix).
@ShouldGenerate(r'''
final mainCtorSpec = ViewModelSpec<MainCtor>(builder: () => MainCtor());
''')
@genSpec
class MainCtor {
  MainCtor(); // Main constructor

  MainCtor.other(); // Named constructor, should be ignored
}

@ShouldGenerate(r'''
final vmWithArg2Spec = ViewModelSpec.arg2<VmWithArg2, String, int>(
  builder: (String name, int age) => VmWithArg2(name, age),
);
''')
@genSpec
class VmWithArg2 {
  final String name;
  final int age;

  VmWithArg2(this.name, this.age); // Main constructor
}

// 6. Required super parameters must be supplied to the subclass constructor.
@ShouldGenerate(r'''
final postSpec = ViewModelSpec.arg2<PostViewModel, int, String>(
  builder: (int state, String args) => PostViewModel(state: state, args: args),
);
''')
@genSpec
class PostViewModel extends _BaseVM {
  final String args;
  PostViewModel({required super.state, required this.args});
}

class _BaseVM {
  final int state;
  _BaseVM({required this.state});
}

@ShouldGenerate(r'''
final positionalChildSpec = ViewModelSpec.arg2<PositionalChild, int, String>(
  builder: (int state, String label) => PositionalChild(state, label),
);
''')
@genSpec
class PositionalChild extends _PositionalBase {
  PositionalChild(super.state, this.label);

  final String label;
}

class _PositionalBase {
  _PositionalBase(this.state);

  final int state;
}

@ShouldGenerate(r'''
final optionalChildSpec = ViewModelSpec.arg<OptionalChild, String>(
  builder: (String label) => OptionalChild(label: label),
);
''')
@genSpec
class OptionalChild extends _BaseVM {
  OptionalChild({super.state = 0, required this.label});

  final String label;
}

// 7. StateViewModel special case: auto compute state via fromArgs
@ShouldGenerate(r'''
final feedSpec = ViewModelSpec.arg3<FeedViewModel, FeedState, Repository, int>(
  builder: (FeedState state, Repository repo, int page) =>
      FeedViewModel(state: state, repo: repo, page: page),
);
''')
@genSpec
class FeedViewModel extends StateViewModel<FeedState> {
  final Repository repo;
  final int page;

  FeedViewModel(
      {required FeedState state, required this.repo, required this.page})
      : super(state);
}

class StateViewModel<S> {
  final S state;
  StateViewModel(this.state);
}

class Repository {}

class FeedState {
  static FeedState fromArgs(Repository repo, int page) => FeedState();
}

// 8. A spec factory can supply the constructor's required parent state.
@ShouldGenerate(r'''
final aSpec = ViewModelSpec.arg<A, P>(builder: (P p) => A.spec(p: p));
''')
@genSpec
class A extends Base {
  final P p;
  A({required super.s, required this.p});
  factory A.spec({required P p}) => A(s: 0, p: p);
}

class Base {
  final int s;
  Base({required this.s});
}

class P {
  final String id = '';
  final String name = '';
}

// 9. key/tag templates with args
@ShouldGenerate(r'''
final bSpec = ViewModelSpec.arg<B, P>(
  builder: (P p) => B(p: p),
  key: (P p) => 'kp-$p',
  tag: (P p) => 'tg-$p',
);
''')
@GenSpec(key: r'kp-$p', tag: r'tg-$p')
class B {
  final P p;
  B({required this.p});
}

// 10. key/tag templates with nested interpolation
@ShouldGenerate(r'''
final b2Spec = ViewModelSpec.arg<B2, P>(
  builder: (P p) => B2(p: p),
  key: (P p) => '${p.id}',
  tag: (P p) => '${p.name}',
);
''')
@GenSpec(key: r'${p.id}', tag: r'${p.name}')
class B2 {
  final P p;
  B2({required this.p});
}

// (removed duplicate B3 block; see test 11 below)

@ShouldGenerate(r'''
final feedVM2Spec = ViewModelSpec.arg3<FeedVM2, FeedState, Repository, int>(
  builder: (FeedState state, Repository repo, int page) =>
      FeedVM2(state: state, repo: repo, page: page),
);
''')
@genSpec
class FeedVM2 extends StateViewModel<FeedState> {
  final Repository repo;
  final int page;

  FeedVM2({required FeedState state, required this.repo, required this.page})
      : super(state);
  factory FeedVM2.create(Repository repo, int page) =>
      FeedVM2(state: FeedState.fromArgs(repo, page), repo: repo, page: page);
}

Future<void> main() async {
  if (const bool.fromEnvironment('dart.library.ui')) {
    test(
      'view_model_generator source_gen tests require dart test',
      () {},
      skip: 'source_gen_test relies on Isolate.packageConfig, which flutter '
          'test does not support.',
    );
    return;
  }

  // 1. Get reader, read all files under test/src
  final reader = await initializeLibraryReaderForDirectory(
    'test',
    'view_model_generator_test.dart',
  );

  // 2. Run tests
  initializeBuildLogTracking();

  testAnnotatedElements<GenSpec>(
    reader,
    const ViewModelSpecGenerator(), // Instantiate your Generator
  );
}

// 11. key const Object + tag with interpolation for arg builder
@ShouldGenerate(r'''
final b3Spec = ViewModelSpec.arg<B3, P>(
  builder: (P p) => B3(p: p),
  key: (P p) => const Object(),
  tag: (P p) => '${p.name}',
);
''')
@GenSpec(key: const Object(), tag: r'${p.name}')
class B3 {
  final P p;
  B3({required this.p});
}

// 12. tag constant Object for single-arg builder
@ShouldGenerate(r'''
final cSpec = ViewModelSpec.arg<C, P>(
  builder: (P p) => C(p: p),
  tag: (P p) => const Object(),
);
''')
@GenSpec(tag: const Object())
class C {
  final P p;
  C({required this.p});
}

// 13. key closure + tag constant Object
@ShouldGenerate(r'''
final dSpec = ViewModelSpec.arg<D, P>(
  builder: (P p) => D(p: p),
  key: (P p) => '${p.id}',
  tag: (P p) => const Object(),
);
''')
@GenSpec(key: r'${p.id}', tag: const Object())
class D {
  final P p;
  D({required this.p});
}

// 14. no-arg spec with constant key/tag
@ShouldGenerate(r'''
final eSpec = ViewModelSpec<E>(
  builder: () => E(),
  key: 'fixed',
  tag: const Object(),
);
''')
@GenSpec(key: 'fixed', tag: const Object())
class E {
  E();
}

// 15. arg2 spec, constant tag
@ShouldGenerate(r'''
final fSpec = ViewModelSpec.arg2<F, P, int>(
  builder: (P p, int n) => F(p, n),
  tag: (P p, int n) => const Object(),
);
''')
@GenSpec(tag: const Object())
class F {
  final P p;
  final int n;
  F(this.p, this.n);
}

// 16. Expr for expression unwrapping to non-string
@ShouldGenerate(r'''
final gSpec = ViewModelSpec.arg<G, Repository>(
  builder: (Repository repo) => G(repo: repo),
  key: (Repository repo) => repo,
  tag: (Repository repo) => repo.id,
);
''')
@GenSpec(key: Expression('repo'), tag: Expression('repo.id'))
class G {
  final Repository repo;
  G({required this.repo});
}

// 17. Mixed: string literal for key/tag, no Expr needed
@ShouldGenerate(r'''
final hSpec = ViewModelSpec.arg<H, P>(
  builder: (P p) => H(p: p),
  key: (P p) => '${p.id}',
  tag: (P p) => 'user_key',
);
''')
@GenSpec(key: r'${p.id}', tag: 'user_key')
class H {
  final P p;
  H({required this.p});
}

// 18. arg2 with Expr for id/page
@ShouldGenerate(r'''
final i2Spec = ViewModelSpec.arg2<I2, String, int>(
  builder: (String id, int page) => I2(id, page),
  key: (String id, int page) => id,
  tag: (String id, int page) => page,
);
''')
@GenSpec(key: Expression('id'), tag: Expression('page'))
class I2 {
  final String id;
  final int page;
  I2(this.id, this.page);
}

// 19. constants: number/bool
@ShouldGenerate(r'''
final kSpec = ViewModelSpec.arg<K, P>(
  builder: (P p) => K(p: p),
  key: (P p) => 123,
  tag: (P p) => true,
);
''')
@GenSpec(key: 123, tag: true)
class K {
  final P p;
  K({required this.p});
}

// 20. null tag
@ShouldGenerate(r'''
final nSpec = ViewModelSpec.arg<N, P>(
  builder: (P p) => N(p: p),
  tag: (P p) => null,
);
''')
@GenSpec(tag: null)
class N {
  final P p;
  N({required this.p});
}

// 21. complex Expr method call
@ShouldGenerate(r'''
final mSpec = ViewModelSpec.arg2<M, Repository, int>(
  builder: (Repository repo, int page) => M(repo: repo, page: page),
  key: (Repository repo, int page) => repo.compute(page),
  tag: (Repository repo, int page) => 'ok',
);
''')
@GenSpec(key: Expression('repo.compute(page)'), tag: 'ok')
class M {
  final Repository repo;
  final int page;
  M({required this.repo, required this.page});
}

// 22. Singleton mode - REMOVED (deprecated)
@ShouldGenerate(r'''
final singletonVMSpec = ViewModelSpec<SingletonVM>(
  builder: () => SingletonVM(),
);
''')
@GenSpec()
class SingletonVM {
  SingletonVM();
}

// 23. Singleton mode with explicit key - REMOVED (deprecated)
@ShouldGenerate(r'''
final singletonWithKeyVMSpec = ViewModelSpec<SingletonWithKeyVM>(
  builder: () => SingletonWithKeyVM(),
  key: 'MyKey',
);
''')
@GenSpec(key: 'MyKey')
class SingletonWithKeyVM {
  SingletonWithKeyVM();
}

// 24. Singleton mode with args - REMOVED (deprecated)
@ShouldGenerate(r'''
final singletonArgVMSpec = ViewModelSpec.arg<SingletonArgVM, int>(
  builder: (int id) => SingletonArgVM(id),
);
''')
@GenSpec()
class SingletonArgVM {
  final int id;
  SingletonArgVM(this.id);
}

// 25. factory with no args (spec) should be used if present
@ShouldGenerate(r'''
final islandSpec = ViewModelSpec<IslandViewModel>(
  builder: () => IslandViewModel.spec(),
);
''')
@GenSpec()
class IslandViewModel extends StateViewModel<IslandViewModelState> {
  IslandViewModel({required IslandViewModelState state}) : super(state);

  factory IslandViewModel.spec() {
    return IslandViewModel(state: IslandViewModelState());
  }
}

class IslandViewModelState {}

@ShouldGenerate(r'''
final nullArgSpec = ViewModelSpec.arg<NullArg, int?>(
  builder: (int? id) => NullArg(id: id),
);
''')
@genSpec
class NullArg {
  final int? id;

  NullArg({required this.id});
}

@ShouldGenerate(r'''
final nullArg2Spec = ViewModelSpec.arg3<NullArg2, int?, String?, int>(
  builder: (int? id, String? name, int age) =>
      NullArg2.spec(id: id, name: name, age: age),
);
''')
@genSpec
class NullArg2 {
  final int? id;
  NullArg2({this.id});
  factory NullArg2.spec({int? id, String? name, required int age}) =>
      NullArg2(id: id);
}

// 26. aliveForever with Arg1
@ShouldGenerate(r'''
final liveForeverArg1Spec = ViewModelSpec.arg<LiveForeverArg1, int>(
  builder: (int id) => LiveForeverArg1(id),
  key: (int id) => id,
  aliveForever: (int id) => true,
);
''')
@GenSpec(key: Expression('id'), aliveForever: true)
class LiveForeverArg1 {
  final int id;
  LiveForeverArg1(this.id);
}

// 27. aliveForever with Arg2
@ShouldGenerate(r'''
final liveForeverArg2Spec = ViewModelSpec.arg2<LiveForeverArg2, int, String>(
  builder: (int id, String name) => LiveForeverArg2(id, name),
  key: (int id, String name) => id,
  aliveForever: (int id, String name) => true,
);
''')
@GenSpec(key: Expression('id'), aliveForever: true)
class LiveForeverArg2 {
  final int id;
  final String name;
  LiveForeverArg2(this.id, this.name);
}

// 28. aliveForever with Arg3
@ShouldGenerate(r'''
final liveForeverArg3Spec =
    ViewModelSpec.arg3<LiveForeverArg3, int, String, bool>(
      builder: (int id, String name, bool active) =>
          LiveForeverArg3(id, name, active),
      key: (int id, String name, bool active) => id,
      aliveForever: (int id, String name, bool active) => true,
    );
''')
@GenSpec(key: Expression('id'), aliveForever: true)
class LiveForeverArg3 {
  final int id;
  final String name;
  final bool active;
  LiveForeverArg3(this.id, this.name, this.active);
}

// 29. aliveForever with Arg4
@ShouldGenerate(r'''
final liveForeverArg4Spec =
    ViewModelSpec.arg4<LiveForeverArg4, int, String, bool, double>(
      builder: (int id, String name, bool active, double score) =>
          LiveForeverArg4(id, name, active, score),
      key: (int id, String name, bool active, double score) => id,
      aliveForever: (int id, String name, bool active, double score) => true,
    );
''')
@GenSpec(key: Expression('id'), aliveForever: true)
class LiveForeverArg4 {
  final int id;
  final String name;
  final bool active;
  final double score;
  LiveForeverArg4(this.id, this.name, this.active, this.score);
}

@ShouldThrow(
  '@GenSpec(aliveForever: true) requires an explicit non-null key.',
)
@GenSpec(aliveForever: true)
class InvalidUnkeyedAliveForever {
  InvalidUnkeyedAliveForever();
}

// 30. plain string literals keep escapes valid in generated code
@ShouldGenerate(r'''
final escapedLiteralSpec = ViewModelSpec<EscapedLiteral>(
  builder: () => EscapedLiteral(),
  key: 'C:\\temp\\it\'s',
  tag: 'line1\nline2',
);
''')
@GenSpec(key: 'C:\\temp\\it\'s', tag: 'line1\nline2')
class EscapedLiteral {
  EscapedLiteral();
}

const sharedKeyTemplate = r'${p.id}';
const sharedEscapedTagTemplate = r'prefix\${p.name}';
const escapedLiteralKeyTemplate = 'price \$value';

// 31. raw template strings preserve interpolation and literal backslashes
@ShouldGenerate(r'''
final escapedTemplateSpec = ViewModelSpec.arg<EscapedTemplate, P>(
  builder: (P p) => EscapedTemplate(p: p),
  key: (P p) => '${p.id}\\n',
  tag: (P p) => 'prefix\\\${p.name}',
);
''')
@GenSpec(key: r'${p.id}\n', tag: r'prefix\${p.name}')
class EscapedTemplate {
  final P p;
  EscapedTemplate({required this.p});
}

// 32. const string references preserve template semantics
@ShouldGenerate(r'''
final constTemplateSpec = ViewModelSpec.arg<ConstTemplate, P>(
  builder: (P p) => ConstTemplate(p: p),
  key: (P p) => '${p.id}',
  tag: (P p) => 'prefix\\\${p.name}',
);
''')
@GenSpec(key: sharedKeyTemplate, tag: sharedEscapedTagTemplate)
class ConstTemplate {
  final P p;
  ConstTemplate({required this.p});
}

// 33. const string references keep escaped literal dollars escaped
@ShouldGenerate(r'''
final constLiteralDollarSpec = ViewModelSpec.arg<ConstLiteralDollar, P>(
  builder: (P p) => ConstLiteralDollar(p: p),
  key: (P p) => 'price \$value',
);
''')
@GenSpec(key: escapedLiteralKeyTemplate)
class ConstLiteralDollar {
  final P p;
  ConstLiteralDollar({required this.p});
}

@ShouldGenerate(r'''
final prefixedSpecSpec = ViewModelSpec.arg<PrefixedSpec, P>(
  builder: (P p) => PrefixedSpec(p: p),
  key: (P p) => '${p.id}',
  tag: (P p) => '${p.name}',
);
''')
@vm.GenSpec(key: r'${p.id}', tag: r'${p.name}')
class PrefixedSpec {
  final P p;
  PrefixedSpec({required this.p});
}

@ShouldGenerate(r'''
ViewModelSpecWithArg<GenericBoxViewModel<T>, T> genericBoxSpec<T>() {
  return ViewModelSpec.arg<GenericBoxViewModel<T>, T>(
    builder: (T value) => GenericBoxViewModel<T>(value),
  );
}
''')
@GenSpec()
class GenericBoxViewModel<T> {
  final T value;
  GenericBoxViewModel(this.value);
}

@ShouldGenerate(r'''
final commaConstSpec = ViewModelSpec<CommaConst>(
  builder: () => CommaConst(),
  key: const {'id': 1, 'page': 2},
  tag: const [1, 2],
);
''')
@GenSpec(key: const {'id': 1, 'page': 2}, tag: const [1, 2])
class CommaConst {
  CommaConst();
}

// 34. types from an import with a prefix keep the prefix
@ShouldGenerate(r'''
final prefixedTypesSpec =
    ViewModelSpec.arg2<PrefixedTypes, models.Repo, List<models.Repo?>>(
      builder: (models.Repo repo, List<models.Repo?> others) =>
          PrefixedTypes(repo, others: others),
      key: (models.Repo repo, List<models.Repo?> others) => '${repo.id}',
    );
''')
@GenSpec(key: r'${repo.id}')
class PrefixedTypes {
  final models.Repo repo;
  final List<models.Repo?> others;
  PrefixedTypes(this.repo, {required this.others});
}

@ShouldGenerate(r'''
ViewModelSpecWithArg<PrefixedBoundViewModel<T>, T>
prefixedBoundSpec<T extends models.Repo>() {
  return ViewModelSpec.arg<PrefixedBoundViewModel<T>, T>(
    builder: (T repo) => PrefixedBoundViewModel<T>(repo),
  );
}
''')
@genSpec
class PrefixedBoundViewModel<T extends models.Repo> {
  final T repo;
  PrefixedBoundViewModel(this.repo);
}

typedef RepoMap = Map<String, models.Repo>;

@ShouldGenerate(r'''
final typedefSpec = ViewModelSpec.arg<TypedefViewModel, RepoMap>(
  builder: (RepoMap repos) => TypedefViewModel(repos),
);
''')
@genSpec
class TypedefViewModel {
  final RepoMap repos;
  TypedefViewModel(this.repos);
}

// The library cannot name `LoadRepo`, the type that `Loader` declares.
@ShouldGenerate(r'''
final repoLoaderSpec =
    ViewModelSpec.arg<RepoLoaderViewModel, models.Repo Function(String)>(
      builder: (models.Repo Function(String) load) =>
          RepoLoaderViewModel(load: load),
    );
''')
@genSpec
class RepoLoaderViewModel extends models.Loader {
  RepoLoaderViewModel({required super.load});
}

// 35. the code of an interpolation is copied as it is
@ShouldGenerate(r'''
final quotedInterpolationSpec =
    ViewModelSpec.arg<QuotedInterpolation, Map<String, String>>(
      builder: (Map<String, String> params) => QuotedInterpolation(params),
      key: (Map<String, String> params) => 'user-${params['id']}',
      tag: (Map<String, String> params) =>
          'it\'s ${params['a}'] ?? '\'${params.length}}'}!',
    );
''')
@GenSpec(
    key: r"user-${params['id']}",
    tag: r"it's ${params['a}'] ?? '\'${params.length}}'}!")
class QuotedInterpolation {
  final Map<String, String> params;
  QuotedInterpolation(this.params);
}

// 36. a string or a brace inside an interpolation does not end it
@ShouldGenerate(r"""
final nestedInterpolationSpec =
    ViewModelSpec.arg<NestedInterpolation, Map<String, String>>(
      builder: (Map<String, String> params) => NestedInterpolation(params),
      key: (Map<String, String> params) =>
          '${params['a'] ?? '${params['b}']}'}\'s ${{'x': 1}['x']}',
      tag: (Map<String, String> params) =>
          '${params[r'\']}\'s ${params['''a'}''']}\'s',
    );
""")
@GenSpec(
    key: r"${params['a'] ?? '${params['b}']}'}'s ${{'x': 1}['x']}",
    tag: r"${params[r'\']}'s ${params['''a'}''']}'s")
class NestedInterpolation {
  final Map<String, String> params;
  NestedInterpolation(this.params);
}

// 37. the text of one argument names no other argument
@ShouldGenerate(r'''
final tagInKeySpec = ViewModelSpec.arg<TagInKey, String>(
  builder: (String id) => TagInKey(id),
  key: (String id) => 'tag:$id',
);
''')
@GenSpec(key: r'tag:$id')
class TagInKey {
  final String id;
  TagInKey(this.id);
}

@ShouldGenerate(r'''
final keyInTagSpec = ViewModelSpec.arg<KeyInTag, String>(
  builder: (String id) => KeyInTag(id),
  tag: (String id) => 'monkey:$id',
);
''')
@GenSpec(tag: r'monkey:$id')
class KeyInTag {
  final String id;
  KeyInTag(this.id);
}

@ShouldGenerate(r'''
final tagInCodeSpec = ViewModelSpec.arg<TagInCode, String>(
  builder: (String id) => TagInCode(id),
  key: (String id) => (id, tag: 5),
);
''')
@GenSpec(key: Expression('(id, tag: 5)'))
class TagInCode {
  final String id;
  TagInCode(this.id);
}

@ShouldGenerate(r"""
final namesInTextSpec = ViewModelSpec<NamesInText>(
  builder: () => NamesInText(),
  key: 'it\'s, tag: 1',
  tag: const <String, int>{'key: 1, tag': 2},
);
""")
@GenSpec(key: '''it's, tag: 1''', tag: const <String, int>{'key: 1, tag': 2})
class NamesInText {
  NamesInText();
}

// 38. a comparison is no list of type arguments
@ShouldGenerate(r'''
final comparisonSpec = ViewModelSpec<Comparison>(
  builder: () => Comparison(),
  key: 1 < 2,
  tag: 1 << 2 <= 4,
);
''')
@GenSpec(key: 1 < 2, tag: 1 << 2 <= 4)
class Comparison {
  Comparison();
}

// Before a function type without a return type, `toSource` writes a space too.
@ShouldGenerate(r'''
final handlersSpec = ViewModelSpec<Handlers>(
  builder: () => Handlers(),
  key: <Function(int), String>{},
  tag: 1,
);
''')
@GenSpec(key: <Function(int), String>{}, tag: 1)
class Handlers {
  Handlers();
}
