import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analysis_server_plugin/edit/dart/dart_fix_kind_priority.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_dart.dart';
import 'package:analyzer_plugin/utilities/fixes/fixes.dart';
import 'package:analyzer_plugin/utilities/range_factory.dart';

part 'fixes.dart';
part 'late_uses.dart';

enum ViewModelRuleKind {
  dependencyCycle,
  cachedInstance,
  aliveForeverKey,
  unmanagedConstruction,
  listenInBuild,
  instanceHandoff,
  identityCollision,
  selectorWithWatch,
  undisposedBinding,
  temporarySpec,
  specTypeMismatch,
  cachedLookup;

  /// Opt-in kinds are registered as lints, which stay off until enabled.
  bool get optIn => this == cachedLookup;
}

const _codes = <ViewModelRuleKind, LintCode>{
  ViewModelRuleKind.dependencyCycle: LintCode(
    'view_model_dependency_cycle',
    'Potential ViewModel type dependency cycle: {0}.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Review the dependency graph. Keys and bindings can '
        'distinguish instances; runtime cycle validation still applies.',
  ),
  ViewModelRuleKind.cachedInstance: LintCode(
    'view_model_cached_instance',
    'A stored resolved ViewModel can remain stale after recycle.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Use a getter that resolves watch/read(spec) through '
        'the owner binding on every access.',
  ),
  ViewModelRuleKind.aliveForeverKey: LintCode(
    'view_model_alive_forever_key',
    'aliveForever is true without an explicit non-null key.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage: 'Supply an explicit key before resolving this spec.',
  ),
  ViewModelRuleKind.unmanagedConstruction: LintCode(
    'view_model_unmanaged_construction',
    'ViewModel constructed outside a spec builder or managed factory.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Construct it in a spec builder and resolve the spec '
        'through an owner binding.',
  ),
  ViewModelRuleKind.listenInBuild: LintCode(
    'view_model_listen_in_build',
    'This listener is registered again every time this member runs.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Register listen/listenState/listenStateSelect once, '
        'for example in initState or onCreate.',
  ),
  ViewModelRuleKind.instanceHandoff: LintCode(
    'view_model_instance_handoff',
    'A ViewModel passed through a constructor bypasses binding ownership.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Pass a spec, key, or plain data and resolve the '
        "ViewModel through the receiver's binding.",
  ),
  ViewModelRuleKind.identityCollision: LintCode(
    'view_model_identity_collision',
    'Unkeyed {0} resolutions in one binding share a single instance.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Add a key that identifies each instance, for example '
        'one derived from the spec argument.',
  ),
  ViewModelRuleKind.selectorWithWatch: LintCode(
    'view_model_selector_with_watch',
    'A watched ViewModel rebuilds the whole owner and defeats the selectors.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Resolve this ViewModel with read and let the selectors '
        'drive rebuilds.',
  ),
  ViewModelRuleKind.undisposedBinding: LintCode(
    'view_model_undisposed_binding',
    'This ViewModelBinding is never disposed, so its ViewModels stay bound.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Call dispose() when the owner finishes, for example '
        'in tearDown or addTearDown.',
  ),
  ViewModelRuleKind.temporarySpec: LintCode(
    'view_model_temporary_spec',
    'A spec must be a top-level or static variable, not a temporary value.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        'Declare it once as a top-level or static final and '
        'reuse that variable.',
  ),
  ViewModelRuleKind.specTypeMismatch: LintCode(
    'view_model_spec_type_mismatch',
    "This call resolves '{0}', but the spec declares '{1}'. The type is part "
        'of instance identity, so it does not get the instance the spec shares.',
    severity: DiagnosticSeverity.WARNING,
    correctionMessage:
        "Write the spec's type argument explicitly: '<{1}>', or declare the "
        'spec as the interface its callers use.',
  ),
  ViewModelRuleKind.cachedLookup: LintCode(
    'view_model_cached_lookup',
    'A cached lookup only finds an instance that another owner created.',
    severity: DiagnosticSeverity.INFO,
    correctionMessage:
        'Resolve a stable spec with watch/read unless this '
        'cross-owner query is intentional.',
  ),
};

/// [ViewModelRuleKind.specTypeMismatch] where a spec is handed on as a
/// supertype, so the calls that resolve it there look consistent.
const _widenedSpec = LintCode(
  'view_model_spec_type_mismatch',
  "This uses a spec of '{1}' as a spec of '{0}'. The type is part of instance "
      "identity, so a call that resolves it as '{0}' does not get the instance "
      'the spec shares.',
  uniqueName: 'LintCode.view_model_spec_type_mismatch.widened',
  severity: DiagnosticSeverity.WARNING,
  correctionMessage:
      "Declare the spec itself as '{0}', or let every call that resolves it "
      "keep the type '{1}'.",
);

class ViewModelRule extends MultiAnalysisRule {
  final ViewModelRuleKind kind;

  ViewModelRule(this.kind)
    : super(
        // Shared API across analyzer 8-10; lowerCaseName was added later.
        // ignore: deprecated_member_use
        name: _codes[kind]!.name,
        description: _codes[kind]!.problemMessage,
      );

  @override
  List<LintCode> get diagnosticCodes => [
    _codes[kind]!,
    if (kind == ViewModelRuleKind.specTypeMismatch) _widenedSpec,
  ];

  void report(
    AstNode node, {
    LintCode? code,
    List<Object> arguments = const [],
  }) {
    reportAtNode(
      node,
      diagnosticCode: code ?? _codes[kind]!,
      arguments: arguments,
    );
  }

  @override
  void registerNodeProcessors(
    RuleVisitorRegistry registry,
    RuleContext context,
  ) {
    final visitor = _Visitor(this, context);
    registry.addInstanceCreationExpression(this, visitor);
    registry.addMethodInvocation(this, visitor);
    if (kind == ViewModelRuleKind.instanceHandoff) {
      registry.addConstructorDeclaration(this, visitor);
      registry.addPrimaryConstructorDeclaration(this, visitor);
    }
    if (kind == ViewModelRuleKind.specTypeMismatch) {
      registry.addArgumentList(this, visitor);
      registry.addVariableDeclaration(this, visitor);
      registry.addAssignmentExpression(this, visitor);
      registry.addConstructorFieldInitializer(this, visitor);
      registry.addAsExpression(this, visitor);
      registry.addExpressionFunctionBody(this, visitor);
      registry.addReturnStatement(this, visitor);
    }
  }
}

/// Create-or-get resolutions, including the host compatibility extensions.
const _resolveMethods = {'read', 'watch', 'readViewModel', 'watchViewModel'};

/// Calls that listen to the resolved ViewModel's own notifications.
const _watchMethods = {
  'watch',
  'watchViewModel',
  'watchCached',
  'maybeWatchCached',
  'watchCachedViewModel',
  'maybeWatchCachedViewModel',
};

/// Lookup-only queries that can never create the instance they return.
const _cachedMethods = {
  'readCached',
  'watchCached',
  'maybeReadCached',
  'maybeWatchCached',
  'readCachesByTag',
  'watchCachesByTag',
  'readCachedViewModel',
  'watchCachedViewModel',
  'maybeReadCachedViewModel',
  'maybeWatchCachedViewModel',
};

/// Binding, host-extension, and instance listener registrations.
const _listenMethods = {
  'listen',
  'listenState',
  'listenStateSelect',
  'listenViewModel',
  'listenViewModelState',
  'listenViewModelStateSelect',
};

/// Calls that replace a stable spec by the one they are given.
const _overrideMethods = {'setProxy', 'overrideWith', 'runWithOverride'};

/// Widgets that rebuild only for the values they select.
const _selectorWidgets = {
  'StateViewModelValueWatcher',
  'StateViewModelSelector',
};

const _specClasses = {
  'ViewModelSpec',
  'ViewModelProvider',
  'ViewModelSpecWithArg',
  'ViewModelSpecWithArg2',
  'ViewModelSpecWithArg3',
  'ViewModelSpecWithArg4',
};

const _argSpecMethods = {'arg', 'arg2', 'arg3', 'arg4'};

bool _inPackage(Element? element, [String package = 'view_model']) =>
    element?.library?.uri.scheme == 'package' &&
    element!.library!.uri.path.startsWith('$package/');

bool _isType(InterfaceElement element, String name) =>
    element.name == name && _inPackage(element);

bool _hasType(DartType? type, String name) =>
    type is InterfaceType &&
    (_isType(type.element, name) ||
        type.allSupertypes.any((type) => _isType(type.element, name)));

bool _isVm(DartType? type) => _hasType(type, 'ViewModel');

/// Whether a value of [type] is a ViewModel. In a generic base class, such as
/// one for pages, [type] can be a type parameter.
bool _holdsVm(DartType? type) {
  // In code that is being written, bounds can form a cycle.
  final seen = <Element>{};
  while (type is TypeParameterType && seen.add(type.element)) {
    type = type.bound;
  }
  return _isVm(type);
}

bool _calls(MethodInvocation node, Set<String> names) =>
    names.contains(node.methodName.name) && _inPackage(node.methodName.element);

bool _constructs(InstanceCreationExpression node, String name) {
  final type = node.constructorName.element?.enclosingElement;
  return type is InterfaceElement && _isType(type, name);
}

Expression _unwrap(Expression expression) =>
    expression is ParenthesizedExpression
    ? _unwrap(expression.expression)
    : expression;

/// Whether [node] has the value of its [child], as `a ?? b` has that of `b`.
bool _passesOn(AstNode? node, AstNode child) => switch (node) {
  ParenthesizedExpression() || AsExpression() || SwitchExpressionCase() => true,
  ConditionalExpression(:final condition) => condition != child,
  SwitchExpression(:final expression) => expression != child,
  CascadeExpression(:final target) => target == child,
  BinaryExpression(:final operator) =>
    operator.type == TokenType.QUESTION_QUESTION,
  PostfixExpression(:final operator) => operator.type == TokenType.BANG,
  _ => false,
};

/// The outermost expression that has the value of [node].
AstNode _outermost(AstNode node) {
  while (_passesOn(node.parent, node)) {
    node = node.parent!;
  }
  return node;
}

Expression? _returned(FunctionBody body) {
  if (body is ExpressionFunctionBody) return body.expression;
  if (body is BlockFunctionBody && body.block.statements.length == 1) {
    final statement = body.block.statements.single;
    if (statement is ReturnStatement) return statement.expression;
  }
  return null;
}

Expression? _literalResult(Expression? expression) {
  if (expression == null) return null;
  expression = _unwrap(expression);
  if (expression is FunctionExpression) {
    final body = expression.body;
    if (body is ExpressionFunctionBody) return _literalResult(body.expression);
    if (body is BlockFunctionBody && body.block.statements.length == 1) {
      final statement = body.block.statements.single;
      if (statement is ReturnStatement) {
        return _literalResult(statement.expression);
      }
    }
  }
  return expression;
}

ArgumentList? _spec(Expression expression) {
  if (expression is InstanceCreationExpression) {
    final element = expression.constructorName.element?.enclosingElement;
    if (element == null || !_inPackage(element)) return null;
    if (_specClasses.contains(element.name)) return expression.argumentList;
  }
  if (expression is MethodInvocation) {
    final method = expression.methodName.element;
    if (_inPackage(method) &&
        method?.enclosingElement?.name == 'ViewModelSpec' &&
        _argSpecMethods.contains(method?.name)) {
      return expression.argumentList;
    }
  }
  return null;
}

/// Arguments of a spec construction in a parsed, unresolved declaration.
/// Callers have already proved from the declared type that it is a spec.
ArgumentList? _parsedSpec(Expression? expression) {
  if (expression == null) return null;
  expression = _unwrap(expression);
  final String callee;
  final ArgumentList arguments;
  if (expression is InstanceCreationExpression) {
    callee = expression.constructorName.toSource();
    arguments = expression.argumentList;
  } else if (expression is MethodInvocation) {
    final target = expression.target;
    callee = target == null
        ? expression.methodName.name
        : '${target.toSource()}.${expression.methodName.name}';
    arguments = expression.argumentList;
  } else {
    return null;
  }
  final segments = callee.replaceAll(RegExp('<.*>'), '').split('.');
  final last = segments.last;
  final recognized =
      _specClasses.contains(last) ||
      segments.length > 1 &&
          segments[segments.length - 2] == 'ViewModelSpec' &&
          _argSpecMethods.contains(last);
  return recognized ? arguments : null;
}

Expression? _argument(ArgumentList arguments, String name) {
  for (final arg in arguments.arguments.whereType<NamedArgument>()) {
    if (arg.name.lexeme == name) return arg.argumentExpression;
  }
  return null;
}

/// The spec a framework resolution, binding listener, or builder consumes.
Expression? _factoryOf(ArgumentList node) {
  final named = _argument(node, 'factory');
  if (named != null) return _unwrap(named);
  // Named arguments can come first.
  final spec = node.arguments.where((a) => a is! NamedArgument).firstOrNull;
  return spec == null ? null : _unwrap(spec.argumentExpression);
}

/// Calls whose type argument decides which instance their spec resolves to.
bool _resolvesSpec(AstNode? node) => switch (node) {
  MethodInvocation() =>
    _calls(node, _resolveMethods) || _calls(node, _listenMethods),
  InstanceCreationExpression() => _constructs(node, 'ViewModelBuilder'),
  _ => false,
};

bool _isSpecClass(InterfaceElement element) =>
    _isType(element, 'ViewModelFactory') ||
    _specClasses.contains(element.name) && _inPackage(element);

/// The `T` that [type] has as a `ViewModelFactory<T>` or a parameterized spec.
DartType? _specArgument(DartType? type) {
  if (type is! InterfaceType) return null;
  final element = type.element;
  // This runs for every argument and variable: the element caches its
  // supertypes, and only a match is worth a substitution.
  final spec = _isSpecClass(element)
      ? element
      : element.allSupertypes
            .map((supertype) => supertype.element)
            .where(_isSpecClass)
            .firstOrNull;
  return spec == null
      ? null
      : type.asInstanceOf(spec)?.typeArguments.firstOrNull;
}

/// The [_specArgument] of [type], unless no call can resolve it: a raw factory
/// declares none, and an error where a spec is declared can leave its type
/// unresolved or reduce it to `ViewModel`.
DartType? _specType(DartType? type) {
  final declared = _specArgument(type);
  return declared == null ||
          declared is DynamicType ||
          _isUnresolved(declared) ||
          declared is InterfaceType && _isType(declared.element, 'ViewModel')
      ? null
      : declared;
}

/// [type] and every type inside it.
Iterable<DartType> _typesIn(DartType type) sync* {
  yield type;
  final inner = switch (type) {
    InterfaceType(:final typeArguments) => typeArguments,
    FunctionType() => [
      type.returnType,
      for (final parameter in type.formalParameters) parameter.type,
      for (final parameter in type.typeParameters) ?parameter.bound,
    ],
    RecordType() => [
      for (final field in type.positionalFields) field.type,
      for (final field in type.namedFields) field.type,
    ],
    _ => const <DartType>[],
  };
  for (final type in inner) {
    yield* _typesIn(type);
  }
}

/// Whether [type], or a type inside it, could not be resolved.
bool _isUnresolved(DartType type) =>
    _typesIn(type).any((type) => type is InvalidType);

/// Whether both types name one instance identity. Extension types do not exist
/// at run time.
bool _sameIdentity(DartType a, DartType b) =>
    a == b ||
    // The analyzer can damage the bounds of a function type that it erases.
    !_typesIn(a).followedBy(_typesIn(b)).any((type) => type is FunctionType) &&
        a.extensionTypeErasure == b.extensionTypeErasure;

/// The expressions that [expression] can evaluate to.
Iterable<Expression> _branches(Expression expression) sync* {
  final value = _unwrap(expression);
  if (value is ConditionalExpression) {
    yield* _branches(value.thenExpression);
    yield* _branches(value.elseExpression);
  } else if (value is SwitchExpression) {
    for (final branch in value.cases) {
      yield* _branches(branch.expression);
    }
  } else if (value is BinaryExpression &&
      value.operator.type == TokenType.QUESTION_QUESTION) {
    yield* _branches(value.leftOperand);
    yield* _branches(value.rightOperand);
  } else {
    yield value;
  }
}

/// The types that the specs which [expression] can evaluate to declare, even
/// those that no call can resolve. When they differ, their common type need not
/// be one of them.
Set<DartType> _declaredTypes(Expression expression) => {
  for (final branch in _branches(expression)) ?_specArgument(branch.staticType),
};

/// The return type of the named function, method, or getter that owns [body].
DartType? _returnType(FunctionBody? body) {
  final owner = body?.parent;
  if (owner is MethodDeclaration) {
    return owner.declaredFragment?.element.returnType;
  }
  final declaration = owner?.parent;
  return owner is FunctionExpression && declaration is FunctionDeclaration
      ? declaration.declaredFragment?.element.returnType
      : null;
}

/// Whether the parameter, variable, or function that takes [value] has a type
/// that could not be resolved. Dart then infers `ViewModel` for any spec.
bool _hasUnresolvedReceiver(Expression value) {
  final parent = value.parent;
  final Argument argument = parent is NamedArgument ? parent : value;
  final receiver =
      argument.correspondingParameter?.type ??
      switch (parent) {
        VariableDeclaration() => parent.declaredFragment?.element.type,
        AssignmentExpression() => parent.writeType,
        ConstructorFieldInitializer(
          fieldName: SimpleIdentifier(element: FieldElement(:final type)),
        ) =>
          type,
        ExpressionFunctionBody() || ReturnStatement() => _returnType(
          value.thisOrAncestorOfType<FunctionBody>(),
        ),
        _ => null,
      };
  return receiver != null && _isUnresolved(receiver);
}

/// The declaration of [element]: an implicit getter or setter has none but that
/// of its variable.
Element? _declared(Element? element) {
  final declared = element?.baseElement;
  return declared is PropertyAccessorElement && declared.isOriginVariable
      ? declared.variable.baseElement
      : declared;
}

/// The variable or explicit getter that an identifier-like expression reads.
Element? _readElement(Expression? expression) {
  if (expression == null) return null;
  return _declared(switch (_unwrap(expression)) {
    SimpleIdentifier(:final element) => element,
    PrefixedIdentifier(:final identifier) => identifier.element,
    PropertyAccess(:final propertyName) => propertyName.element,
    _ => null,
  });
}

InterfaceElement? _enclosingType(AstNode node) {
  final declaration = node.thisOrAncestorMatching(
    (node) => node is ClassDeclaration || node is MixinDeclaration,
  );
  if (declaration is ClassDeclaration) {
    return declaration.declaredFragment?.element;
  }
  if (declaration is MixinDeclaration) {
    return declaration.declaredFragment?.element;
  }
  return null;
}

bool _isResolution(MethodInvocation node) =>
    const {'read', 'watch'}.contains(node.methodName.name) &&
    _inPackage(node.methodName.element) &&
    _isVm(node.staticType);

/// A call whose single ViewModel result must not outlive the expression.
bool _isRetainable(MethodInvocation node) =>
    (_calls(node, _resolveMethods) || _calls(node, _cachedMethods)) &&
    _holdsVm(node.staticType);

bool _ownBinding(MethodInvocation node) {
  final receiver = node.realTarget;
  if (receiver is SimpleIdentifier) {
    // Parsed imported getters have no elements; resolved local variables must
    // not be mistaken for the parent's dependency binding.
    return receiver.name == 'viewModelBinding' &&
        (receiver.element == null ||
            receiver.element is GetterElement && _inPackage(receiver.element));
  }
  return receiver is PropertyAccess &&
      receiver.realTarget is ThisExpression &&
      receiver.propertyName.name == 'viewModelBinding' &&
      (receiver.propertyName.element == null ||
          _inPackage(receiver.propertyName.element));
}

/// Whether [node] runs directly in a member that executes on every build,
/// refresh request, or getter access. Closures run on their own schedule.
bool _isRepeated(AstNode node) {
  var member = node.thisOrAncestorOfType<FunctionBody>()?.parent;
  if (member is FunctionExpression) member = member.parent;
  if (member is FunctionDeclaration) return member.isGetter;
  if (member is! MethodDeclaration) return false;
  if (member.isGetter) return true;
  final owner = _enclosingType(member)?.thisType;
  return switch (member.name.lexeme) {
    'build' || 'didUpdateWidget' || 'didChangeDependencies' =>
      _hasType(owner, 'ViewModelStateMixin') ||
          _hasType(owner, 'ViewModelStatelessMixin'),
    'onUpdate' => _hasType(owner, 'ViewModelBinding'),
    _ => false,
  };
}

/// Whether nothing takes the result of [node]. A ViewModel's own `listen`
/// returns the callback that removes the listener.
bool _isDropped(MethodInvocation node) => switch (_outermost(node).parent) {
  ExpressionStatement() ||
  CascadeExpression() ||
  FunctionBody() ||
  ReturnStatement() => true,
  _ => false,
};

/// Whether a spec or factory construction is the single program-wide
/// declaration of that spec: the initializer of a top-level variable or static
/// field, or one that the initializer chooses. Dart has no generic variables,
/// so a generic function or static method whose body only returns the spec, as
/// generated for generic ViewModels, is also accepted. A replacement passed
/// straight to one of [_overrideMethods] is reached only through the stable
/// spec it overrides.
bool _isStableSpec(Expression node) {
  final child = _outermost(node);
  final parent = child.parent;
  if (parent is VariableDeclaration && parent.initializer == child) {
    final declaration = parent.parent?.parent;
    return declaration is TopLevelVariableDeclaration ||
        declaration is FieldDeclaration && declaration.isStatic;
  }
  if (parent is ArgumentList) {
    final call = parent.parent;
    return call is MethodInvocation && _calls(call, _overrideMethods);
  }
  final body = child.thisOrAncestorOfType<FunctionBody>();
  if (body == null || _returned(body) != child) return false;
  final owner = body.parent;
  if (owner is MethodDeclaration) {
    return owner.isStatic && owner.typeParameters != null;
  }
  return owner is FunctionExpression &&
      owner.typeParameters != null &&
      owner.parent is FunctionDeclaration &&
      owner.parent?.parent is CompilationUnit;
}

class _Visitor extends SimpleAstVisitor<void> {
  final ViewModelRule rule;
  final RuleContext context;
  late final dependencies = _Dependencies(context);
  late final values = _Values.of(context);
  late final collisions = _Collisions(context).sites;

  _Visitor(this.rule, this.context);

  bool get _isFramework => _inPackage(context.libraryElement);

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) =>
      _checkHandoff(node.parameters);

  @override
  void visitPrimaryConstructorDeclaration(PrimaryConstructorDeclaration node) {
    // An extension type is no other owner, as it does not exist at run time.
    if (node.parent is ClassDeclaration) _checkHandoff(node.formalParameters);
  }

  void _checkHandoff(FormalParameterList parameters) {
    if (_isFramework) return;
    for (var parameter in parameters.parameters) {
      // A super parameter is reported where the super constructor declares it.
      if (parameter is SuperFormalParameter) continue;
      if (_isVm(parameter.declaredFragment?.element.type)) {
        rule.report(parameter);
      }
    }
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (_isFramework) return;
    switch (rule.kind) {
      case ViewModelRuleKind.aliveForeverKey:
        _checkSpec(node);
      case ViewModelRuleKind.unmanagedConstruction:
        if (_isVm(node.staticType) && !_managed(node)) rule.report(node);
      case ViewModelRuleKind.selectorWithWatch:
        final viewModel = _argument(node.argumentList, 'viewModel');
        if (viewModel != null &&
            _selectorWidgets.any((name) => _constructs(node, name)) &&
            _isWatched(viewModel)) {
          rule.report(viewModel);
        }
      case ViewModelRuleKind.undisposedBinding:
        if (_hasType(node.staticType, 'ViewModelBinding') &&
            _isUndisposed(node)) {
          rule.report(node);
        }
      case ViewModelRuleKind.temporarySpec:
        // A custom ViewModelFactory resolves by its own key() and often
        // takes per-call constructor arguments, so a fresh instance at each
        // call is the intended legacy usage and is not reported.
        if (_spec(node) != null && !_isStableSpec(node)) {
          rule.report(node);
        }
      case ViewModelRuleKind.specTypeMismatch:
        final type = node.staticType;
        if (_resolvesSpec(node) && type is InterfaceType) {
          _checkSpecType(node, node.argumentList, type.typeArguments);
        }
      case ViewModelRuleKind.dependencyCycle:
      case ViewModelRuleKind.cachedInstance:
      case ViewModelRuleKind.listenInBuild:
      case ViewModelRuleKind.instanceHandoff:
      case ViewModelRuleKind.identityCollision:
      case ViewModelRuleKind.cachedLookup:
        break;
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_isFramework) return;
    switch (rule.kind) {
      case ViewModelRuleKind.aliveForeverKey:
        _checkSpec(node);
      case ViewModelRuleKind.cachedInstance:
        if (_isRetainable(node) && _stored(node)) rule.report(node);
      case ViewModelRuleKind.dependencyCycle:
        if (_isResolution(node) && _ownBinding(node)) _checkCycle(node);
      case ViewModelRuleKind.listenInBuild:
        if (_calls(node, _listenMethods) &&
            _isRepeated(node) &&
            _isDropped(node)) {
          rule.report(node);
        }
      case ViewModelRuleKind.identityCollision:
        if (collisions[node] case final type?) {
          rule.report(node, arguments: [type]);
        }
      case ViewModelRuleKind.temporarySpec:
        if (_spec(node) != null && !_isStableSpec(node)) {
          rule.report(node);
        }
      case ViewModelRuleKind.specTypeMismatch:
        if (_resolvesSpec(node)) {
          _checkSpecType(node, node.argumentList, node.typeArgumentTypes);
        }
      case ViewModelRuleKind.cachedLookup:
        if (_calls(node, _cachedMethods)) rule.report(node);
      case ViewModelRuleKind.unmanagedConstruction:
      case ViewModelRuleKind.instanceHandoff:
      case ViewModelRuleKind.selectorWithWatch:
      case ViewModelRuleKind.undisposedBinding:
        break;
    }
  }

  @override
  void visitArgumentList(ArgumentList node) {
    final call = node.parent;
    // Framework calls that resolve a spec are checked as a whole, and an
    // override such as `setProxy` replaces a builder, not the resolved type.
    if (call is MethodInvocation && _inPackage(call.methodName.element) ||
        call is InstanceCreationExpression &&
            _inPackage(call.constructorName.element)) {
      return;
    }
    for (final argument in node.arguments) {
      _checkWidened(
        argument.argumentExpression,
        argument.correspondingParameter?.type,
      );
    }
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) =>
      _checkWidened(node.initializer, node.declaredFragment?.element.type);

  @override
  void visitAssignmentExpression(AssignmentExpression node) =>
      _checkWidened(node.rightHandSide, node.writeType);

  @override
  void visitConstructorFieldInitializer(ConstructorFieldInitializer node) {
    final field = node.fieldName.element;
    if (field is FieldElement) _checkWidened(node.expression, field.type);
  }

  @override
  void visitAsExpression(AsExpression node) =>
      _checkWidened(node.expression, node.type.type);

  @override
  void visitExpressionFunctionBody(ExpressionFunctionBody node) =>
      _checkWidened(node.expression, _returnType(node));

  @override
  void visitReturnStatement(ReturnStatement node) => _checkWidened(
    node.expression,
    _returnType(node.thisOrAncestorOfType<FunctionBody>()),
  );

  void _checkCycle(MethodInvocation node) {
    final owner = node
        .thisOrAncestorOfType<ClassDeclaration>()
        ?.declaredFragment
        ?.element;
    final target = node.staticType;
    if (owner == null || !_isVm(owner.thisType) || target is! InterfaceType) {
      return;
    }
    final path = dependencies.path(target.element, owner, {});
    if (path != null) {
      rule.report(
        node,
        arguments: [
          [owner, ...path].map((e) => e.name).join(' -> '),
        ],
      );
    }
  }

  void _checkSpec(Expression node) {
    final spec = _spec(node);
    if (spec == null) return;
    final key = _argument(spec, 'key');
    if (key != null && _literalResult(key) is! NullLiteral) return;
    final alive = _literalResult(_argument(spec, 'aliveForever'));
    if (alive is BooleanLiteral && alive.value) rule.report(node);
  }

  /// Dart infers an omitted type argument from the receiver first, so a
  /// supertype receiver silently replaces the spec's own type.
  void _checkSpecType(
    Expression node,
    ArgumentList arguments,
    List<DartType>? typeArguments,
  ) {
    final spec = _factoryOf(arguments);
    final declared = _specType(spec?.staticType);
    final resolved = typeArguments?.firstOrNull;
    if (spec == null ||
        declared == null ||
        resolved == null ||
        resolved is DynamicType ||
        _isUnresolved(resolved) ||
        _hasUnresolvedReceiver(node)) {
      return;
    }
    // Each branch has its own mismatch, except that resolving `ViewModel`
    // throws whichever branch is taken.
    if (_sameIdentity(declared, resolved) ||
        _declaredTypes(spec).length > 1 &&
            resolved is InterfaceType &&
            !_isType(resolved.element, 'ViewModel')) {
      _checkResolved(spec, resolved);
      return;
    }
    rule.report(
      node,
      arguments: [resolved.getDisplayString(), declared.getDisplayString()],
    );
  }

  /// Reports a spec that [expression] hands on as a supertype, [target].
  void _checkWidened(Expression? expression, DartType? target) {
    // A type parameter is no spec type, and `flatten` does not expect bounds
    // that form a cycle.
    if (target == null || target is TypeParameterType) return;
    // An async body or a FutureOr takes the spec itself.
    _checkResolved(expression, _specType(context.typeSystem.flatten(target)));
  }

  /// Reports the branches of [expression] that declare another type than
  /// [resolved].
  void _checkResolved(Expression? expression, DartType? resolved) {
    // A call that resolves a spec as no ViewModel at all does not compile, so
    // it cannot create a second instance. Nor can `ViewModel` itself, which
    // throws and which [_specType] leaves out.
    if (resolved is! InterfaceType ||
        !_isVm(resolved) ||
        expression == null ||
        _isFramework) {
      return;
    }
    for (final spec in _branches(expression)) {
      final declared = _specType(spec.staticType);
      // Only this expression can reach a spec constructed in place.
      if (declared == null ||
          _sameIdentity(declared, resolved) ||
          _spec(spec) != null ||
          !context.typeSystem.isSubtypeOf(declared, resolved)) {
        continue;
      }
      rule.report(
        spec,
        code: _widenedSpec,
        arguments: [resolved.getDisplayString(), declared.getDisplayString()],
      );
    }
  }

  /// Follows a short chain of final variables and getters to a watch call.
  bool _isWatched(Expression expression, [int depth = 0]) {
    expression = _unwrap(expression);
    if (expression is PostfixExpression &&
        expression.operator.type == TokenType.BANG) {
      return _isWatched(expression.operand, depth);
    }
    if (expression is MethodInvocation) {
      return _calls(expression, _watchMethods);
    }
    final value = values[_readElement(expression)];
    return value != null && depth < 3 && _isWatched(value, depth + 1);
  }

  /// Whether a created binding reaches no dispose call and no other owner.
  bool _isUndisposed(InstanceCreationExpression node) {
    Expression created = node;
    var parent = created.parent;
    while (parent is ParenthesizedExpression) {
      created = parent;
      parent = parent.parent;
    }
    if (parent is CascadeExpression && parent.target == created) {
      if (parent.cascadeSections.any(_isDispose)) return false;
      created = parent;
      parent = parent.parent;
    }
    final Element? holder;
    if (parent is VariableDeclaration && parent.initializer == created) {
      holder = parent.declaredFragment?.element.baseElement;
    } else if (parent is AssignmentExpression &&
        parent.rightHandSide == created &&
        parent.operator.type == TokenType.EQ) {
      holder = _written(parent);
    } else {
      // A temporary such as `ViewModelBinding().read(spec)` cannot be
      // disposed later; any other use hands the binding to a new owner, also
      // the tear-off in `addTearDown(ViewModelBinding().dispose)`.
      return parent is ExpressionStatement ||
          parent is MethodInvocation &&
              parent.target == created &&
              parent.methodName.name != 'dispose' ||
          parent is PropertyAccess &&
              parent.target == created &&
              parent.propertyName.name != 'dispose';
    }
    // A setter, a map, or a field of another library is a new owner.
    if (holder is! VariableElement ||
        holder.library != context.libraryElement) {
      return false;
    }
    // A top-level or static binding lives as long as the process, as an
    // app-wide owner does, so it is never expected to be disposed.
    if (holder is TopLevelVariableElement ||
        holder is FieldElement && holder.isStatic) {
      return false;
    }
    final usage = _BindingUsage(holder);
    for (final unit in context.allUnits) {
      unit.unit.accept(usage);
    }
    return !usage.disposed && !usage.escaped;
  }

  bool _managed(InstanceCreationExpression node) {
    AstNode? parent = node.parent;
    while (parent != null) {
      if (parent is FunctionExpression) {
        final argument = _outermost(parent).parent;
        if (argument is NamedArgument && argument.name.lexeme == 'builder') {
          final spec = switch (argument.parent?.parent) {
            Expression(:final staticType) => staticType,
            SuperConstructorInvocation(:final element) =>
              element?.enclosingElement.thisType,
            _ => null,
          };
          if (_specArgument(spec) != null) return true;
        }
      }
      if (parent is MethodDeclaration) {
        final owner = parent.declaredFragment?.element.enclosingElement;
        return parent.name.lexeme == 'build' &&
            !parent.isStatic &&
            parent.parameters?.parameters.isEmpty == true &&
            owner is InterfaceElement &&
            _hasType(owner.thisType, 'ViewModelFactory');
      }
      if (parent is ConstructorDeclaration) {
        // @GenSpec may select the named factory `spec` as its managed builder.
        final owner = parent.thisOrAncestorOfType<ClassDeclaration>();
        return parent.factoryKeyword != null &&
            parent.name?.lexeme == 'spec' &&
            owner is ClassDeclaration &&
            owner.metadata.any(
              (annotation) =>
                  _inPackage(annotation.element, 'view_model_annotation') &&
                  annotation.element?.enclosingElement?.name == 'GenSpec',
            );
      }
      if (parent is ClassDeclaration) return false;
      parent = parent.parent;
    }
    return false;
  }

  bool _stored(MethodInvocation node) {
    final child = _outermost(node);
    final parent = child.parent;
    if (parent is VariableDeclaration && parent.initializer == child) {
      final declaration = parent.parent?.parent;
      return declaration is FieldDeclaration ||
          declaration is TopLevelVariableDeclaration;
    }
    if (parent is ConstructorFieldInitializer && parent.expression == child) {
      return true;
    }
    if (parent is AssignmentExpression && parent.rightHandSide == child) {
      final left = parent.leftHandSide;
      final element =
          parent.writeElement ??
          switch (left) {
            SimpleIdentifier() => left.element,
            PropertyAccess() => left.propertyName.element,
            PrefixedIdentifier() => left.identifier.element,
            _ => null,
          };
      if (element is PropertyAccessorElement) {
        // An explicit setter may transform its input instead of retaining it.
        return element.isOriginVariable;
      }
      return element is FieldElement || element is TopLevelVariableElement;
    }
    return false;
  }
}

bool _isDispose(Expression section) =>
    section is MethodInvocation && section.methodName.name == 'dispose';

/// The variable or explicit setter that an assignment writes.
Element? _written(AssignmentExpression node) =>
    _declared(node.writeElement) ?? _readElement(node.leftHandSide);

/// Records whether a binding variable is disposed or handed to a new owner.
class _BindingUsage extends RecursiveAstVisitor<void> {
  final VariableElement holder;
  bool disposed = false;
  bool escaped = false;

  _BindingUsage(this.holder);

  @override
  void visitPatternField(PatternField node) {
    // `case Host(:final binding)` gives the binding to a new variable.
    final element = node.element?.baseElement;
    if (element is PropertyAccessorElement &&
        element.variable.baseElement == holder) {
      escaped = true;
    }
    super.visitPatternField(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (_readElement(node) != holder) return;
    AstNode reference = node;
    final access = node.parent;
    if (access is PropertyAccess && access.propertyName == node ||
        access is PrefixedIdentifier && access.identifier == node) {
      reference = access!;
    }
    while (_passesOn(reference.parent, reference)) {
      reference = reference.parent!;
      if (reference is CascadeExpression &&
          reference.cascadeSections.any(_isDispose)) {
        disposed = true;
      }
    }
    switch (reference.parent) {
      case MethodInvocation(:final target, :final methodName)
          when target == reference:
        if (methodName.name == 'dispose') disposed = true;
      // A tear-off such as `addTearDown(binding.dispose)`.
      case PrefixedIdentifier(:final identifier):
        if (identifier.name == 'dispose') disposed = true;
      case PropertyAccess(:final propertyName):
        if (propertyName.name == 'dispose') disposed = true;
      case AssignmentExpression(:final leftHandSide)
          when leftHandSide == reference:
      case ConstructorFieldInitializer(:final fieldName)
          when fieldName == reference:
      case ExpressionStatement() ||
          BinaryExpression() ||
          IsExpression() ||
          InterpolationExpression() ||
          CommentReference():
        break;
      // Everything else can give the binding to a new owner.
      default:
        escaped = true;
    }
  }
}

/// Values of final variables and single-expression getters in this library.
class _Values extends RecursiveAstVisitor<void> {
  final values = <Element, Expression>{};

  static Map<Element, Expression> of(RuleContext context) {
    final visitor = _Values();
    for (final unit in context.allUnits) {
      unit.unit.accept(visitor);
    }
    return visitor.values;
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    final initializer = node.initializer;
    if (element != null &&
        initializer != null &&
        (node.isFinal || node.isConst)) {
      values[element.baseElement] = initializer;
    }
    super.visitVariableDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if (node.isGetter) _getter(node.declaredFragment?.element, node.body);
    super.visitMethodDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.isGetter) {
      _getter(node.declaredFragment?.element, node.functionExpression.body);
    }
    super.visitFunctionDeclaration(node);
  }

  void _getter(Element? element, FunctionBody body) {
    final value = _returned(body);
    if (element != null && value != null) values[element.baseElement] = value;
  }
}

/// A resolution that [_Collisions] compares. Its [function] gives the binding
/// variable another value at [before] places in front of it and at [after]
/// places behind it.
typedef _Site = ({
  MethodInvocation node,
  Object spec,
  bool varies,
  FunctionBody? function,
  int before,
  int after,
});

/// Unkeyed resolutions that silently reuse another instance in one binding.
///
/// Identity is the resolved type plus key, so within one binding every
/// unkeyed resolution of a type returns the first instance created. Two
/// different specs, or one parameterized spec called with different
/// arguments, therefore collide. A site whose argument reads a variable
/// declared in an enclosing loop, closure, or method parameter collides
/// with itself, unless every run has a binding of its own.
class _Collisions {
  final RuleContext context;
  final _keys = _SpecKeys();
  final _writes = _Writes();
  final _replacements = <Element, Map<AstNode, List<AstNode>>>{};
  final sites = <MethodInvocation, String>{};

  _Collisions(this.context) {
    for (final unit in context.allUnits) {
      unit.unit.accept(_writes);
    }
    final groups =
        <(Element, Element?, DartType, FunctionBody?), List<_Site>>{};
    void visit(MethodInvocation node) {
      if (!_calls(node, _resolveMethods)) return;
      final type = node.staticType;
      final scope = _bindingScope(node);
      final factory = _factoryOf(node.argumentList);
      if (type is! InterfaceType || scope == null || factory == null) return;
      final Element? spec;
      ArgumentList? arguments;
      if (factory is FunctionExpressionInvocation) {
        spec = _readElement(factory.function);
        arguments = factory.argumentList;
      } else {
        spec = _readElement(factory);
      }
      if (spec == null || !_keys.isUnkeyed(spec)) return;
      // Classes that inherit one field have a binding each.
      final owner = scope is FieldElement ? _receiver(node) : null;
      final function = node.thisOrAncestorOfType<FunctionBody>();
      final places = _replacementsOf(scope)[function] ?? const <AstNode>[];
      final before = places.where((it) => it.end <= node.offset).length;
      // Every function can find another binding in a variable that is replaced.
      final within = _isReplaced(scope) ? function : null;
      // At run time, an extension type is the type that it wraps.
      final erased = type.extensionTypeErasure;
      groups.putIfAbsent((scope, owner, erased, within), () => []).add((
        node: node,
        spec: (spec, arguments?.toSource()),
        varies: arguments != null && _varies(arguments, scope),
        function: function,
        before: before,
        after: places.length - before,
      ));
    }

    for (final unit in context.allUnits) {
      unit.unit.accept(_Invocations(visit));
    }
    for (final MapEntry(key: (_, _, type, _), value: group) in groups.entries) {
      for (final site in group) {
        // The first resolution that can go through the same binding. One function
        // can only find the binding that another one leaves behind.
        final first = group.firstWhere(
          (it) => it.function == site.function
              ? it.before == site.before
              : it.after == 0 && site.before == 0 ||
                    it.before == 0 && site.after == 0,
        );
        if (site.varies || site.spec != first.spec) {
          sites[site.node] = type.getDisplayString();
        }
      }
    }
  }

  /// The class or mixin that `this` is at [node], also in an extension on it.
  static Element? _receiver(AstNode node) {
    final extension = node
        .thisOrAncestorOfType<ExtensionDeclaration>()
        ?.declaredFragment
        ?.element;
    return switch (extension?.extendedType) {
      null => _enclosingType(node),
      InterfaceType(:final element) => element,
      _ => extension,
    };
  }

  /// The binding a resolution goes through: one owner type for its own
  /// binding, or a variable that holds a binding. Other receivers can hold
  /// different bindings per object and are skipped.
  static Element? _bindingScope(MethodInvocation node) {
    final target = node.realTarget;
    if (target == null || _ownBinding(node)) return _enclosingType(node);
    if (_unwrap(target) is! SimpleIdentifier) return null;
    final element = _readElement(target);
    return element is VariableElement && !_inPackage(element) ? element : null;
  }

  /// Whether every function can find another binding in the variable [scope],
  /// as every test does in one that `setUp` assigns. How another library uses
  /// its variables is unknown.
  bool _isReplaced(Element scope) =>
      scope is VariableElement &&
      scope is! FieldElement &&
      !scope.isFinal &&
      (scope.library != context.libraryElement ||
          _replacementsOf(scope).isNotEmpty);

  /// The places that give [variable] another value, for every node around them:
  /// its assignments, and the names of functions that make one.
  Map<AstNode, List<AstNode>> _replacementsOf(Element variable) =>
      _replacements.putIfAbsent(variable, () {
        final elements = [variable];
        final seen = {variable};
        final places = <AstNode, List<AstNode>>{};
        while (elements.isNotEmpty) {
          for (final place
              in _writes.places[elements.removeLast()] ?? const <AstNode>[]) {
            Element? function;
            for (AstNode? node = place; node != null; node = node.parent) {
              places.putIfAbsent(node, () => []).add(place);
              if (node is FunctionDeclaration || node is MethodDeclaration) {
                function ??= (node as Declaration).declaredFragment?.element;
              }
            }
            if (function != null && seen.add(function)) elements.add(function);
          }
        }
        return places;
      });

  /// Whether [arguments] can change while the binding of [scope] stays the
  /// same.
  bool _varies(ArgumentList arguments, Element scope) {
    final used = <Element>{};
    arguments.accept(_Locals(used));
    if (used.isEmpty) return false;
    bool isUsedFrom(AstNode? node) =>
        node != null && used.any((it) => _declares(node, it));
    for (AstNode? node = arguments.parent; node != null; node = node.parent) {
      if (node is ClassDeclaration || node is CompilationUnit) return false;
      final isMember =
          node is MethodDeclaration ||
          node is FunctionDeclaration ||
          node is ConstructorDeclaration;
      if (!isMember &&
          node is! ForStatement &&
          node is! ForElement &&
          node is! WhileStatement &&
          node is! DoStatement &&
          node is! FunctionExpression) {
        continue;
      }
      // Then every run of [node] has a binding of its own.
      if (_declares(node, scope) || _replacementsOf(scope).containsKey(node)) {
        return false;
      }
      if (isMember || node is FunctionExpression && _isReplaced(scope)) {
        // A `build` context is fixed per owner; other parameters vary by call.
        return isUsedFrom(switch (node) {
          MethodDeclaration() when node.name.lexeme != 'build' =>
            node.parameters,
          FunctionExpression() => node.parameters,
          _ => null,
        });
      }
      if (isUsedFrom(node)) return true;
    }
    return false;
  }
}

class _Invocations extends RecursiveAstVisitor<void> {
  final void Function(MethodInvocation node) onInvocation;
  _Invocations(this.onInvocation);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    onInvocation(node);
    super.visitMethodInvocation(node);
  }
}

class _Locals extends RecursiveAstVisitor<void> {
  final Set<Element> elements;
  _Locals(this.elements);

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    if (element is LocalVariableElement || element is FormalParameterElement) {
      elements.add(element!.baseElement);
    }
  }
}

/// Whether [node] declares [element], a local variable or parameter that code
/// in the same file uses.
bool _declares(AstNode node, Element element) {
  if (element is! LocalVariableElement && element is! FormalParameterElement) {
    return false;
  }
  final offset = element.firstFragment.nameOffset;
  return offset != null && node.offset <= offset && offset < node.end;
}

/// Collects where variables get another value and where functions are named,
/// because those can assign them. A `??=` keeps the value that is there.
class _Writes extends RecursiveAstVisitor<void> {
  final places = <Element, List<AstNode>>{};

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    if (node.operator.type == TokenType.EQ) _add(_written(node), node);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitAssignedVariablePattern(AssignedVariablePattern node) =>
      _add(node.element, node);

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final element = node.element;
    if (element is ExecutableElement) _add(element, node);
  }

  void _add(Element? element, AstNode node) {
    if (element == null) return;
    places.putIfAbsent(element.baseElement, () => []).add(node);
  }
}

/// Reads spec declarations, including imported ones, to learn whether they
/// set a key. Unknown initializers are never guessed to be unkeyed.
class _SpecKeys {
  final _parsed = <LibraryElement, ParsedLibraryResult?>{};
  final _unkeyed = <Element, bool>{};

  bool isUnkeyed(Element element) => _unkeyed.putIfAbsent(element, () {
    if (element is! TopLevelVariableElement && element is! FieldElement) {
      return false;
    }
    final variable = element as VariableElement;
    final library = variable.library;
    if (!(variable.isFinal || variable.isConst) ||
        library == null ||
        !_specClasses.any((name) => _hasType(variable.type, name))) {
      return false;
    }
    final parsed = _parsed.putIfAbsent(library, () {
      final result = variable.session?.getParsedLibraryByElement(library);
      return result is ParsedLibraryResult ? result : null;
    });
    final declaration = parsed
        ?.getFragmentDeclaration(variable.firstFragment)
        ?.node;
    if (declaration is! VariableDeclaration) return false;
    final arguments = _parsedSpec(declaration.initializer);
    if (arguments == null) return false;
    final key = _argument(arguments, 'key');
    return key == null || _literalResult(key) is NullLiteral;
  });
}

/// Per-analysis state never survives edits or leaks between packages.
class _Dependencies {
  final RuleContext context;
  final _edges = <InterfaceElement, Set<InterfaceElement>>{};
  final _parsed = <LibraryElement, ParsedLibraryResult?>{};

  _Dependencies(this.context) {
    for (final unit in context.allUnits) {
      unit.unit.accept(_EdgeVisitor(_edges));
    }
  }

  List<InterfaceElement>? path(
    InterfaceElement from,
    InterfaceElement to,
    Set<InterfaceElement> seen,
  ) {
    if (from == to) return [from];
    if (!seen.add(from)) return null;
    for (final next in _children(from)) {
      final tail = path(next, to, seen);
      if (tail != null) return [from, ...tail];
    }
    return null;
  }

  Set<InterfaceElement> _children(InterfaceElement type) => _edges.putIfAbsent(
    type,
    () {
      final children = <InterfaceElement>{};
      // A same-named getter overridden by an application is not the framework
      // dependency binding. Parsed bodies alone cannot resolve that receiver.
      final binding = type.lookUpGetter(
        name: 'viewModelBinding',
        library: type.library,
      );
      if (!_inPackage(binding)) return children;
      // Imported libraries have resolved signatures but no resolved bodies in
      // a synchronous lint callback. Follow only directly returned resolutions
      // in typed getters/fields; do not guess from arbitrary method names.
      final parsed = _parsed.putIfAbsent(type.library, () {
        final result = type.session?.getParsedLibraryByElement(type.library);
        return result is ParsedLibraryResult ? result : null;
      });
      if (parsed == null) return children;
      for (final getter in type.getters.where((g) => !g.isStatic)) {
        final resultType = getter.returnType;
        if (!_isVm(resultType) || resultType is! InterfaceType) continue;
        final Fragment fragment = getter.isOriginVariable
            ? getter.variable.firstFragment
            : getter.firstFragment;
        final declaration = parsed.getFragmentDeclaration(fragment)?.node;
        Expression? value;
        if (declaration is MethodDeclaration) {
          value = _returned(declaration.body);
        } else if (declaration is VariableDeclaration) {
          value = declaration.initializer;
        }
        if (value != null) value = _unwrap(value);
        if (value is MethodInvocation &&
            _ownBinding(value) &&
            const {'read', 'watch'}.contains(value.methodName.name)) {
          children.add(resultType.element);
        }
      }
      return children;
    },
  );
}

class _EdgeVisitor extends RecursiveAstVisitor<void> {
  final Map<InterfaceElement, Set<InterfaceElement>> edges;
  _EdgeVisitor(this.edges);

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (_isResolution(node) && _ownBinding(node)) {
      final owner = node
          .thisOrAncestorOfType<ClassDeclaration>()
          ?.declaredFragment
          ?.element;
      final target = node.staticType;
      if (owner != null && _isVm(owner.thisType) && target is InterfaceType) {
        edges.putIfAbsent(owner, () => {}).add(target.element);
      }
    }
    super.visitMethodInvocation(node);
  }
}
