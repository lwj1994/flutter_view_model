/// Annotation to mark a ViewModel for spec code generation.
/// Each annotated class will receive a generated `ViewModelSpec`
/// variable in a `.vm.dart` part file.
///
/// Can only be used on classes.
class GenSpec {
  /// Optional string templates for cache key and tag.
  /// When the generated spec has arguments, templates support
  /// using constructor parameter names via `$name` interpolation.
  /// A template has to be a raw string, because an annotation cannot see the
  /// parameters itself. Example: `key: r'user-$id:$page'`.
  final Object? key;
  final Object? tag;

  /// Whether the instance should live forever (never be disposed).
  /// Requires [key] to be explicitly configured and non-null.
  final bool aliveForever;

  /// Create a `GenSpec` annotation instance.
  const GenSpec({this.key, this.tag, this.aliveForever = false});
}

/// Shorthand constant for `GenSpec`.
const GenSpec genSpec = GenSpec();

/// Marker type to carry a code expression string in annotations.
/// The generator will unwrap `Expression(code)` and emit `code` as an
/// expression inside builder closures, instead of a string literal.
class Expression {
  final String code;
  final bool isString;
  const Expression(this.code, {this.isString = false});
}
