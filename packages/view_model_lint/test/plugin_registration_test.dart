import 'package:analysis_server_plugin/registry.dart';
import 'package:analyzer/error/error.dart';
import 'package:test/test.dart';
import 'package:view_model_lint/main.dart';

/// Records what the IDE would offer.
class _Registry implements PluginRegistry {
  final fixes = <String, int>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #registerFixForRule) {
      final code = invocation.positionalArguments.first as DiagnosticCode;
      fixes.update(code.lowerCaseName, (it) => it + 1, ifAbsent: () => 1);
    }
    return null;
  }
}

void main() {
  test('registers every quick fix for its diagnostic', () {
    final registry = _Registry();
    plugin.register(registry);
    expect(registry.fixes, {
      'view_model_cached_instance': 1,
      'view_model_alive_forever_key': 1,
      'view_model_selector_with_watch': 1,
      'view_model_temporary_spec': 2,
      'view_model_spec_type_mismatch': 1,
    });
  });
}
