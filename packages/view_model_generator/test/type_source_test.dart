import 'package:source_gen_test/source_gen_test.dart';
import 'package:test/test.dart';
import 'package:view_model_generator/src/type_source.dart';

const _models = '''
class Repo {}
class Page<T> {}
class Local {}
class Hidden {}
typedef Load = Repo Function(String);
typedef HiddenAlias = Page<Repo>;
''';

const _library = '''
import 'dart:async';
import 'models.dart' as models hide Hidden, HiddenAlias;
import 'models.dart' as other show Hidden;
import 'fields.dart';

class Local {}
typedef Callback<T> = void Function(T);
typedef MaybeRepo = models.Repo?;
''';

const _fields = '''
import 'models.dart';

class Fields {
  late HiddenAlias hiddenAlias;
}
''';

void main() {
  if (const bool.fromEnvironment('dart.library.ui')) {
    test(
      'type source tests require dart test',
      () {},
      skip: 'source_gen_test relies on Isolate.packageConfig, which flutter '
          'test does not support.',
    );
    return;
  }

  test('a type is written as the library declares it', () async {
    const sources = [
      'int',
      'String?',
      'dynamic',
      'Null',
      'Function',
      'FutureOr<int>',
      'List<int?>?',
      'Map<String, List<int>>',
      // Import prefixes, also of two imports of one library.
      'models.Repo',
      'models.Repo?',
      'Future<models.Page<models.Repo?>>',
      'other.Hidden',
      // The library declares a class with the same name.
      'Local',
      'models.Local',
      // Typedefs.
      'models.Load',
      'Callback<models.Repo>?',
      'MaybeRepo',
      // Functions and records list their named parts in alphabetical order.
      'void Function()',
      'models.Repo? Function(models.Repo, [int?, models.Repo])?',
      'void Function(int, {int? page, required models.Repo repo})',
      'T Function<T extends models.Repo, S>(T, S)',
      '(models.Repo,)',
      '(int, models.Repo)?',
      '(int, {String? name, models.Repo repo})',
      '({int id})',
    ];
    final fields = [
      for (final (index, source) in sources.indexed)
        'late $source field$index;',
    ];
    final reader = await initializeLibraryReader({
      'models.dart': _models,
      'fields.dart': _fields,
      'library.dart': '$_library\nclass Types { ${fields.join('\n')} }',
    }, 'library.dart');
    final types = reader.findType('Types')!;

    expect([
      for (var index = 0; index < sources.length; index++)
        TypeSource(reader.element).of(types.getField('field$index')!.type),
    ], sources);
  });

  test('a typedef that the library cannot name is written out', () async {
    final reader = await initializeLibraryReader({
      'models.dart': _models,
      'fields.dart': _fields,
      'library.dart': '$_library\nfinal hidden = Fields().hiddenAlias;',
    }, 'library.dart');
    final hidden = reader.element.topLevelVariables.single;

    expect(hidden.type.alias, isNotNull);
    expect(
      TypeSource(reader.element).of(hidden.type),
      'models.Page<models.Repo>',
    );
  });
}
