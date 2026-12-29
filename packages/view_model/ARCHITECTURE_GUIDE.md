# ViewModel Architecture Guide

> **Core philosophy:** a feature, service, repository, coordinator, or domain
> capability can be a managed ViewModel. Compose modules through
> `viewModelBinding` instead of global singletons or a service locator.

## 1. Define managed feature modules

Declare every managed instance through a `ViewModelSpec`, then expose
dependencies with resolver getters:

```dart
final authSpec = ViewModelSpec<AuthViewModel>(
  builder: AuthViewModel.new,
);

final userRepositorySpec = ViewModelSpec<UserRepository>(
  builder: UserRepository.new,
);

class UserRepository with ViewModel {
  AuthViewModel get auth => viewModelBinding.read(authSpec);

  Future<User> fetchUser() => api.get(auth.token);
}
```

Prefer a getter over `late final`, a constructor-cached field, or `??=`. Each
access can then resolve a new generation after explicit child `recycle` or an
asynchronous lifecycle race.

## 2. Parent-owned child lifecycle

Every successfully created parent object generation lazily owns one stable
internal dependency binding. Resolving a child through that binding creates a
`parent → child` lifetime edge, so the child cannot be disposed before that
parent generation.

The parent dependency binding also mirrors the parent's current root bindings
to already-resolved children in real time. Owner paths are source-aware: a
direct root path and paths through one or more parents can coexist without one
path accidentally releasing another.

DevTools registers initialized or resolving bindings as explicit nodes,
including root bindings that do not yet have a ViewModel edge. Internal
dependency bindings are marked virtual and rendered as
`parent VM → virtual binding → child VM`. The DevTools protocol exposes typed
`bindingOwnsViewModel` and `viewModelOwnsDependencyBinding` relationships and
does not retain the legacy untyped edge schema.

The sequence below assumes an ordinary parent with `aliveForever: false`:

```mermaid
sequenceDiagram
    participant A as Root Binding A
    participant B as Root Binding B
    participant P as Parent VM generation
    participant D as Parent dependency binding
    participant C as Child VM

    A->>P: watch/read(parentSpec)
    P->>D: Lazily create generation scope
    P->>D: read/watch(childSpec)
    D->>C: Add parent lifetime edge + mirror A

    B->>P: Bind the same keyed parent
    D->>C: Mirror B in real time

    A-->>P: dispose / unbind
    D-->>C: Remove only the A source
    Note over P,C: B keeps the same parent and child generations alive

    B-->>P: Last root leaves
    P-->>D: Dispose generation scope
    D-->>C: Release parent edge + B source
    Note over C: Dispose only when no direct or other-parent owner remains
```

This gives the child a **lifetime lower bound**, not an exact lifetime. A child
can outlive one parent when another direct or parent owner still exists. For an
`aliveForever` parent, the final root removal does not dispose the generation
scope or its children; they remain until `recycle` or `ViewModel.reset()`.

### Identity rules

- Instance identity is resolved generic ViewModel type `T` plus effective
  `key`; `tag` is only a grouping label. The spec object, builder, and
  constructor arguments do not participate: two different unkeyed specs of the
  same `T` resolve one instance within a binding.
- `T` is the type argument of the resolving call. When it is omitted, Dart
  infers it from the receiver before the spec, so an interface-typed getter
  resolves the interface instead of the implementation the spec declares. Write
  the spec's type at the call, or declare the spec as the interface.
- An unkeyed root uses that root binding's private default key.
- An unkeyed child uses its parent generation's private default key. The key is
  stable while that parent object is alive, even when roots A/B join or leave.
- After a parent is recycled, a later spec-based resolution creates a new
  generation with a new private child scope. The old unkeyed dependency tree
  is not migrated.
- Use an explicit key to share a child across independent parent generations or
  to resolve several children of the same type in one binding.
- Every `aliveForever` ViewModel must have an explicit key. The same validation
  applies to root and nested resolution before the builder runs, with a second
  invariant check at the Store boundary for lower-level factories.

## 3. Prefer spec-based read and watch

Normal module dependencies should use a stable spec. Both APIs create the
instance when absent and establish lifecycle ownership. `read` means “do not
listen to the ViewModel's own `notifyListeners()`”; it does **not** mean
“unbound”. Handle disposal, including force-recycle, is still observed.

| API | Creates | Binds | VM notifications | Handle disposal |
| --- | --- | --- | --- | --- |
| `watch(spec)` | Yes | Yes | Yes | Yes |
| `read(spec)` | Yes | Yes | No | Yes |

Use `watch` inside a parent when child updates should notify the parent.
Dependency bindings forward every notification; synchronous transactions only
coalesce root binding refreshes. Each root refreshes once, after every
notification of the transaction has been delivered, and again only if another
root's `onUpdate` changes state it watches. Use `read` for imperative calls that
should not bubble child state notifications.

Use `listen*` for business reactions instead of the removed
`onDependencyNotify` hook. Register subscriptions once, not in a repeatedly
evaluated getter. Business callbacks are not coalesced with root refreshes and
can observe intermediate values as dependencies update. Reentrant state
transitions are delivered in order after the current event reaches all
remaining listeners; the state value itself changes immediately. After
`recycle`, subscriptions attach to the replacement once the same binding
resolves that identity again.

### Cached lookup is an advanced escape hatch

> [!CAUTION]
> Do not bypass a spec merely to fetch whatever happens to be cached. Cached
> lookup depends on another owner having created the instance, couples the
> caller to cache identity/order, and cannot create a missing dependency. Use
> it only for an intentional cross-owner cache query whose lifecycle you fully
> understand.

| API | Creates | Binds when found | VM notifications | Handle disposal |
| --- | --- | --- | --- | --- |
| `watchCached(key/tag)` | No | Yes | Yes | Yes |
| `readCached(key/tag)` | No | Yes | No | Yes |
| `maybeWatchCached(key/tag)` | No; returns `null` | Yes | Yes | Yes |
| `maybeReadCached(key/tag)` | No; returns `null` | Yes | No | Yes |
| `watchCachesByTag(tag)` | No; returns all matches | Yes | Yes | Yes |
| `readCachesByTag(tag)` | No; returns all matches | Yes | No | Yes |

With neither `key` nor `tag`, a single-result lookup returns the most recently
created instance of the requested type still in the shared cache. Reading an
older instance does not change creation order; creating or recycling instances
can change the next lookup result. Single-result tag lookup returns the newest
matching instance and prints a debug ambiguity warning when several match.
Use a tag-batch method when all matching instances are needed.

## 4. Construction and cycles

The managed dependency graph must remain acyclic:

- During synchronous construction, repeated unkeyed ViewModel types in the
  active lineage fail fast; repeated explicit `T + key` identities also fail.
- When a dependency edge is added later, a self or indirect owner cycle is
  rejected before the edge is committed.
- A diamond is valid and is not treated as a cycle.

Builder or constructor failure is atomic: tentative dependency scopes,
children, listeners, and owner paths are rolled back, and the `addDispose`
callbacks registered so far run. The ViewModel then counts as disposed, also for
async work that its constructor started, unless a later builder uses the same
object again. Other ViewModels that the builder used are not affected, nor is a
global one of another type that it created. An `onCreate` exception keeps the
existing lifecycle policy: it is reported through `ViewModelConfig.onError`, or
`FlutterError.reportError` when no handler is set, and the constructed instance
stays in use.

Ownership writes use the handle's `bindOwner` / `unbindOwner` entry points.
Resolution validates the dependency edge, registers adjacency and disposal
tracking, and commits handle sources and ViewModel refs before invoking
`onBind`. Owner propagation follows the committed state; reentrant releases
cannot leave a late ref or remove a replacement edge. Failed attachment rolls
back only its own sources, and an unowned new generation is disposed even if
its spec requested retention. Existing shared generations keep their owners
and subscriptions. Lifecycle hook errors retain the existing report-and-continue
policy.

## 5. Lifetime controls

- Normal instances auto-dispose when their last binding source is removed.
- An `aliveForever` parent keeps its resolved dependency graph alive after its
  external roots reach zero, until explicit `recycle` or `ViewModel.reset()`.
- `recycle(vm)` is a global force-dispose escape hatch. It removes every owner,
  including owners in other roots or parents, and also disposes
  `aliveForever` instances.
- There is no in-place replacement API. Use a new explicit key for an
  independent instance. If a global replacement is intentional, call
  `recycle(vm)` and let getter-based `watch(spec)`/`read(spec)` create a new
  handle and dependency tree on the next access.
- Dependencies are still available in `onDispose(arg)` before
  `super.onDispose(arg)`. Do not resolve them from `dispose()` or an
  `addDispose` callback, which run after that point.
- `ViewModel.reset()` rejects every resolution, including one in `onDispose`.
  If an override throws, the ViewModel still cleans up, but the rest of that
  override is skipped, so dispose the owning binding before a reset. An
  `aliveForever` instance outlives its binding; `recycle` it between the two. If
  it is recycled earlier, an owner that is still alive can create it again.
- An `addDispose` callback registered after disposal runs immediately.

## 6. Standalone binding hosts

Use `with ViewModelBinding` for bootstrap logic, services, and tests that need
to own ViewModels without becoming a ViewModel themselves:

```dart
class AppInitializer with ViewModelBinding {
  Future<void> init() async {
    await viewModelBinding.read(configSpec).fetch();
    await viewModelBinding.read(authSpec).check();
  }
}
```

Keep the host alive for as long as it should own those instances, and always
call `dispose()` when that ownership ends.
