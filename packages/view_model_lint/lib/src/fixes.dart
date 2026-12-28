part of 'rules.dart';

typedef ViewModelFixGenerator = ResolvedCorrectionProducer Function({
  required CorrectionProducerContext context,
});

/// IDE quick fixes for each diagnostic. Plugin fixes cannot be applied in
/// bulk, so every fix is single-location and only edits what it can prove.
final viewModelFixes = <ViewModelRuleKind, List<ViewModelFixGenerator>>{
  ViewModelRuleKind.cachedInstance: [_ConvertToGetter.new],
  ViewModelRuleKind.aliveForeverKey: [_AddSpecKey.new],
  ViewModelRuleKind.selectorWithWatch: [_UseRead.new],
  ViewModelRuleKind.temporarySpec: [_MakeSpecStatic.new, _ExtractSpec.new],
  ViewModelRuleKind.specTypeMismatch: [_WriteSpecType.new],
};

LintCode viewModelCode(ViewModelRuleKind kind) => _codes[kind]!;

/// The diagnostic name as `dart analyze` reports it.
// Shared API across analyzer 8-10; lowerCaseName was added later.
// ignore: deprecated_member_use
String viewModelCodeName(ViewModelRuleKind kind) => _codes[kind]!.name;

/// The name that [fix] adds to its library, if no other fix may add the same.
String? addedName(ResolvedCorrectionProducer fix) => switch (fix) {
  _ExtractSpec() => fix._name,
  _AddSpecKey() => '${fix._type} ${fix._key}',
  _ => null,
};

const _readCounterparts = {
  'watch': 'read',
  'watchViewModel': 'readViewModel',
  'watchCached': 'readCached',
  'maybeWatchCached': 'maybeReadCached',
  'watchCachedViewModel': 'readCachedViewModel',
  'maybeWatchCachedViewModel': 'maybeReadCachedViewModel',
};

abstract class _ViewModelFix extends ResolvedCorrectionProducer {
  _ViewModelFix({required super.context});

  @override
  CorrectionApplicability get applicability =>
      CorrectionApplicability.singleLocation;

  /// The node the diagnostic was reported at: the innermost node whose
  /// range matches the diagnostic exactly.
  AstNode? get reported {
    // Batch fixing passes the reported range as the selection, without a
    // diagnostic object.
    final offset =
        diagnosticOffset ??
        (selectionOffset >= 0 ? selectionOffset : node.offset);
    final length =
        diagnosticLength ??
        (selectionOffset >= 0 ? selectionLength : node.length);
    for (
      AstNode? current = node;
      current != null && current.offset == offset;
      current = current.parent
    ) {
      if (current.length == length) return current;
    }
    return null;
  }

  /// The reported expression with parentheses and `!` removed outward, and
  /// the parent that receives it.
  (Expression, AstNode?)? get reportedExpression {
    final expression = reported;
    if (expression is! Expression) return null;
    AstNode child = expression;
    while (child.parent is ParenthesizedExpression ||
        child.parent is PostfixExpression &&
            (child.parent as PostfixExpression).operator.type ==
                TokenType.BANG) {
      child = child.parent!;
    }
    return (child as Expression, child.parent);
  }

  /// The instance field that the reported spec initializes, if that field can
  /// become static.
  FieldDeclaration? get staticField {
    final (spec, variable) = reportedExpression ?? (null, null);
    final type = spec?.staticType;
    final declaration = variable?.parent?.parent;
    if (spec == null ||
        type == null ||
        variable is! VariableDeclaration ||
        declaration is! FieldDeclaration ||
        declaration.isStatic ||
        declaration.externalKeyword != null ||
        declaration.abstractKeyword != null ||
        declaration.covariantKeyword != null ||
        declaration.fields.variables.length != 1) {
      return null;
    }
    final field = variable.declaredFragment?.element;
    return field is FieldElement &&
            _isMovable(spec, allowStaticMembers: true) &&
            !_mentionsTypeParameter(type) &&
            !_isInstanceMember(field, libraryResult)
        ? declaration
        : null;
  }
}

/// `late final X x = binding.read(spec);` -> `X get x => binding.read(spec);`
class _ConvertToGetter extends _ViewModelFix {
  static const _kind = FixKind(
    'view_model.fix.convertToGetter',
    DartFixKindPriority.standard,
    'Resolve the ViewModel in a getter on every access',
  );

  _ConvertToGetter({required super.context});

  @override
  FixKind get fixKind => _kind;

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final (initializer, variable) = reportedExpression ?? (null, null);
    if (initializer == null ||
        variable is! VariableDeclaration ||
        variable.initializer != initializer ||
        !_isRepeatable(initializer)) {
      return;
    }
    final list = variable.parent;
    if (list is! VariableDeclarationList ||
        list.variables.length != 1 ||
        !list.isFinal ||
        list.isConst) {
      return;
    }
    final declaration = list.parent;
    final bool isStatic;
    if (declaration is FieldDeclaration) {
      if (declaration.externalKeyword != null ||
          declaration.abstractKeyword != null ||
          declaration.covariantKeyword != null) {
        return;
      }
      isStatic = declaration.isStatic;
    } else if (declaration is TopLevelVariableDeclaration) {
      if (declaration.externalKeyword != null) return;
      isStatic = false;
    } else {
      return;
    }
    final annotation = list.type;
    final type = variable.declaredFragment?.element.type;
    if (annotation == null &&
        (type == null ||
            !_isVm(type) ||
            !_isNameable(type, libraryResult.element))) {
      return;
    }
    final annotated = declaration as AnnotatedNode;
    final start = annotated.firstTokenAfterCommentAndMetadata.offset;
    final value = utils.getNodeText(initializer);
    await builder.addDartFileEdit(file, (builder) {
      builder.addReplacement(range.startOffsetEndOffset(start, annotated.end), (
        builder,
      ) {
        if (isStatic) builder.write('static ');
        if (annotation != null) {
          builder.write(utils.getNodeText(annotation));
        } else {
          builder.writeType(type);
        }
        builder.write(' get ${variable.name.lexeme} => $value;');
      });
    });
  }
}

/// Adds a key derived from the spec's variable name to an `aliveForever`
/// spec, or replaces a literal null key. With an equal key, two specs for one
/// type would share an instance, so each gets a name of its own.
class _AddSpecKey extends _ViewModelFix {
  static const _kind = FixKind(
    'view_model.fix.addSpecKey',
    DartFixKindPriority.standard,
    "Add the key {0}",
  );

  _AddSpecKey({required super.context});

  String _key = '';
  DartType? _type;

  @override
  List<String> get fixArguments => [_key];

  @override
  FixKind get fixKind => _kind;

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final spec = reported;
    if (spec is! Expression) return;
    final arguments = _spec(spec);
    // This key could not tell apart the values that the spec takes from its
    // scope, so all of them would share the first instance.
    if (arguments == null || _Captures.of(spec, allowStaticMembers: true)) {
      return;
    }
    final aliveArgument = arguments.arguments
        .whereType<NamedArgument>()
        .where((argument) => argument.name.lexeme == 'aliveForever')
        .firstOrNull;
    final arity = _arity(spec);
    if (aliveArgument == null || arity == null) return;
    _type = _specArgument(spec.staticType);
    final used = _KeyNames(_type);
    for (final unit in libraryResult.units) {
      unit.unit.accept(used);
    }
    final name = "'${_freeName(_specKeyName(spec), used.names.contains)}'";
    final parameters = [
      for (var i = 1; i <= arity; i++) arity == 1 ? 'arg' : 'arg$i',
    ];
    _key = arity == 0
        ? name
        : '(${parameters.join(', ')}) => (${[name, ...parameters].join(', ')})';
    final existing = _argument(arguments, 'key');
    // Keep one argument per line when the call is laid out that way.
    final content = unitResult.content;
    final lineStart = content.lastIndexOf('\n', aliveArgument.offset - 1) + 1;
    final indent = content.substring(lineStart, aliveArgument.offset);
    final separator = indent.trim().isEmpty ? ',$defaultEol$indent' : ', ';
    await builder.addDartFileEdit(file, (builder) {
      if (existing != null) {
        builder.addSimpleReplacement(range.node(existing), _key);
      } else {
        builder.addSimpleInsertion(
          aliveArgument.offset,
          'key: $_key$separator',
        );
      }
    });
  }

  /// Argument count of a parameterized spec, or 0 for a plain spec.
  static int? _arity(Expression spec) {
    final name = switch (spec) {
      InstanceCreationExpression() =>
        spec.constructorName.element?.enclosingElement.name,
      MethodInvocation() => spec.methodName.name,
      _ => null,
    };
    if (name == null) return null;
    if (name == 'ViewModelSpec' || name == 'ViewModelProvider') return 0;
    final suffix = name.startsWith('ViewModelSpecWithArg')
        ? name.substring('ViewModelSpecWithArg'.length)
        : name.startsWith('arg')
        ? name.substring('arg'.length)
        : null;
    if (suffix == null) return null;
    return suffix.isEmpty ? 1 : int.tryParse(suffix);
  }
}

/// `viewModel: binding.watch(spec)` -> `viewModel: binding.read(spec)`.
class _UseRead extends _ViewModelFix {
  static const _kind = FixKind(
    'view_model.fix.useRead',
    DartFixKindPriority.standard,
    "Resolve with '{0}' instead of '{1}'",
  );

  _UseRead({required super.context});

  List<String> _names = const [];

  @override
  List<String> get fixArguments => _names;

  @override
  FixKind get fixKind => _kind;

  @override
  Future<void> compute(ChangeBuilder builder) async {
    var expression = reported;
    while (expression is ParenthesizedExpression) {
      expression = expression.expression;
    }
    if (expression is PostfixExpression &&
        expression.operator.type == TokenType.BANG) {
      expression = expression.operand;
    }
    if (expression is! MethodInvocation || !_calls(expression, _watchMethods)) {
      return;
    }
    final watch = expression.methodName;
    final read = _readCounterparts[watch.name];
    if (read == null) return;
    _names = [read, watch.name];
    await builder.addDartFileEdit(file, (builder) {
      builder.addSimpleReplacement(range.node(watch), read);
    });
  }
}

/// A spec in an instance field initializer becomes a static field.
class _MakeSpecStatic extends _ViewModelFix {
  static const _kind = FixKind(
    'view_model.fix.makeSpecStatic',
    DartFixKindPriority.standard,
    'Make the spec a static field',
  );

  _MakeSpecStatic({required super.context});

  @override
  FixKind get fixKind => _kind;

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final declaration = staticField;
    if (declaration == null) return;
    await builder.addDartFileEdit(file, (builder) {
      builder.addSimpleInsertion(
        declaration.firstTokenAfterCommentAndMetadata.offset,
        'static ',
      );
    });
  }
}

/// Moves a spec that does not depend on its place to a private top-level
/// final and references that variable instead.
class _ExtractSpec extends _ViewModelFix {
  static const _kind = FixKind(
    'view_model.fix.extractSpec',
    DartFixKindPriority.standard,
    "Move the spec to the top-level variable '{0}'",
  );

  _ExtractSpec({required super.context});

  String _name = '';

  @override
  List<String> get fixArguments => [_name];

  @override
  FixKind get fixKind => _kind;

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final spec = reported;
    if (spec is! Expression || !_isMovable(spec)) return;
    final type = spec.staticType;
    if (type == null || _isUnresolved(type) || _mentionsTypeParameter(type)) {
      return;
    }
    // The static-field fix is simpler where it applies.
    if (staticField != null) return;
    final member = spec.thisOrAncestorMatching(
      (node) => node.parent is CompilationUnit,
    );
    if (member == null) return;
    // In place, the call can decide the type of the spec. The type is part of
    // instance identity, so the variable keeps it.
    final resolved = _specType(type);
    final typed = switch (spec) {
      // For a plain interface the call infers `Never`, which cannot compile, and
      // for `Object` it infers `ViewModel`, which throws. Without that type, the
      // next fix writes the type that the spec declares.
      _ when resolved == null || resolved is NeverType => false,
      InstanceCreationExpression() =>
        spec.constructorName.type.typeArguments == null,
      MethodInvocation() => spec.typeArguments == null,
      _ => false,
    };
    if (typed && !_isNameable(type, libraryResult.element)) return;
    _name = _uniqueName(_baseName(spec));
    final value = utils.getNodeText(spec);
    await builder.addDartFileEdit(file, (builder) {
      builder.addSimpleReplacement(range.node(spec), _name);
      builder.addInsertion(member.end, (builder) {
        builder.write('$defaultEol${defaultEol}final ');
        if (typed) {
          builder.writeType(type);
          builder.write(' ');
        }
        builder.write('$_name = $value;');
      });
    });
  }

  String _baseName(Expression spec) {
    final type = spec.staticType;
    if (type is! InterfaceType) return 'spec';
    final element = type.element;
    if (_specClasses.contains(element.name)) {
      if (type.typeArguments.firstOrNull case final InterfaceType vm) {
        return '${_lowerFirst(vm.element.name ?? 'view')}Spec';
      }
    }
    return _lowerFirst(element.name ?? 'spec');
  }

  /// A private name no unit of the library mentions, so the new top-level
  /// variable cannot collide with or shadow an existing declaration.
  String _uniqueName(String base) {
    final sources = [for (final unit in libraryResult.units) unit.content];
    return _freeName('_$base', (name) {
      final word = RegExp('(?<![\\w\$])${RegExp.escape(name)}(?![\\w\$])');
      return sources.any(word.hasMatch);
    });
  }
}

/// `Auth get auth => binding.read(spec)` -> `binding.read<AuthImpl>(spec)`.
class _WriteSpecType extends _ViewModelFix {
  static const _kind = FixKind(
    'view_model.fix.writeSpecType',
    DartFixKindPriority.standard,
    "Write the spec's type '{0}' explicitly",
  );

  _WriteSpecType({required super.context});

  String _type = '';

  @override
  List<String> get fixArguments => [_type];

  @override
  FixKind get fixKind => _kind;

  /// Whether a variable takes its type from the call. A narrower one could
  /// reject what the code assigns to the variable later.
  bool get _typesVariable {
    final list = switch (reportedExpression) {
      (_, VariableDeclaration(:final parent)) => parent,
      _ => null,
    };
    return list is VariableDeclarationList &&
        list.type == null &&
        !list.isFinal;
  }

  @override
  Future<void> compute(ChangeBuilder builder) async {
    final node = reported;
    // Where a spec is only widened, there is no resolving call to edit.
    if (!_resolvesSpec(node)) return;
    final TypeArgumentList? written;
    final AstNode name;
    final ArgumentList arguments;
    if (node is MethodInvocation) {
      written = node.typeArguments;
      // Only a single type parameter can be written without the others.
      if (written == null && node.typeArgumentTypes?.length != 1) return;
      name = node.methodName;
      arguments = node.argumentList;
    } else if (node is InstanceCreationExpression) {
      // The type arguments of an alias are not those of the class.
      if (node.constructorName.type.element is TypeAliasElement) return;
      name = node.constructorName.type;
      written = node.constructorName.type.typeArguments;
      arguments = node.argumentList;
    } else {
      return;
    }
    if (written != null && _typesVariable) return;
    final spec = _factoryOf(arguments);
    final types = spec == null ? const <DartType>{} : _declaredTypes(spec);
    if (types.length != 1) return;
    final type = types.single;
    if (!_isNameable(type, libraryResult.element)) return;
    _type = type.getDisplayString();
    await builder.addDartFileEdit(file, (builder) {
      if (written != null) {
        builder.addReplacement(
          range.node(written.arguments.first),
          (builder) => builder.writeType(type),
        );
        return;
      }
      builder.addInsertion(name.end, (builder) {
        builder.write('<');
        builder.writeType(type);
        builder.write('>');
      });
    });
  }
}

/// Whether [expression] finds the same instance when it is evaluated again.
bool _isRepeatable(Expression expression) {
  final visitor = _Unrepeatable();
  expression.accept(visitor);
  return !visitor.found;
}

/// Finds what need not have an equal value when it is evaluated again, such as
/// a new object or the result of a function. As the argument of a spec, it can
/// give every evaluation another key.
class _Unrepeatable extends GeneralizingAstVisitor<void> {
  bool found = false;

  @override
  void visitExpression(Expression node) {
    final isRepeatable = switch (node) {
      Identifier() ||
      ThisExpression() ||
      PropertyAccess() ||
      IndexExpression() ||
      ParenthesizedExpression() ||
      AsExpression() ||
      BinaryExpression() ||
      ConditionalExpression() ||
      StringInterpolation() ||
      RecordLiteral() => true,
      PostfixExpression(:final operator) => operator.type == TokenType.BANG,
      MethodInvocation() =>
        _isRetainable(node) || _specArgument(node.staticType) != null,
      // Constructs a spec, or gives one its arguments.
      InstanceCreationExpression() ||
      FunctionExpressionInvocation() => _specArgument(node.staticType) != null,
      _ => false,
    };
    if (isRepeatable) {
      node.visitChildren(this);
    } else if (node.computeConstantValue()?.value == null) {
      found = true;
    }
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {
    // Only a new spec takes callbacks, such as its builder, that run later.
    final call = node.thisOrAncestorOfType<ArgumentList>()?.parent;
    if (call is! InstanceCreationExpression) found = true;
  }
}

/// Whether [spec] stays the same when it is created once, outside its member.
/// An argument such as `key: session.userId` can differ from call to call.
bool _isMovable(Expression spec, {bool allowStaticMembers = false}) =>
    !_Captures.of(spec, allowStaticMembers: allowStaticMembers) &&
    (_spec(spec)?.arguments ?? const <Argument>[]).every((argument) {
      final value = argument.argumentExpression;
      return value is FunctionExpression ||
          value.computeConstantValue()?.value != null ||
          switch (_readElement(value)) {
            PropertyInducingElement(:final isFinal, :final isStatic) =>
              isFinal && isStatic,
            _ => false,
          };
    });

/// Whether [node] names a member of a target that is written before it.
bool _isQualified(SimpleIdentifier node) => switch (node.parent) {
  PropertyAccess(:final propertyName) => propertyName == node,
  PrefixedIdentifier(:final identifier) => identifier == node,
  MethodInvocation(:final methodName, :final realTarget) =>
    methodName == node && realTarget != null,
  _ => false,
};

/// Whether [expression] uses `this`, an enclosing member without a qualifier,
/// or a local, parameter, or type parameter declared outside it.
class _Captures extends RecursiveAstVisitor<void> {
  final Set<Element> inner;
  final bool allowStaticMembers;
  bool found = false;

  _Captures(this.inner, {required this.allowStaticMembers});

  static bool of(Expression expression, {bool allowStaticMembers = false}) {
    final inner = <Element>{};
    expression.accept(_Declared(inner));
    final visitor = _Captures(inner, allowStaticMembers: allowStaticMembers);
    expression.accept(visitor);
    return visitor.found;
  }

  @override
  void visitThisExpression(ThisExpression node) => found = true;

  @override
  void visitSuperExpression(SuperExpression node) => found = true;

  @override
  void visitNamedType(NamedType node) {
    final element = node.element;
    if (element is TypeParameterElement && !inner.contains(element)) {
      found = true;
    }
    super.visitNamedType(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // Members reached through an explicit target are not scope references.
    if (_isQualified(node)) return;
    final parent = node.parent;
    // A name that is only written has no element of its own.
    final used = parent is CompoundAssignmentExpression
        ? node.element ?? parent.writeElement
        : node.element;
    final element = used?.baseElement;
    if (element == null || inner.contains(element)) return;
    if (element is LocalVariableElement ||
        element is FormalParameterElement ||
        element is TypeParameterElement ||
        element is LocalFunctionElement) {
      found = true;
      return;
    }
    final enclosing = element.enclosingElement;
    if (enclosing is InstanceElement && element is! ConstructorElement) {
      final isStatic = switch (element) {
        ExecutableElement(:final isStatic) => isStatic,
        FieldElement(:final isStatic) => isStatic,
        _ => false,
      };
      if (!isStatic || !allowStaticMembers) found = true;
    }
  }
}

/// Whether [field] works only as an instance member. A static field is shared
/// by all objects, and only its own class can use its plain name.
bool _isInstanceMember(FieldElement field, ResolvedLibraryResult library) {
  final owner = field.enclosingElement;
  final name = Name.forElement(field);
  if (owner is! InterfaceElement || name == null) return true;
  final uses = _InstanceUses(field);
  for (final unit in library.units) {
    unit.unit.accept(uses);
  }
  return uses.found ||
      owner.getInheritedMember(name) != null ||
      owner.constructors
          .expand((it) => it.formalParameters)
          .whereType<FieldFormalParameterElement>()
          .any((it) => it.field?.baseElement == field) ||
      // An override would no longer be one.
      [...library.element.classes, ...library.element.mixins].any(
        (it) =>
            it.getGetter(name.name) != null &&
            it.getInheritedMember(name)?.baseElement == field.getter,
      );
}

/// Finds what a static field does not allow: a write, an access through an
/// object, and its plain name outside its class.
class _InstanceUses extends RecursiveAstVisitor<void> {
  final FieldElement field;
  bool found = false;

  _InstanceUses(this.field);

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    if (_written(node) == field) found = true;
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPatternField(PatternField node) {
    if (node.element?.baseElement == field.getter) found = true;
    super.visitPatternField(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_readElement(node) != field) return;
    if (node.parent is ConstructorFieldInitializer ||
        _isQualified(node) ||
        _enclosingType(node) != field.enclosingElement) {
      found = true;
    }
  }
}

/// Whether `writeType` names [type] correctly at the top level of [library].
///
/// This follows its steps. It leaves out a parameter of type `dynamic`. It also
/// writes `dynamic` for a type argument that looks like a type in [written],
/// which it takes for the start of a recursion.
bool _isNameable(
  DartType type,
  LibraryElement library, {
  Set<DartType>? written,
  bool isParameter = false,
}) {
  if (type is DynamicType) return !isParameter;
  final types = (written ?? {})..add(type);
  final (element, arguments) = switch (type) {
    DartType(:final alias?) when alias.element.isAccessibleIn(library) => (
      alias.element,
      alias.typeArguments,
    ),
    InterfaceType(:final element, :final typeArguments) => (
      element,
      typeArguments,
    ),
    _ => (null, const <DartType>[]),
  };
  if (element != null) {
    return _isUsable(element, library) &&
        arguments.every(
          (it) =>
              !types.any(
                (other) =>
                    other == it ||
                    other is InterfaceType && _looksLike(other, it),
              ) &&
              _isNameable(it, library, written: {...types}),
        );
  }
  bool shared(DartType part) =>
      _isNameable(part, library, written: types, isParameter: isParameter);
  return switch (type) {
    FunctionType(:final returnType) =>
      (returnType is DynamicType || shared(returnType)) &&
          type.formalParameters.every(
            (it) => _isNameable(it.type, library, isParameter: true),
          ) &&
          type.typeParameters.every(
            (it) => it.bound == null || _isNameable(it.bound!, library),
          ),
    RecordType(:final positionalFields, :final namedFields) =>
      positionalFields.every((it) => shared(it.type)) &&
          namedFields.every((it) => shared(it.type)),
    _ => true,
  };
}

/// How `writeType` compares types: only by their classes, so all functions and
/// records look alike.
bool _looksLike(DartType a, DartType b) =>
    a.element == b.element &&
    (a is! InterfaceType ||
        b is! InterfaceType ||
        a.typeArguments.indexed.every(
          (it) => _looksLike(it.$2, b.typeArguments[it.$1]),
        ));

/// Whether the name of [element] means [element] at the top level of [library],
/// where `writeType` adds an import if no other provides it.
bool _isUsable(Element element, LibraryElement library) {
  final name = element.name;
  final source = element.library;
  // A private type would become a supertype.
  if (name == null || source == null || !element.isAccessibleIn(library)) {
    return false;
  }
  final unit = library.firstFragment;
  final prefix = unit.libraryImports
      .where((it) => it.namespace.definedNames2[name] == element)
      .firstOrNull
      ?.prefix;
  final scope = prefix?.element.scope ?? unit.scope;
  final found = scope.lookup(name).getter;
  if (found != null) return found == element && !(prefix?.isDeferred ?? false);
  // An added import must not name a private library of a package or the SDK, nor
  // give another meaning to a name that this library gets from elsewhere.
  final path = source.uri.pathSegments;
  return (path.first == library.uri.pathSegments.first ||
          !path.any((it) => it == 'src' || it.startsWith('_'))) &&
      source.exportNamespace.definedNames2.entries.every((it) {
        final known = unit.scope.lookup(it.key).getter;
        return known == null || known == it.value || known.library == library;
      });
}

/// Whether [type] mentions a type parameter other than those that a function
/// type inside it declares.
bool _mentionsTypeParameter(DartType type) {
  final types = _typesIn(type).toList();
  final own = types.whereType<FunctionType>().expand((it) => it.typeParameters);
  return types.whereType<TypeParameterType>().any(
    (it) => !own.contains(it.element),
  );
}

/// [name] in lowerCamelCase, without the underscore of a private type.
String _lowerFirst(String name) {
  final public = name.replaceFirst(RegExp('^_+'), '');
  return public.isEmpty ? name : public[0].toLowerCase() + public.substring(1);
}

/// [base], or the first of `base2`, `base3`, and so on that is not [taken].
String _freeName(String base, bool Function(String name) taken) {
  var name = base;
  for (var i = 2; taken(name); i++) {
    name = '$base$i';
  }
  return name;
}

/// Collects the names in the keys of the specs for [type], where a key is such
/// a name or a record that starts with it.
class _KeyNames extends RecursiveAstVisitor<void> {
  final DartType? type;
  final names = <String>{};

  _KeyNames(this.type);

  @override
  void visitNamedArgument(NamedArgument node) {
    final spec = node.parent?.parent;
    if (node.name.lexeme == 'key' &&
        spec is Expression &&
        _spec(spec) != null &&
        _specArgument(spec.staticType) == type) {
      final key = _literalResult(node.argumentExpression);
      final name = key is RecordLiteral
          ? key.fields.firstOrNull?.fieldExpression
          : key;
      final value = name?.computeConstantValue()?.value?.toStringValue();
      if (value != null) names.add(value);
    }
    super.visitNamedArgument(node);
  }
}

/// The variable a spec initializes, without its `Spec` suffix, or the
/// ViewModel type name.
String _specKeyName(Expression spec) {
  AstNode child = spec;
  while (child.parent is ParenthesizedExpression) {
    child = child.parent!;
  }
  final parent = child.parent;
  if (parent is VariableDeclaration) {
    final name = parent.name.lexeme;
    final trimmed = name.endsWith('Spec')
        ? name.substring(0, name.length - 'Spec'.length)
        : name;
    final key = trimmed.startsWith('_') ? trimmed.substring(1) : trimmed;
    if (key.isNotEmpty) return key;
  }
  final type = spec.staticType;
  if (type is InterfaceType) {
    if (type.typeArguments.firstOrNull case final InterfaceType vm) {
      return _lowerFirst(vm.element.name ?? 'viewModel');
    }
  }
  return 'viewModel';
}
