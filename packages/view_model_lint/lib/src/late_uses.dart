part of 'rules.dart';

/// Whether [library] can use [variable] after the binding is disposed that its
/// [initializer] resolves through. The variable still has its ViewModel then,
/// but a getter in its place would throw.
bool _isUsedLate(
  VariableDeclaration variable,
  Expression initializer,
  ResolvedLibraryResult library,
) {
  var isAppWide = true;
  initializer.accept(
    _Invocations((call) {
      if (!_isRetainable(call)) return;
      final binding = _readElement(call.realTarget);
      if (binding is VariableElement && binding.isStatic) {
        final usage = _BindingUsage(binding);
        for (final unit in library.units) {
          unit.unit.accept(usage);
        }
        if (!usage.disposed) return;
      }
      isAppWide = false;
    }),
  );
  final element = variable.declaredFragment?.element.baseElement;
  return !isAppWide && element != null && _LateUses(library).includes(element);
}

/// Finds what code can use after a binding is disposed: in the cleanup of a
/// ViewModel, behind the disposal, and behind a gap in which others can dispose
/// the binding, such as an `await`.
///
/// Code that is `isDeferred` runs some time after the code around it, but only
/// while its widget exists.
class _LateUses extends GeneralizingAstVisitor<void> {
  /// Where each element is read, called, or set.
  final _uses = <Element, List<AstNode>>{};

  /// Code that waits or disposes a binding, and what is around it that can go
  /// on afterwards.
  final _gaps = <AstNode>{};

  /// Functions that dispose a binding, and the calls that do so.
  final _disposing = <FunctionBody>{};
  final _disposals = <AstNode>[];

  final _seen = <(Element, bool, bool)>{};

  _LateUses(ResolvedLibraryResult library) {
    for (final unit in library.units) {
      unit.unit.accept(this);
    }
    _disposals.forEach(_addDisposal);
  }

  @override
  void visitNode(AstNode node) {
    switch (node) {
      case Comment():
        return;
      case SimpleIdentifier(:final element):
        _addUse(element, switch (node.parent) {
          final MethodInvocation call when call.methodName == node => call,
          final PropertyAccess access when access.propertyName == node =>
            access,
          final PrefixedIdentifier access when access.identifier == node =>
            access,
          _ => node,
        });
      case PatternField(:final element):
        _addUse(element, node);
      case CompoundAssignmentExpression():
        _addUse(node.readElement, node);
        _addUse(node.writeElement, node);
      case AwaitExpression() ||
              YieldStatement() ||
              ForLoop(awaitKeyword: Token())
          when _function(node)?.isAsynchronous ?? false:
        _addGap(node);
      case MethodInvocation() when _isDisposal(node):
        _disposals.add(node);
    }
    super.visitNode(node);
  }

  void _addUse(Element? element, AstNode node) {
    final declared = _declared(element);
    if (declared != null) _uses.putIfAbsent(declared, () => []).add(node);
  }

  void _addGap(AstNode node) {
    // After an error, `catch` and `finally` go on even behind a `return`.
    final isTried = node.thisOrAncestorOfType<TryStatement>() != null;
    for (
      AstNode? around = node;
      around != null &&
          around is! FunctionBody &&
          (isTried || !_leaves(around));
      around = around.parent
    ) {
      _gaps.add(around);
    }
  }

  /// A function that disposes a binding does so wherever it is called.
  void _addDisposal(AstNode node) {
    _addGap(node);
    final function = _function(node);
    if (function != null && _disposing.add(function)) {
      _uses[_owner(function)]?.forEach(_addDisposal);
    }
  }

  /// Whether [node] disposes a binding, by itself or with the host that has it.
  static bool _isDisposal(MethodInvocation node) {
    final type = node.realTarget?.staticType ?? _enclosingType(node)?.thisType;
    return switch (node.methodName.name) {
      'dispose' =>
        _hasType(type, 'ViewModelBinding') ||
            _hasType(type, 'ViewModelStateMixin'),
      'onDispose' => _isVm(type),
      _ => false,
    };
  }

  static FunctionBody? _function(AstNode node) =>
      node.thisOrAncestorOfType<FunctionBody>();

  /// The function or member that has the [body], unless it is a constructor or
  /// has no name.
  static Element? _owner(FunctionBody body) => switch (body.parent) {
    MethodDeclaration(:final declaredFragment) ||
    FunctionExpression(
      parent: FunctionDeclaration(:final declaredFragment),
    ) => declaredFragment?.element,
    _ => null,
  };

  /// Whether nothing in the function runs behind [node], as behind a `return`,
  /// or with [orJumps], nothing in the block around it.
  static bool _leaves(AstNode? node, {bool orJumps = false}) => switch (node) {
    Block(:final statements) || SwitchMember(:final statements) => _leaves(
      statements.lastOrNull,
      orJumps: orJumps,
    ),
    ReturnStatement() ||
    ExpressionStatement(expression: ThrowExpression()) => true,
    BreakStatement() || ContinueStatement() => orJumps,
    _ => false,
  };

  /// Whether [element] can be used after a binding is disposed. If it
  /// [isOverridden], that is about the member that overrides it, which `super`
  /// does not use.
  bool includes(
    Element element, {
    bool isDeferred = false,
    bool isOverridden = false,
  }) {
    if (!_seen.add((element, isDeferred, isOverridden))) return false;
    bool isLate(AstNode use) {
      final isCall = use is MethodInvocation;
      if (isOverridden && isCall && use.target is SuperExpression) return false;
      final isFunction =
          element is ExecutableElement && element is! PropertyAccessorElement;
      return isFunction && !isCall
          ? _isCalledLate(use, isDeferred: isDeferred)
          : _isUseLate(use, isDeferred: isDeferred);
    }

    if (_uses[element]?.any(isLate) ?? false) return true;
    final type = element.enclosingElement;
    final name = Name.forElement(element);
    if (type is! InterfaceElement || name == null) return false;
    final overridden = type.getOverridden(name) ?? const [];
    return overridden.any(
      (it) =>
          includes(_declared(it)!, isDeferred: isDeferred, isOverridden: true),
    );
  }

  /// Whether [node] can read, call, or set something after a binding is
  /// disposed. It does so when its target and its arguments are known.
  bool _isUseLate(AstNode node, {required bool isDeferred}) =>
      node.childEntities.any(_gaps.contains) ||
      _isLate(node, isDeferred: isDeferred);

  /// Whether [node] can run after a binding is disposed.
  bool _isLate(AstNode node, {required bool isDeferred}) {
    final parent = node.parent;
    if (node is FunctionBody) return _isRunLate(node, isDeferred: isDeferred);
    if (parent is VariableDeclaration) {
      final variable = parent.declaredFragment?.element;
      // Its value is computed when something uses it.
      if (variable is PropertyInducingElement) {
        return includes(variable.baseElement, isDeferred: isDeferred);
      }
    } else if (parent == null || parent is Declaration) {
      return false;
    }
    if (_isChecked(node)) return false;
    final before = parent!.childEntities.takeWhile((it) => it != node);
    for (final part in before.toList().reversed) {
      if (part is IfStatement &&
          _leaves(part.thenStatement, orJumps: true) &&
          !_gaps.contains(part.elseStatement) &&
          _exists(part.expression, false)) {
        return false;
      }
      if (_gaps.contains(part) && !_isAlternative(part, node)) return true;
    }
    final isBehindAll =
        // The next round of a loop runs behind this one.
        parent is ForLoop && node is! ForEachParts ||
        parent is WhileStatement ||
        parent is DoStatement ||
        // A pattern takes apart the value that is behind it.
        node is DartPattern;
    return isBehindAll && _gaps.contains(parent) ||
        isDeferred && _isDetached(parent) ||
        _isLate(parent, isDeferred: isDeferred);
  }

  /// Whether [node] does not run if [part] of the same parent does.
  static bool _isAlternative(Object part, AstNode node) =>
      switch (node.parent) {
        IfStatement(thenStatement: final AstNode first) ||
        ConditionalExpression(
          thenExpression: final AstNode first,
        ) => part == first,
        _ =>
          part is SwitchMember ||
              part is SwitchExpressionCase ||
              part is CatchClause && node is CatchClause,
      };

  /// Whether a condition before [node] only lets it run while the binding
  /// exists.
  bool _isChecked(AstNode node) {
    final (condition, value) = switch (node.parent) {
      IfStatement(:final expression, :final thenStatement) => (
        expression,
        node == thenStatement,
      ),
      ConditionalExpression(:final condition, :final thenExpression) => (
        condition,
        node == thenExpression,
      ),
      WhileStatement(:final condition) => (condition, true),
      BinaryExpression(:final leftOperand, :final operator) => (
        leftOperand,
        operator.type == TokenType.AMPERSAND_AMPERSAND,
      ),
      _ => (null, false),
    };
    return condition != null && node != condition && _exists(condition, value);
  }

  /// Whether the binding exists where [condition] has turned out as [value].
  bool _exists(Expression condition, bool value) {
    condition = _unwrap(condition);
    if (condition is PrefixExpression) {
      return _exists(condition.operand, !value);
    }
    if (condition is BinaryExpression) {
      final both = value ? TokenType.AMPERSAND_AMPERSAND : TokenType.BAR_BAR;
      return condition.operator.type == both &&
          (_exists(condition.rightOperand, value) ||
              _exists(condition.leftOperand, value) &&
                  !_gaps.contains(condition.rightOperand));
    }
    final check = _readElement(condition);
    if (value) return check?.name == 'mounted' && _inPackage(check, 'flutter');
    final target = switch (condition) {
      PrefixedIdentifier(:final prefix) => prefix,
      PropertyAccess(:final realTarget) => realTarget,
      _ => null,
    };
    return check?.name == 'isDisposed' &&
        _inPackage(check) &&
        !_isOther(target);
  }

  /// Whether [target] is another ViewModel. It can exist for longer or shorter
  /// than the one that refers to it.
  static bool _isOther(Expression? target) =>
      target is! ThisExpression && _isVm(target?.staticType);

  /// Whether the function with the [body] can run after a binding is disposed.
  bool _isRunLate(FunctionBody body, {required bool isDeferred}) {
    if (isDeferred && _disposing.contains(body)) return true;
    final function = body.parent!;
    if (function is FunctionExpression &&
        function.parent is! FunctionDeclaration) {
      return _isCalledLate(function, isDeferred: isDeferred);
    }
    final owner = _owner(body);
    final type = owner?.enclosingElement;
    // A ViewModel disposes its binding before it calls `dispose()`.
    final isCleanup =
        owner?.name == 'dispose' &&
        type is InterfaceElement &&
        _isVm(type.thisType);
    return isCleanup ||
        owner != null && includes(owner, isDeferred: isDeferred);
  }

  /// Whether the function that [node] refers to can be called after a binding
  /// is disposed.
  bool _isCalledLate(AstNode node, {required bool isDeferred}) {
    node = _outermost(node);
    final parent = node.parent;
    final list = parent is NamedArgument ? parent.parent : parent;
    final call = list is ArgumentList ? list.parent : null;
    if (call is Expression && (_callsNow(call) || _isCancelled(call))) {
      return _isUseLate(call, isDeferred: isDeferred);
    }
    return !_isInWidget(node) || _isLate(node, isDeferred: true);
  }

  static Element? _callee(AstNode call) => switch (call) {
    MethodInvocation(:final methodName) => methodName.element,
    InstanceCreationExpression(:final constructorName) =>
      constructorName.element,
    _ => null,
  };

  /// Whether [call] keeps a function for later, even without the host.
  static bool _isDetached(AstNode call) {
    final callee = _callee(call);
    if (_inPackage(callee)) return callee!.name == 'addDispose';
    return callee?.library?.isDartAsync == true ||
        call is Expression &&
            call.staticType?.element?.library?.isDartAsync == true;
  }

  /// Whether [call] calls the functions that it is given before it returns, or
  /// only as long as the binding exists that listens with them.
  static bool _callsNow(Expression call) {
    if (_isDetached(call)) return false;
    final callee = _callee(call);
    final target = call is MethodInvocation ? call.realTarget : null;
    if (_inPackage(callee)) {
      return !_listenMethods.contains(callee!.name) || !_isOther(target);
    }
    final type = target?.staticType;
    return callee?.library?.isDartCore == true ||
        type is InterfaceType &&
            [type, ...type.allSupertypes].any((it) => it.isDartCoreIterable);
  }

  /// Whether the cleanup of the host stops what [call] starts, as in
  /// `addDispose(stream.listen(save).cancel)`.
  bool _isCancelled(Expression call) {
    if (call.staticType?.isDartAsyncFuture ?? false) return false;
    bool isAddDispose(AstNode node) =>
        node is MethodInvocation && _calls(node, const {'addDispose'});
    bool isCleanup(AstNode node) =>
        isAddDispose(node) ||
        node is MethodDeclaration &&
            const {'dispose', 'onDispose'}.contains(node.name.lexeme);
    final variable = switch (call.parent) {
      VariableDeclaration(:final declaredFragment) =>
        declaredFragment?.element.baseElement,
      final AssignmentExpression assignment => _written(assignment),
      _ => null,
    };
    final uses = _uses[variable] ?? const [];
    return call.parent!.thisOrAncestorMatching(isAddDispose) != null ||
        uses.any(
          (use) =>
              use is! AssignmentExpression &&
              use.thisOrAncestorMatching(isCleanup) != null,
        );
  }

  /// Whether [node] is code of a widget. The functions that it hands over, such
  /// as `onTap`, run while the widget exists.
  static bool _isInWidget(AstNode node) {
    final type = _Collisions._receiver(node);
    return type is InterfaceElement &&
        type.allSupertypes.any(
          (it) =>
              const {'State', 'Widget'}.contains(it.element.name) &&
              _inPackage(it.element, 'flutter'),
        );
  }
}
