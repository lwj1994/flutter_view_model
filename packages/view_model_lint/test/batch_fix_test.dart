import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:view_model_lint/fix.dart';

const _framework = '''
mixin ViewModel {}
class ViewModelBinding {
  T read<T extends ViewModel>(ViewModelSpec<T> spec) => throw spec;
  T watch<T extends ViewModel>(ViewModelSpec<T> spec) => throw spec;
}
class ViewModelSpec<T extends ViewModel> {
  ViewModelSpec({
    required T Function() builder,
    Object? key,
    bool aliveForever = false,
  });
}
''';

/// The rounds of [fixAll] with reports made here. `fix_command_test.dart` runs
/// the command with the reports of `dart analyze`.
void main() {
  late String root;

  File file(String path) => File('$root/$path');

  void write(String path, String content) => file(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(content);

  setUp(() {
    final directory = Directory.systemTemp.createTempSync('view_model_lint_');
    addTearDown(() => directory.deleteSync(recursive: true));
    root = directory.resolveSymbolicLinksSync();
    write('view_model/lib/view_model.dart', _framework);
    write(
      '.dart_tool/package_config.json',
      jsonEncode({
        'configVersion': 2,
        'packages': [
          for (final (name, uri) in [
            ('app', '../'),
            ('view_model', '../view_model/'),
          ])
            {
              'name': name,
              'rootUri': uri,
              'packageUri': 'lib/',
              'languageVersion': '3.10',
            },
        ],
      }),
    );
  });

  test(
    'every variable gets a name of its own, in as many rounds as it takes',
    () async {
      const inline = 'ViewModelSpec(builder: A.new)';
      write('lib/pages.dart', '''
import 'package:view_model/view_model.dart';
part 'part.dart';
class A with ViewModel {}
final binding = ViewModelBinding();
class Page {
${[for (var i = 0; i < 12; i++) '  A get a$i => binding.read($inline);'].join('\n')}
}
''');
      write('lib/part.dart', '''
part of 'pages.dart';
A get other => binding.read($inline);
''');
      write('lib/library.dart', '''
import 'package:view_model/view_model.dart';
import 'pages.dart' show A, binding;
A get other => binding.read($inline);
''');
      const paths = ['lib/pages.dart', 'lib/part.dart', 'lib/library.dart'];
      Future<List<ReportedDiagnostic>> analyze(String _) async => [
        for (final path in paths)
          for (final match in 'read($inline'.allMatches(
            file(path).readAsStringSync(),
          ))
            ReportedDiagnostic(
              'view_model_temporary_spec',
              file(path).path,
              match.start + 'read('.length,
              inline.length,
            ),
      ];

      final firstRound = await fixAll(root, apply: false, analyze: analyze);
      expect(firstRound.fixes.map((fix) => fix.path), [
        file('lib/pages.dart').path,
        file('lib/library.dart').path,
      ]);

      final summary = await fixAll(root, analyze: analyze);
      expect(summary.fixes, hasLength(14));
      expect(summary.remaining, isEmpty);
      Iterable<String> names(String path, String pattern) =>
          RegExp(pattern)
              .allMatches(file(path).readAsStringSync())
              .map((match) => match.group(1)!);
      const declaration = r'final ViewModelSpec<A> (\w+) = ';
      const use = r'read\((\w+)\)';
      // A private name is only taken in its own library, which has two files.
      final expected = {'_aSpec', for (var i = 2; i <= 13; i++) '_aSpec$i'};
      for (final pattern in [declaration, use]) {
        final found = [
          ...names('lib/pages.dart', pattern),
          ...names('lib/part.dart', pattern),
        ];
        expect(found, hasLength(13));
        expect(found.toSet(), expected);
        expect(names('lib/library.dart', pattern), ['_aSpec']);
      }
    },
  );

  test('every spec of a type gets a key of its own', () async {
    write('lib/users.dart', '''
import 'package:view_model/view_model.dart';
class User with ViewModel {
  User(String name);
}
class Session with ViewModel {}
final users = [
  ViewModelSpec(builder: () => User('admin'), aliveForever: true),
  ViewModelSpec(builder: () => User('guest'), aliveForever: true),
  ViewModelSpec(builder: () => User('owner'), aliveForever: true),
];
final user = ViewModelSpec(builder: Session.new, aliveForever: true);
''');
    final users = file('lib/users.dart');
    Future<List<ReportedDiagnostic>> analyze(String _) async => [
      for (final match in RegExp(
        r'ViewModelSpec\(builder: ((?!key:).)*, aliveForever: true\)',
      ).allMatches(users.readAsStringSync()))
        ReportedDiagnostic(
          'view_model_alive_forever_key',
          users.path,
          match.start,
          match.end - match.start,
        ),
    ];

    // Only specs of one type have to wait for each other.
    final firstRound = await fixAll(root, apply: false, analyze: analyze);
    expect(firstRound.fixes.map((fix) => fix.line), [7, 11]);

    final summary = await fixAll(root, analyze: analyze);
    expect(summary.remaining, isEmpty);
    expect(
      RegExp('key: (.*), aliveForever')
          .allMatches(users.readAsStringSync())
          .map((match) => match.group(1)),
      ["'user'", "'user2'", "'user3'", "'user'"],
    );
  });

  // Its binding is gone by then: a getter would throw.
  test('a field that the cleanup of a ViewModel uses stays', () async {
    const call = 'binding.read(aSpec)';
    const field = 'late final a = $call;';
    const source =
        '''
import 'package:view_model/view_model.dart';
class A with ViewModel {}
final aSpec = ViewModelSpec(builder: A.new);
class First with ViewModel {
  final binding = ViewModelBinding();
  $field
  void dispose() => print(a);
}
class Second with ViewModel {
  final binding = ViewModelBinding();
  $field
  void run() => print(a);
}
''';
    write('lib/a.dart', source);

    final summary = await fixAll(
      root,
      analyze: (_) async => [
        for (final match in field.allMatches(
          file('lib/a.dart').readAsStringSync(),
        ))
          ReportedDiagnostic(
            'view_model_cached_instance',
            file('lib/a.dart').path,
            match.start + field.indexOf(call),
            call.length,
          ),
      ],
    );

    final second = source.lastIndexOf(field);
    expect(
      file('lib/a.dart').readAsStringSync(),
      source.replaceFirst(field, 'A get a => $call;', second),
    );
    expect(summary.fixes, hasLength(1));
    expect(summary.remaining, hasLength(1));
  });

  test('a fix that changes nothing ends the rounds', () async {
    const call = 'binding.read<A>(aSpec)';
    const source =
        '''
import 'package:view_model/view_model.dart';
class A with ViewModel {}
final aSpec = ViewModelSpec(builder: A.new);
final binding = ViewModelBinding();
A get a => $call;
''';
    write('lib/a.dart', source);
    var analyses = 0;

    await fixAll(
      root,
      analyze: (_) async {
        analyses++;
        return [
          ReportedDiagnostic(
            'view_model_spec_type_mismatch',
            file('lib/a.dart').path,
            source.indexOf(call),
            call.length,
          ),
        ];
      },
    );

    expect(analyses, 1);
    expect(file('lib/a.dart').readAsStringSync(), source);
  });

  test('fixes that undo each other end', () async {
    const call = 'binding.watch(aSpec)';
    const source =
        '''
import 'package:view_model/view_model.dart';
class A with ViewModel {}
final aSpec = ViewModelSpec(builder: A.new);
final binding = ViewModelBinding();
final a = $call;
''';
    var analyses = 0;

    final summary = await fixAll(
      root,
      analyze: (_) async {
        analyses++;
        write('lib/a.dart', source);
        return [
          ReportedDiagnostic(
            'view_model_cached_instance',
            file('lib/a.dart').path,
            source.indexOf(call),
            call.length,
          ),
        ];
      },
    );

    expect(analyses, 3);
    expect(summary.fixes, hasLength(2));
    expect(summary.remaining, hasLength(1));
  });
}
