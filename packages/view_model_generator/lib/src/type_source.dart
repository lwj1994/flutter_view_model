// The elements of a type are marked experimental in the oldest analyzer that
// this package supports. Later versions of the same API are stable.
// ignore_for_file: experimental_member_use

import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';

/// Writes types the way the generated part of [library] has to spell them.
///
/// A part file sees the imports of its library, so a type that comes from an
/// import with a prefix needs that prefix: `data.Repo`, not `Repo`.
class TypeSource {
  const TypeSource(this.library);

  final LibraryElement library;

  /// The source of [type]. A typedef that [library] can name stays a typedef.
  String of(DartType type) {
    final nullable = _isNullable(type) ? '?' : '';
    final alias = type.alias;
    if (alias != null) {
      final name = _nameOf(alias.element);
      if (name != null) {
        // `typedef MaybeRepo = Repo?` already says it.
        final suffix = _isNullable(alias.element.aliasedType) ? '' : nullable;
        return '$name${_arguments(alias.typeArguments)}$suffix';
      }
    }
    if (type is InterfaceType) {
      final element = type.element;
      // Without an import that shows it, the bare name lets the compiler tell
      // which type is missing.
      final name = _nameOf(element) ?? element.name;
      return '$name${_arguments(type.typeArguments)}$nullable';
    }
    if (type is FunctionType) return '${_function(type)}$nullable';
    if (type is RecordType) return '${_record(type)}$nullable';
    return type.getDisplayString();
  }

  /// The declaration of [parameters], such as `<T extends data.Repo>`.
  String typeParameters(List<TypeParameterElement> parameters) {
    if (parameters.isEmpty) return '';
    return '<${parameters.map(_typeParameter).join(', ')}>';
  }

  String _typeParameter(TypeParameterElement parameter) {
    final name = parameter.name ?? '';
    final bound = parameter.bound;
    if (bound == null || bound is DynamicType) return name;
    return '$name extends ${of(bound)}';
  }

  String _arguments(List<DartType> types) =>
      types.isEmpty ? '' : '<${types.map(of).join(', ')}>';

  String _function(FunctionType type) {
    final positional = <String>[];
    final optional = <String>[];
    final named = <String>[];
    for (final parameter in type.formalParameters) {
      final source = of(parameter.type);
      if (parameter.isNamed) {
        final keyword = parameter.isRequiredNamed ? 'required ' : '';
        named.add('$keyword$source ${parameter.name}');
      } else {
        (parameter.isOptional ? optional : positional).add(source);
      }
    }
    final parameters = [
      ...positional,
      if (optional.isNotEmpty) '[${optional.join(', ')}]',
      if (named.isNotEmpty) '{${named.join(', ')}}',
    ];
    return '${of(type.returnType)} Function'
        '${typeParameters(type.typeParameters)}(${parameters.join(', ')})';
  }

  String _record(RecordType type) {
    final named = [
      for (final field in type.namedFields) '${of(field.type)} ${field.name}',
    ];
    final fields = [
      for (final field in type.positionalFields) of(field.type),
      if (named.isNotEmpty) '{${named.join(', ')}}',
    ];
    // A record with one positional field needs a comma after it.
    final comma = named.isEmpty && fields.length == 1 ? ',' : '';
    return '(${fields.join(', ')}$comma)';
  }

  bool _isNullable(DartType type) =>
      type.nullabilitySuffix == NullabilitySuffix.question;

  /// The name that [library] uses for [element], or null when it sees none.
  String? _nameOf(Element element) {
    final name = element.name;
    if (name == null) return null;
    final fragment = library.firstFragment;
    if (fragment.scope.lookup(name).getter == element) return name;
    for (final prefix in fragment.prefixes) {
      if (prefix.scope.lookup(name).getter == element) {
        return '${prefix.name}.$name';
      }
    }
    return null;
  }
}
