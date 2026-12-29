// @author luwenjie on 2025/11/17 15:37:28

import 'package:flutter/foundation.dart';
import 'package:stack_trace/stack_trace.dart';

StackTrace _currentStack() => StackTrace.current;

class StackPathLocator {
  StackPathLocator({StackTrace Function() captureTrace = _currentStack})
      : _captureTrace = captureTrace;

  final StackTrace Function() _captureTrace;
  // Cache path information to avoid repeated retrieval
  String? _cachedObjectPath;

  bool get ready => _cachedObjectPath != null && _cachedObjectPath!.isNotEmpty;

  /// Gets the file path and line number where this mixin is being used.
  ///
  /// This method analyzes the current call stack to determine the exact
  /// location where ViewModelStateMixin is being used. It handles both
  /// regular file paths and package: format paths.
  ///
  /// The result is cached to avoid repeated stack trace analysis.
  ///
  /// Returns an empty string outside debug mode, and if the stack has no frame
  /// of the application.
  ///
  /// Example output: `my_app/pages/counter_page.dart:25 _CounterPageState`
  String getCurrentObjectPath() {
    if (!kDebugMode) return "";
    try {
      // Return cached result if available
      if (_cachedObjectPath != null) {
        return _cachedObjectPath!;
      }

      final relevantFrame = _applicationFrame(_captureTrace());
      if (relevantFrame != null) {
        final path = relevantFrame.uri.path;
        final line = relevantFrame.line;
        final member = relevantFrame.member ?? '';
        // The member might be 'ClassName.methodName' or just 'functionName'.
        // We'll take the part before the first dot to get the
        // class/widget name.
        final className = member.split('.').first;
        _cachedObjectPath = '$path:$line $className';
      } else {
        // Fallback if a suitable frame cannot be found
        _cachedObjectPath = "";
      }

      return _cachedObjectPath!;
    } catch (e, stack) {
      _cachedObjectPath = "";
      assert(() {
        debugPrint(
            "StackPathLocator: failed to resolve object path: $e\n$stack");
        return true;
      }());
      return "";
    }
  }

  static const _frameworks = [
    'flutter',
    'flutter_test',
    'test_api',
    'stack_trace',
    'view_model',
  ];

  /// The first frame of [stack] that is from neither the core libraries nor a
  /// framework.
  static Frame? _applicationFrame(StackTrace stack) {
    // Every widget with a binding comes here, below about a hundred frames of
    // Flutter. Parsing them all takes milliseconds, so only the frame that is
    // looked for is parsed.
    final lines = '$stack'.split('\n').where((line) => line.startsWith('#'));
    if (lines.isNotEmpty) {
      for (final line in lines) {
        final location = line.lastIndexOf(' (') + 2;
        final isFramework = line.startsWith('dart:', location) ||
            _frameworks.any(
              (it) => line.startsWith('package:$it/', location),
            );
        if (!isFramework) return Frame.parseVM(line);
      }
      return null;
    }
    // Browsers write a stack in other formats.
    for (final frame in Trace.from(stack).frames) {
      final isFramework = frame.isCore ||
          frame.uri.path.contains('dart-sdk/lib/') ||
          _frameworks.contains(frame.package);
      if (!isFramework) return frame;
    }
    return null;
  }
}
