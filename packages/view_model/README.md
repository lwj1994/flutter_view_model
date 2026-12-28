# view_model

[简体中文](https://github.com/lwj1994/flutter_view_model/blob/main/packages/view_model/README_ZH.md) · [pub.dev](https://pub.dev/packages/view_model)

**Install Skill**

```sh
npx skills add https://github.com/lwj1994/flutter_view_model --skill view_model
```

[![Latest release](https://img.shields.io/github/v/release/lwj1994/flutter_view_model?label=release)](https://github.com/lwj1994/flutter_view_model/releases/latest)
[![pub.dev](https://img.shields.io/pub/v/view_model?label=pub.dev)](https://pub.dev/packages/view_model)
[![Flutter checks](https://github.com/lwj1994/flutter_view_model/actions/workflows/codecov.yaml/badge.svg?branch=main)](https://github.com/lwj1994/flutter_view_model/actions/workflows/codecov.yaml)
[![codecov](https://codecov.io/gh/lwj1994/flutter_view_model/branch/main/graph/badge.svg)](https://app.codecov.io/gh/lwj1994/flutter_view_model)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](https://github.com/lwj1994/flutter_view_model/blob/main/LICENSE)

A Flutter architecture library built from first principles: instance identity,
ownership, and notification relationships.

**Everything is ViewModel. Binding manages lifecycle. Flutter adapts rendering.**

A ViewModel is a managed functional module: a service, repository, coordinator,
or page model. Modules compose through the same binding mechanism. Plain data,
value objects, and pure functions can stay as they are.

## Recommended usage lint

Enable the optional `view_model_lint` native analyzer plugin in each application
or business package (Dart 3.13 / Flutter 3.47+). It checks potential dependency
cycles, stored resolved VMs, missing keys for `aliveForever`, unmanaged
construction, listeners registered in `build` or getters, VMs passed through
constructors, unkeyed identity collisions, selectors fed by `watch`, undisposed
bindings, specs that are not top-level or static variables, and calls that
resolve another type than the spec declares. Parameterized specs may omit `key`
without a warning unless one binding resolves them with different arguments;
`aliveForever` still requires an explicit key.

Add the published plugin to the consuming package's root `analysis_options.yaml`:

```yaml
plugins:
  view_model_lint:
    version: ^1.4.0
```

Restart the IDE analysis server and run `dart analyze --fatal-infos
--fatal-warnings` from the package root, without limiting the command to a
subdirectory. Each default diagnostic is a warning and can be individually
disabled under the plugin's `diagnostics` map; `view_model_cached_lookup` is an
opt-in info enabled there with `true`. Prefer a local ignore for an intentional
exception, with a comment explaining the reason.
Type-cycle warnings do not prove an instance cycle and do not replace runtime
validation. See the [plugin guide](https://github.com/lwj1994/flutter_view_model/tree/main/packages/view_model_lint)
for rule IDs, suppression syntax, and analysis boundaries.

## Start with three questions

| Question | Responsibility | Rule |
| --- | --- | --- |
| Which instance do I need? | `ViewModelSpec` and its resolved identity | The resolved type `T` plus the effective `key` identifies an instance. |
| Why should it stay alive? | `ViewModelBinding` | A binding owns the instances it resolves; a parent owns its resolved dependencies. |
| Who needs to hear about a change? | Subscriptions | `read` holds an instance; `watch` also subscribes to its notifications. |

These responsibilities give the architecture four invariants:

1. **Independent of `build`.** A binding can call `read` and `watch` from any
   Dart class. The ownership and subscription rules are the same inside and
   outside widgets.
2. **Explicit ownership.** Ordinary instances are disposed when their final
   owner releases them. Sharing an instance does not make it permanent.
3. **Stable subscriptions.** Repeated reads and widget rebuilds do not replace
   existing subscriptions. A later `read` does not undo an earlier `watch`.
4. **Faithful notifications.** Every dependency path can carry business
   notifications, including diamonds. Only root refresh requests are coalesced
   within one synchronous propagation transaction.

The runtime currently depends on the Flutter SDK. Using a binding in an
ordinary Dart class requires neither a widget tree nor a `BuildContext`.

## Use it without a widget

```sh
flutter pub add view_model
```

Define the module, declare how to construct it, and give it an owner:

```dart
import 'package:view_model/view_model.dart';

class CounterViewModel with ViewModel {
  int count = 0;

  void increment() => update(() {
        count += 1;
      });
}

final counterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
);

class CounterScope with ViewModelBinding {
  CounterViewModel get counter => viewModelBinding.read(counterSpec);
}

void main() {
  final scope = CounterScope();
  try {
    scope.counter.increment();
    assert(scope.counter.count == 1);
  } finally {
    scope.dispose();
  }
}
```

The spec declares construction; it does not create an instance. The first
`read` creates the counter. Later reads through the same binding reuse it.
Disposing the scope releases its ownership and disposes this counter.

Use `update` for a mutation followed by notification, or call
`notifyListeners()` explicitly. A synchronous `update` notifies synchronously;
an asynchronous one notifies after successful completion.

<a id="viewmodelbinding---viewmodel-execution-framework"></a>

A plain host can also `watch` and override `onUpdate()`. It runs once after a
synchronous change has reached every listener, so it does not read half-updated
values. It runs again if the `onUpdate` of another host then changes something
it watches. Use explicit listeners to react to each individual change, as
described below. Always call `dispose()` when a plain host's ownership ends.

## Flutter adapts the same binding

Keep `CounterViewModel` and `counterSpec` from above. Add the Flutter import and
replace `main()` with this entry point:

```dart
import 'package:flutter/material.dart';

void main() => runApp(const MaterialApp(home: CounterPage()));

class CounterPage extends StatefulWidget {
  const CounterPage({super.key});

  @override
  State<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends State<CounterPage>
    with ViewModelStateMixin<CounterPage> {
  CounterViewModel get counter => viewModelBinding.watch(counterSpec);

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(child: Text('${counter.count}')),
        floatingActionButton: FloatingActionButton(
          onPressed: () => counter.increment(),
          child: const Icon(Icons.add),
        ),
      );
}
```

`ViewModelStateMixin` connects binding refresh requests to Flutter and releases
the binding when the `State` is disposed. Business logic stays in the module.
Neither instance ownership nor subscriptions are inferred anew from each
`build`: repeated `watch` calls do not add duplicate subscriptions, and
omitting a `watch` from a later build does not unsubscribe it.

A notification does not rebuild a hidden host. Both widget mixins pause
refreshes while the app is hidden or Flutter has turned `TickerMode` off for
that subtree, and catch up with one refresh on return if something changed.
Flutter turns it off for a page covered by an opaque route, an inactive
`CupertinoTabScaffold` tab, and `Visibility(maintainState: true)`, so no route
observer is needed. A page that stays visible under a dialog, sheet, or
transparent route keeps updating, and so does a visible app without focus, such
as a desktop window in the background. `recycle` refreshes hidden hosts at once,
so that they resolve the replacement. `StateViewModelValueWatcher` and
`StateViewModelSelector` listen to the state themselves and do not pause.

`IndexedStack` and kept-alive `TabBarView` children are not paused on their own.
In an `IndexedStack`, wrap each child in `TickerMode(enabled: index == i, ...)`.
A `TabBarView` shows two children while it moves, so a child has to be enabled
as soon as it comes into view:

```dart
AnimatedBuilder(
  animation: controller.animation!,
  builder: (context, child) => TickerMode(
    enabled: controller.index == i ||
        (controller.animation!.value - i).abs() < 1,
    child: child!,
  ),
  child: tabs[i],
)
```

To pause under a transparent page route as well, use a `PageRoutePauseProvider`.
Add it with `viewModelBinding.addPauseProvider`, call its `subscribe(route)` in
`didChangeDependencies`, and register `ViewModel.routeObserver` in
`navigatorObservers`; without all three it never pauses. The
[class documentation](https://pub.dev/documentation/view_model/latest/view_model/PageRoutePauseProvider-class.html)
has a complete example.

## Compose modules through ownership

A ViewModel has its own `viewModelBinding`. Use it to resolve dependencies:

```dart
class DashboardViewModel with ViewModel {
  CounterViewModel get counter => viewModelBinding.watch(counterSpec);

  String get summary => 'Count: ${counter.count}';
}

final dashboardSpec = ViewModelSpec<DashboardViewModel>(
  builder: DashboardViewModel.new,
);
```

The counter is resolved only when its getter is accessed. `watch` forwards
counter notifications through the dashboard; `read` would retain the counter
without forwarding its state notifications.

Each parent object, from creation to disposal, is one generation. It owns one
stable, lazily created dependency binding. When two roots share an explicitly
keyed parent with automatic disposal:

```mermaid
sequenceDiagram
    participant A as Root Binding A
    participant B as Root Binding B
    participant P as Parent VM generation
    participant D as Parent dependency binding
    participant C as Child VM

    A->>P: read/watch(parentSpec)
    P->>D: Resolve childSpec
    D->>C: Hold child and mirror root A
    B->>P: Resolve the same explicitly keyed parent
    D->>C: Mirror root B
    A-->>P: Release A
    D-->>C: Remove only A's source
    Note over P,C: B keeps the same parent and child alive
    B-->>P: Release final root
    P-->>D: Dispose generation scope
    D-->>C: Release parent edge and B's source
    Note over C: Dispose only if no other owner remains
```

A root can reach the same child directly and through several parents. Each
path has its own ownership source; releasing one path cannot erase another.
The parent's current roots are mirrored to its resolved children as roots
join or leave. An unkeyed child keeps its identity throughout that parent
generation, including when the root owners change.

Keep dependency access in resolving getters. Pass specs or ordinary data
between owners, so each owner establishes its own binding. Storing a resolved
ViewModel in a `late final` field or passing it to another owner does not
establish that ownership and can leave a stale reference after recycling.

The dependency graph must be acyclic. Diamonds are valid; direct and indirect
cycles are rejected. Builder or constructor failure rolls back tentative
scopes and ownership, preserving existing shared instances.

## Identity is separate from lifetime

Identity is the resolved generic type `T` plus the effective `key`:

| Resolution | Result |
| --- | --- |
| Same `T`, same binding, no explicit key | One instance. |
| Same `T`, different bindings, no explicit key | Separate instances. |
| Same `T`, equal explicit keys | One shared instance while it remains alive. |
| Different `T`, equal explicit keys | Separate instances. |

A spec object, constructor arguments, the builder's runtime result type, and
`tag` do not independently define identity. Cache hits do not run the builder
again. Each parent generation is a separate binding scope, so using the same
unkeyed spec in two parents does not share a child.

`T` is the type argument of the call. When it is omitted, Dart infers it from
the receiver before it looks at the spec, so a getter typed as an interface
resolves the interface, not the implementation the spec declares:

```dart
final authSpec = ViewModelSpec<AuthServiceImpl>(
  builder: AuthServiceImpl.new,
  key: 'auth',
);

// Resolves AuthService: a second instance next to the shared AuthServiceImpl.
AuthService get auth => viewModelBinding.read(authSpec);
```

Write `read<AuthServiceImpl>(authSpec)`, or declare the spec as
`ViewModelSpec<AuthService>` so that every owner resolves the interface.
Passing `authSpec` to a parameter typed `ViewModelFactory<AuthService>` has the
same effect: the receiver resolves `AuthService`. `view_model_lint` reports both
as `view_model_spec_type_mismatch`.

To share the counter between independent owners, give its spec an explicit
key:

```dart
final sharedCounterSpec = ViewModelSpec<CounterViewModel>(
  builder: CounterViewModel.new,
  key: 'shared-counter',
);
```

Every owner resolves `sharedCounterSpec` through its own `read` or `watch`.
The counter remains alive until the last owner leaves. For parameterized
specs, include the entity's identity in the key; different arguments with an
unchanged key reuse the first-created instance. Debug builds warn when an
unkeyed spec is called again with a different plain value, such as another ID.

## Ownership and subscriptions are independent

| API | Creates when absent | Holds ownership | Observes VM notifications | Observes disposal / recycle |
| --- | --- | --- | --- | --- |
| `read(spec)` | Yes | Yes | No | Yes |
| `watch(spec)` | Yes | Yes | Yes | Yes |

Both calls retain the instance. Within one binding, repeated resolution of the
same instance does not add owners. A `watch` subscription stays active until
its binding or instance is disposed, even if later access uses `read`.
Resolving a different key adds another owned instance; it does not release
previously resolved keys.

Business reactions use `listen`, `listenState`, or `listenStateSelect`.
Register them once during initialization, not in a getter or `build`.
Binding-owned listeners are cleaned up with the binding. After `recycle`, they
continue on the replacement once the same binding resolves that identity again;
a host that only listens has to call `read(spec)` to follow it. Do not register
them again after a `recycle`, or each callback runs twice.

In a diamond, a change can reach the same parent along two dependency paths.
Both paths must be delivered: business listeners can see intermediate values
and the later value. A synchronous propagation transaction coalesces root
`onUpdate` refreshes, not business notifications: each root refreshes once,
after every notification has been delivered, and again only if another root's
`onUpdate` changes state it watches. Microtask and `Future` notifications start
new transactions. Reentrant state transitions are delivered in transition order.

## Lifecycle boundaries

- Ordinary instances use automatic disposal. Register owned resources with
  `addDispose`, for example `addDispose(subscription.cancel)`. A callback
  registered after disposal runs immediately, so late async setup does not leak.
  Cleanup that needs a dependency belongs in `onDispose(arg)` before
  `super.onDispose(arg)`; afterwards dependencies can no longer be resolved.
  During `ViewModel.reset()` nothing can be resolved, so dispose the binding
  before resetting in a test. An `aliveForever` instance outlives its binding.
  `recycle` it between the two, for example with
  `binding.recycle(ViewModel.readCached<Session>(key: 'session'))`. If it is
  recycled earlier, an owner that is still alive can create it again.
- Hooks are `onCreate`, `onBind`, `onUnbind`, and `onDispose`. For each binding
  ID, its first ownership source triggers `onBind`; its last triggers
  `onUnbind`.
- `aliveForever: true` explicitly retains an instance with zero external
  owners and requires an explicit key. A retained parent also retains its
  resolved children. A key alone does not do this.
- `recycle(vm)` forcibly disposes that generation for **all owners**. The next
  getter-based resolution can create a new generation and dependency scope.
  `ViewModel.reset()` clears the whole runtime, including retained instances.
- An error thrown by a listener, hook, or cleanup callback does not stop the
  others. The exception is an `onDispose` that throws before
  `super.onDispose(arg)`: the remaining cleanup of that ViewModel is skipped.
  Errors go to `ViewModelConfig.onError`, or to `FlutterError.reportError` when
  no handler is set, so crash reporters receive them.

These are lifetime controls. Normal module composition needs only a spec and
an owning binding.

## Test through the same boundary

Reuse `CounterScope` from the example in a Flutter test file:

```dart
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the scope reuses its counter', () {
    final scope = CounterScope();
    addTearDown(scope.dispose);

    scope.counter.increment();

    expect(scope.counter.count, 1);
  });
}
```

Construct ViewModels inside spec builders and resolve them through the test
binding. No widget is needed. Run tests serially because runtime registry and
configuration are process-global:

```sh
flutter test --concurrency=1
```

Listener and lifecycle errors fail a `testWidgets` test only while its body
runs. A plain `test` and code in `tearDown` pass in spite of them, and print
nothing if the file declares any `testWidgets`. Forward the errors in every test
file, so that they always fail the test:

```dart
import 'dart:async';

setUp(() {
  ViewModel.reset();
  ViewModel.initialize(
    config: ViewModelConfig(
      onError: (error, stack, type) => Zone.current
          .handleUncaughtError(error, stack ?? StackTrace.current),
    ),
  );
});
```

## Reference

- [Architecture guide](https://github.com/lwj1994/flutter_view_model/blob/main/packages/view_model/ARCHITECTURE_GUIDE.md): ownership paths, construction, rollback, and lifecycle contracts.
- [API reference](https://pub.dev/documentation/view_model/latest/): state models, explicit listeners, selectors, and adapter APIs.
- [Examples](https://github.com/lwj1994/flutter_view_model/tree/main/example): runnable Flutter applications.
- [Module composition example](https://github.com/lwj1994/flutter_view_model/tree/main/.agents/skills/view_model/examples/instagram_architecture): services, repositories, and page modules in one dependency graph.
- [Optional spec generation](https://github.com/lwj1994/flutter_view_model/blob/main/packages/view_model_generator/README.md): generate construction declarations without changing ownership rules.

<details>
<summary>Advanced cached lookup semantics</summary>

Normal dependencies use `read(spec)` or `watch(spec)`. Cached APIs only query
instances already created by another path. Every hit establishes ownership;
no cached API can construct a missing dependency. The `maybe` variants return
`null` on a miss; tag batches return all matches.

| API | Creates | Holds ownership on a hit | Observes VM notifications | Observes disposal / recycle |
| --- | --- | --- | --- | --- |
| `readCached(key/tag)` | No | Yes | No | Yes |
| `watchCached(key/tag)` | No | Yes | Yes | Yes |
| `maybeReadCached(key/tag)` | No | Yes | No | Yes |
| `maybeWatchCached(key/tag)` | No | Yes | Yes | Yes |
| `readCachesByTag(tag)` | No | Yes | No | Yes |
| `watchCachesByTag(tag)` | No | Yes | Yes | Yes |

</details>
