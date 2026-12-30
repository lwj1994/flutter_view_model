# view_model_lint rules

Good and bad examples for every diagnostic reported by `view_model_lint`.
Enable the plugin as described in the [README](README.md). Eleven rules are
warnings enabled by default; `view_model_cached_lookup` is an opt-in info.
Rules with a quick fix offer it from the IDE lightbulb, and
`view_model_lint_fix` applies them across a package; `dart fix` cannot apply
plugin fixes. See [Quick fixes](README.md#quick-fixes).

| Rule | Default | Catches |
| --- | --- | --- |
| [`view_model_dependency_cycle`](#view_model_dependency_cycle) | warning | ViewModels that resolve each other |
| [`view_model_cached_instance`](#view_model_cached_instance) | warning | A resolved ViewModel kept in a field |
| [`view_model_alive_forever_key`](#view_model_alive_forever_key) | warning | `aliveForever` without a key |
| [`view_model_unmanaged_construction`](#view_model_unmanaged_construction) | warning | A ViewModel constructed outside a builder |
| [`view_model_listen_in_build`](#view_model_listen_in_build) | warning | A listener registered on every build |
| [`view_model_instance_handoff`](#view_model_instance_handoff) | warning | A ViewModel passed through a constructor |
| [`view_model_identity_collision`](#view_model_identity_collision) | warning | Unkeyed resolutions that share one instance |
| [`view_model_spec_type_mismatch`](#view_model_spec_type_mismatch) | warning | A spec resolved, or handed on, as another type than it declares |
| [`view_model_selector_with_watch`](#view_model_selector_with_watch) | warning | A selector widget fed by `watch` |
| [`view_model_undisposed_binding`](#view_model_undisposed_binding) | warning | A `ViewModelBinding` that is never disposed |
| [`view_model_temporary_spec`](#view_model_temporary_spec) | warning | A spec that is not a top-level or static variable |
| [`view_model_cached_lookup`](#view_model_cached_lookup) | off (info) | A cached query used instead of a spec |

## Shared declarations

The examples below use these declarations:

```dart
import 'package:flutter/material.dart';
import 'package:view_model/view_model.dart';

class CounterState {
  const CounterState(this.count);
  final int count;
}

class CounterViewModel extends StateViewModel<CounterState> {
  CounterViewModel() : super(state: const CounterState(0));

  void increment() => setState(CounterState(state.count + 1));
}

class UserViewModel with ViewModel {
  UserViewModel(this.userId);
  final String userId;
}

final counterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
);

final userSpec = ViewModelSpec.arg<UserViewModel, String>(
  builder: UserViewModel.new,
  key: (userId) => ('user', userId),
);
```

A `State<CounterPage>` in an example belongs to an ordinary `StatefulWidget`
named `CounterPage`.

## `view_model_dependency_cycle`

Two or more ViewModels resolve each other through their own
`viewModelBinding`. Resolving any of them can recurse until the runtime cycle
check throws.

**Bad**

```dart
final sessionSpec = ViewModelSpec<SessionViewModel>(
  builder: SessionViewModel.new,
);
final cartSpec = ViewModelSpec<CartViewModel>(builder: CartViewModel.new);

class SessionViewModel with ViewModel {
  CartViewModel get cart => viewModelBinding.read(cartSpec);
}

class CartViewModel with ViewModel {
  SessionViewModel get session => viewModelBinding.read(sessionSpec);
}
```

**Good**

Keep dependencies pointing one way. Move state that both sides need into the
lower-level module.

```dart
final sessionSpec = ViewModelSpec<SessionViewModel>(
  builder: SessionViewModel.new,
);
final cartSpec = ViewModelSpec<CartViewModel>(builder: CartViewModel.new);

class SessionViewModel with ViewModel {
  String? userId;
}

class CartViewModel with ViewModel {
  SessionViewModel get session => viewModelBinding.read(sessionSpec);
}
```

The rule compares types. If keys make the instances distinct on purpose,
suppress the warning with a reason.

## `view_model_cached_instance`

The result of `read`, `watch`, their host extensions, or a single cached query
is stored in a field or top-level variable. After `recycle` or disposal, the
field still points at the old, disposed generation. The type of the field can also
be a type parameter, as in `late final VM viewModel` of a base page class with
`VM extends ViewModel`. The rule also finds a resolution inside a cascade, `?:`,
`??`, a switch expression, or a cast, as in
`late final counter = viewModelBinding.read(counterSpec)..increment()`.

Quick fix: a `final` or `late final` field, or a top-level variable, becomes a
getter. It is not offered where every access could resolve another instance: if
an argument is a new object, as in `read(itemSpec(Object()))`, the result of a
function, or a getter of the library that creates a value, store that argument in
a field first. The fix cannot tell what a getter of another library does. Nor is
it offered for a private field that the library reads as a promoted type, as after
`if (_auth != null)`, because Dart does not promote getters.

The fix is also not offered if the library can use the ViewModel after the
binding is disposed. The field still has it then, but a getter would throw:

- in the `dispose()` of a ViewModel, in an `addDispose` callback, or after
  `super.onDispose(arg)`;
- after `super.dispose()` in a `State`, or after the `dispose()` of a binding;
- after an `await` or a `yield`, unless the code checks `isDisposed` or `mounted`
  in between;
- in a callback that other code can call later, such as that of a `Timer`, a
  `Future`, or a `Stream`, unless the cleanup cancels it.

Change that code before you write the getter by hand: add the check, read the
ViewModel into a local variable before the `await`, or move the cleanup to
`onDispose`, before `super.onDispose(arg)`. The fix cannot tell how another
library uses a public field.

**Bad**

```dart
class CheckoutViewModel with ViewModel {
  late final CounterViewModel counter = viewModelBinding.read(counterSpec);
}

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel? counter;

  @override
  void initState() {
    super.initState();
    counter = viewModelBinding.watch(counterSpec);
  }

  @override
  Widget build(BuildContext context) => Text('${counter?.state.count}');
}
```

**Good**

Resolve in a getter on every access. A local variable inside one method call
is fine.

```dart
class CheckoutViewModel with ViewModel {
  CounterViewModel get counter => viewModelBinding.read(counterSpec);

  void submit() {
    final counter = this.counter;
    counter.increment();
  }
}

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get counter => viewModelBinding.watch(counterSpec);

  @override
  Widget build(BuildContext context) => Text('${counter.state.count}');
}
```

## `view_model_alive_forever_key`

`aliveForever: true` keeps an instance after its last owner leaves. Without a
key, nothing can find that instance again, and the runtime rejects it before
the builder runs.

Quick fix: adds `key: 'auth'` for `authSpec`, or `(arg) => ('userCache', arg)`
for a parameterized spec. Two specs of one type with an equal key share an
instance, so the name gets a number, as in `'auth2'`, if another spec of that
type in the library has it. The fix does not check other libraries. It is not
offered for a spec that uses its scope, such as the parameter of a method,
because the key has to include that value.

**Bad**

```dart
class AuthViewModel with ViewModel {}

final authSpec = ViewModelSpec<AuthViewModel>(
  builder: AuthViewModel.new,
  aliveForever: true,
);

final userCacheSpec = ViewModelSpec.arg<UserViewModel, String>(
  builder: UserViewModel.new,
  aliveForever: (_) => true,
);
```

**Good**

```dart
class AuthViewModel with ViewModel {}

final authSpec = ViewModelSpec<AuthViewModel>(
  builder: AuthViewModel.new,
  key: 'auth',
  aliveForever: true,
);

final userCacheSpec = ViewModelSpec.arg<UserViewModel, String>(
  builder: UserViewModel.new,
  key: (userId) => ('user', userId),
  aliveForever: (_) => true,
);
```

To share one instance between pages, a key alone is usually enough. The
instance is disposed after the last page leaves, so `aliveForever` is not
needed.

## `view_model_unmanaged_construction`

A ViewModel is constructed outside a spec builder, `ViewModelFactory.build`,
or a `@GenSpec` factory named `spec`. No binding owns it, so it never gets
lifecycle callbacks or automatic disposal.

**Bad**

```dart
void main() {
  final counter = CounterViewModel();
  counter.increment();
}
```

**Good**

```dart
void main() {
  final binding = ViewModelBinding();
  binding.read(counterSpec).increment();
  binding.dispose();
}
```

Construct the ViewModel in the spec builder, as `counterSpec` does, and
resolve the spec through a binding. This also applies in tests.

## `view_model_listen_in_build`

`listen`, `listenState`, or `listenStateSelect` runs in `build`,
`didUpdateWidget`, `didChangeDependencies`, a binding's `onUpdate`, or a
getter. Bindings do not deduplicate listeners, so each rebuild or access adds
another one, and the callback runs once per registration.

**Bad**

```dart
class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  @override
  Widget build(BuildContext context) {
    viewModelBinding.listenState<CounterViewModel, CounterState>(
      counterSpec,
      onChanged: (previous, state) => debugPrint('count ${state.count}'),
    );
    return Text('${viewModelBinding.watch(counterSpec).state.count}');
  }
}

class BadgeViewModel with ViewModel {
  CounterViewModel get counter {
    viewModelBinding.listen(counterSpec, onChanged: notifyListeners);
    return viewModelBinding.read(counterSpec);
  }
}
```

**Good**

Register once, in `initState` for a widget or in `onCreate` for a ViewModel.
The binding removes the listener when it is disposed.

```dart
class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  @override
  void initState() {
    super.initState();
    viewModelBinding.listenState<CounterViewModel, CounterState>(
      counterSpec,
      onChanged: (previous, state) => debugPrint('count ${state.count}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Text('${viewModelBinding.watch(counterSpec).state.count}');
  }
}

class BadgeViewModel with ViewModel {
  @override
  void onCreate(InstanceArg arg) {
    super.onCreate(arg);
    viewModelBinding.listen(counterSpec, onChanged: notifyListeners);
  }

  CounterViewModel get counter => viewModelBinding.read(counterSpec);
}
```

A listener registered inside a callback, such as `onPressed`, is not reported.
It still adds a listener each time the callback runs.

The `listen` method of a ViewModel, unlike that of a binding, returns a callback
that removes the listener. The rule does not report a call that keeps it, as in
`_cancel = counter.listen(...)`. Run the old callback before you add the next
listener.

## `view_model_instance_handoff`

A constructor parameter has a ViewModel type, so a resolved instance moves to
an owner that never bound it. The receiver can keep a disposed or recycled
generation alive. A parameter whose type is a type parameter, such as `T value` in
`Holder<T extends ViewModel>`, is not reported.

**Bad**

```dart
class CounterLabel extends StatelessWidget {
  const CounterLabel({super.key, required this.counter});
  final CounterViewModel counter;

  @override
  Widget build(BuildContext context) => Text('${counter.state.count}');
}

class ReportViewModel with ViewModel {
  ReportViewModel(this.counter);
  final CounterViewModel counter;
}
```

**Good**

Pass plain data, or let the receiver resolve the same keyed spec through its own
binding. Without the key, each binding would get a counter of its own.

```dart
final sharedCounterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
  key: 'shared-counter',
);

class CounterLabel extends StatelessWidget {
  const CounterLabel({super.key, required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => Text('$count');
}

class CounterBadge extends StatelessWidget with ViewModelStatelessMixin {
  CounterBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Text('${viewModelBinding.watch(sharedCounterSpec).state.count}');
  }
}

class ReportViewModel with ViewModel {
  CounterViewModel get counter => viewModelBinding.read(sharedCounterSpec);
}
```

## `view_model_identity_collision`

Instance identity is the ViewModel type, including its type arguments, plus the
key. Within one binding, every unkeyed resolution of a type returns the first
instance created. Two different specs, or one parameterized spec called with
different arguments, silently share that instance.

**Bad**

```dart
class ItemViewModel with ViewModel {
  ItemViewModel(this.id);
  final String id;
}

final itemSpec = ViewModelSpec.arg<ItemViewModel, String>(
  builder: ItemViewModel.new,
);

final firstCounterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
);
final secondCounterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
);

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get first => viewModelBinding.watch(firstCounterSpec);
  CounterViewModel get second => viewModelBinding.watch(secondCounterSpec);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('${first.state.count} ${second.state.count}'),
        for (final id in ['a', 'b', 'c'])
          Text(viewModelBinding.watch(itemSpec(id)).id),
      ],
    );
  }
}
```

Every row shows `a`, and `second` is the same object as `first`.

**Good**

Give each instance a key. For a parameterized spec, derive the key from the
argument.

```dart
class ItemViewModel with ViewModel {
  ItemViewModel(this.id);
  final String id;
}

final itemSpec = ViewModelSpec.arg<ItemViewModel, String>(
  builder: ItemViewModel.new,
  key: (id) => ('item', id),
);

final firstCounterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
  key: 'first-counter',
);
final secondCounterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
  key: 'second-counter',
);

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get first => viewModelBinding.watch(firstCounterSpec);
  CounterViewModel get second => viewModelBinding.watch(secondCounterSpec);

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('${first.state.count} ${second.state.count}'),
        for (final id in ['a', 'b', 'c'])
          Text(viewModelBinding.watch(itemSpec(id)).id),
      ],
    );
  }
}
```

Resolving the same unkeyed spec with the same argument in several places is
fine, because one instance per binding is the intent. So is another argument for
another binding, such as one that `setUp` creates for every test.

## `view_model_spec_type_mismatch`

The type argument of a call is part of the instance identity. When it is
omitted, Dart infers it from the receiver before it looks at the spec, so an
interface-typed getter or a widget parameter resolves another type than the
spec declares. The call then gets a different instance from the one other
owners share. If the inferred type is `ViewModel` itself, as for an `Object`
receiver, the runtime throws.

A receiver typed as a plain interface that the ViewModel implements does not
compile, because Dart infers `Never`. The rule reports that as well, and its
quick fix solves it.

Handing a spec on as a spec of a supertype has the same effect. A widget with a
`ViewModelFactory<AuthService>` parameter resolves `AuthService`, and no call
inside it looks wrong, so the rule reports the place where the type is lost: an
argument, a typed variable or field, an assignment, a cast, or a return value.

Quick fix: writes the spec's type as the type argument of the call, which moves
only that call to the other instance. If other owners use the interface, for
example with `maybeWatchCached<AuthService>(key: 'auth')`, declare the spec as
the interface instead. There is no fix where a spec is only handed on, because
the owners have to agree on a type first.

**Bad**

```dart
abstract class AuthService with ViewModel {
  bool get isSignedIn;
}

class AuthServiceImpl extends AuthService {
  @override
  bool isSignedIn = false;
}

final authSpec = ViewModelSpec<AuthServiceImpl>(
  builder: AuthServiceImpl.new,
  key: 'auth',
);

class AuthBadge extends StatelessWidget with ViewModelStatelessMixin {
  AuthBadge({super.key, required this.spec});
  final ViewModelFactory<AuthService> spec;

  @override
  Widget build(BuildContext context) =>
      Text('${viewModelBinding.watch(spec).isSignedIn}');
}

// The badge resolves AuthService.
Widget authBadge() => AuthBadge(spec: authSpec);

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  // Resolves AuthService.
  AuthService get auth => viewModelBinding.read(authSpec);

  @override
  Widget build(BuildContext context) {
    return StateViewModelValueWatcher<CounterState>(
      // Resolves StateViewModel<CounterState>.
      viewModel: viewModelBinding.read(counterSpec),
      selectors: [(state) => state.count],
      builder: (state) => Text('${state.count} ${auth.isSignedIn}'),
    );
  }
}
```

**Good**

Write the spec's type at the call. For a service used through its interface,
declare the spec as the interface instead, so that every owner resolves the
same type without writing it.

```dart
abstract class AuthService with ViewModel {
  bool get isSignedIn;
}

class AuthServiceImpl extends AuthService {
  @override
  bool isSignedIn = false;
}

final authSpec = ViewModelSpec<AuthService>(
  builder: AuthServiceImpl.new,
  key: 'auth',
);

class AuthBadge extends StatelessWidget with ViewModelStatelessMixin {
  AuthBadge({super.key, required this.spec});
  final ViewModelFactory<AuthService> spec;

  @override
  Widget build(BuildContext context) =>
      Text('${viewModelBinding.watch(spec).isSignedIn}');
}

Widget authBadge() => AuthBadge(spec: authSpec);

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  AuthService get auth => viewModelBinding.read(authSpec);

  @override
  Widget build(BuildContext context) {
    return StateViewModelValueWatcher<CounterState>(
      viewModel: viewModelBinding.read<CounterViewModel>(counterSpec),
      selectors: [(state) => state.count],
      builder: (state) => Text('${state.count} ${auth.isSignedIn}'),
    );
  }
}
```

A call whose type argument already matches is not reported, whether it is
written or inferred, as in `final counter = viewModelBinding.read(counterSpec)`.

A reusable widget can also keep the type of any spec through a type parameter. A
`StatefulWidget` has to pass it on to its state: in a plain `State<AuthBadge>`,
`widget.spec` is a `ViewModelFactory<AuthService>` again, and the rule does not
see that.

```dart
class AuthBadge<T extends AuthService> extends StatefulWidget {
  const AuthBadge({super.key, required this.spec});
  final ViewModelFactory<T> spec;

  @override
  State<AuthBadge<T>> createState() => _AuthBadgeState<T>();
}

class _AuthBadgeState<T extends AuthService> extends State<AuthBadge<T>>
    with ViewModelStateMixin<AuthBadge<T>> {
  // Resolves the type that the spec declares.
  AuthService get auth => viewModelBinding.watch<T>(widget.spec);

  @override
  Widget build(BuildContext context) => Text('${auth.isSignedIn}');
}
```

## `view_model_selector_with_watch`

`StateViewModelValueWatcher` and `StateViewModelSelector` rebuild only when a
selected value changes. If their ViewModel comes from `watch`, every notification
also rebuilds the whole owner, which defeats the selectors.

Quick fix: a direct `watch` call becomes `read`.

**Bad**

```dart
class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get counter => viewModelBinding.watch(counterSpec);

  @override
  Widget build(BuildContext context) {
    return StateViewModelValueWatcher<CounterState>(
      viewModel: counter,
      selectors: [(state) => state.count],
      builder: (state) => Text('${state.count}'),
    );
  }
}
```

**Good**

```dart
class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get counter => viewModelBinding.read(counterSpec);

  @override
  Widget build(BuildContext context) {
    return StateViewModelValueWatcher<CounterState>(
      viewModel: counter,
      selectors: [(state) => state.count],
      builder: (state) => Text('${state.count}'),
    );
  }
}
```

## `view_model_undisposed_binding`

A `ViewModelBinding` you create keeps every ViewModel it resolved bound until
`dispose()` runs. Without that call, those instances are never disposed. In
tests, they also leak into later tests, because the registry is
process-global.

**Bad**

```dart
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('increments', () {
    final binding = ViewModelBinding();
    binding.read(counterSpec).increment();
    expect(binding.read(counterSpec).state.count, 1);
  });

  test('temporary binding', () {
    ViewModelBinding().read(counterSpec).increment();
  });
}
```

**Good**

```dart
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ViewModelBinding binding;
  setUp(() => binding = ViewModelBinding());
  tearDown(() => binding.dispose());

  test('increments', () {
    binding.read(counterSpec).increment();
    expect(binding.read(counterSpec).state.count, 1);
  });

  test('local binding', () {
    final local = ViewModelBinding();
    addTearDown(local.dispose);
    local.read(counterSpec).increment();
  });
}

class AppBootstrap {
  final _binding = ViewModelBinding();

  CounterViewModel get counter => _binding.read(counterSpec);

  void dispose() => _binding.dispose();
}

// App-wide owners live for the whole process.
final appBinding = ViewModelBinding();

class MainTask {
  static final _binding = ViewModelBinding();
}
```

A binding held by a top-level variable or a static field lives as long as the
process, like an app-wide owner, and is not reported. A binding that a new owner
can get is not reported either: one that is passed on, returned, put in a
collection, or assigned to another variable, a setter, or a field of another
library. If a wrapper method such as `close()` calls `dispose()` for you, suppress
the warning with a reason.

## `view_model_temporary_spec`

A spec must be created exactly once: in the initializer of a top-level
variable or a static field. A spec in a local variable, an instance field, a
function result, or inline at a call is rebuilt on every evaluation. A test can
no longer replace it with `setProxy`.

A custom `ViewModelFactory` is not reported. It resolves by its own `key()` and
often takes per-call constructor arguments, so constructing it at the call is
the intended usage.

Quick fixes: make the spec of a private instance field `static`, or move the spec
to a private top-level `final` of the same type. A field that has to stay an
instance member keeps a reference to the moved spec. That is every public field,
which another library could read as `page.spec`, and a private one that is assigned,
overridden, or read from an object. Neither fix is offered where the spec depends
on its place: it uses a name from its scope, such as a local variable or an instance
member, or an argument such as `key: Session.userId` can differ from call to call.

**Bad**

```dart
ViewModelSpec<UserViewModel> userSpecFor(String userId) {
  return ViewModelSpec(builder: () => UserViewModel(userId), key: userId);
}

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  final pageSpec = ViewModelSpec<CounterViewModel>(
    builder: CounterViewModel.new,
  );

  CounterViewModel get counter => viewModelBinding.watch(
    ViewModelSpec(builder: CounterViewModel.new),
  );

  @override
  Widget build(BuildContext context) {
    final local = ViewModelSpec(builder: CounterViewModel.new);
    return Text(
      '${counter.state.count} '
      '${viewModelBinding.read(local).state.count} ${pageSpec.hashCode}',
    );
  }
}
```

**Good**

```dart
class TodoViewModel with ViewModel {
  TodoViewModel(this.listId);
  final String listId;
}

class TodoViewModelFactory with ViewModelFactory<TodoViewModel> {
  TodoViewModelFactory(this.listId);
  final String listId;

  @override
  TodoViewModel build() => TodoViewModel(listId);

  @override
  Object? key() => listId;
}

class Box<T> with ViewModel {}

// Dart has no generic variables, so a generic ViewModel uses a generic
// function that only returns the spec. @GenSpec generates this form.
ViewModelSpec<Box<T>> boxSpec<T>() => ViewModelSpec<Box<T>>(builder: Box<T>.new);

class Specs {
  static final counter = ViewModelSpec<CounterViewModel>(
    builder: CounterViewModel.new,
  );
}

class FakeCounterViewModel extends CounterViewModel {}

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get counter => viewModelBinding.watch(Specs.counter);
  UserViewModel get user => viewModelBinding.read(userSpec('42'));
  // A custom factory may be constructed at the call.
  TodoViewModel get todo => watchViewModel(factory: TodoViewModelFactory('a'));
  Box<int> get box => viewModelBinding.read(boxSpec<int>());

  @override
  Widget build(BuildContext context) {
    return Text('${counter.state.count} ${user.userId} ${todo.hashCode}');
  }
}

void overrideForTest() {
  // A replacement passed straight to setProxy, overrideWith, or runWithOverride
  // is reached only through the stable spec it overrides.
  counterSpec.setProxy(ViewModelSpec(builder: FakeCounterViewModel.new));
  counterSpec.clearProxy();
}
```

Calling a parameterized spec, as in `userSpec('42')`, is the intended use and
is not reported.

## `view_model_cached_lookup`

Opt-in info. A cached query such as `readCached`, `watchCached`,
`maybeReadCached`, or `readCachesByTag` only finds an instance that another
owner already created. The result depends on creation order, and a miss throws
or returns `null`. Enable the rule in `analysis_options.yaml`:

```yaml
plugins:
  view_model_lint:
    version: ^1.5.1
    diagnostics:
      view_model_cached_lookup: true
```

**Bad**

```dart
class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get counter =>
      viewModelBinding.watchCached<CounterViewModel>(key: 'shared-counter');

  @override
  Widget build(BuildContext context) => Text('${counter.state.count}');
}
```

**Good**

Share through a keyed spec. Every owner that resolves it gets the same
instance, and whichever comes first creates it.

```dart
final sharedCounterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
  key: 'shared-counter',
);

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get counter => viewModelBinding.watch(sharedCounterSpec);

  @override
  Widget build(BuildContext context) => Text('${counter.state.count}');
}
```

## Suppressing a diagnostic

Fix the ownership or spec problem first. For an intentional exception, add a
local ignore with the reason:

```text
// ignore: view_model_lint/view_model_cached_instance -- kept for the app lifetime
```

To turn a rule off for a whole package, set it to `false` under the plugin's
`diagnostics` map.
