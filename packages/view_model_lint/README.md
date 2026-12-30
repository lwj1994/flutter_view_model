# view_model_lint

Recommended native analyzer checks for applications and business packages using
`view_model`. Requires Dart 3.13 / Flutter 3.47 or newer. The plugin runs in the
analysis process and adds no runtime dependency or runtime SDK requirement.

## Enable the plugin

Add this to the consuming package's root `analysis_options.yaml`, preserving
its existing includes and rules:

```yaml
plugins:
  view_model_lint:
    version: ^1.5.1
```

For local plugin development, replace `version` with
`path: /absolute/path/to/flutter_view_model/packages/view_model_lint`.
The repository examples use `path: ../../packages/view_model_lint`. No analyzer or
custom_lint dependency is needed in the consuming package's `pubspec.yaml`.
Restart the IDE's Dart Analysis Server, then run from the consuming package root:

```sh
dart analyze --fatal-infos --fatal-warnings
```

Use this command in CI as well. With this workstation's aliases, run
`zsh -ic 'fd analyze --fatal-infos --fatal-warnings'`. Avoid targeting only
`lib` or `test`: on the verified Dart 3.11 toolchain that invocation can skip
loading the package-root plugin. Eleven diagnostics are enabled as warnings;
`view_model_cached_lookup` is an opt-in info.

## Rules

See [RULES.md](RULES.md) for good and bad examples of every rule.

| Diagnostic | Meaning and recommended fix |
| --- | --- |
| `view_model_dependency_cycle` | A statically visible parent-to-child type cycle. Break the cycle or review whether keys/bindings identify distinct instances. |
| `view_model_cached_instance` | A VM from `read/watch`, their host extensions, or a single cached query is stored in a field, top-level variable, or field assignment, also as part of a cascade, `?:`, or `??`. Use a getter that resolves on every access. |
| `view_model_alive_forever_key` | Literal `aliveForever: true`, including a simple callback, has no non-null key. Supply an explicit key. |
| `view_model_unmanaged_construction` | A VM is constructed outside a spec builder, `ViewModelFactory.build`, or an annotated `@GenSpec` factory named `spec`. Resolve a stable spec through a binding. |
| `view_model_listen_in_build` | `listen`, `listenState`, or `listenStateSelect` runs in `build`, `didUpdateWidget`, `didChangeDependencies`, a binding's `onUpdate`, or a getter. Bindings do not deduplicate listeners, so each run adds one. Register once in `initState` or `onCreate`. |
| `view_model_instance_handoff` | A constructor parameter has a ViewModel type, so a resolved instance is handed to another owner. Pass a spec, key, or plain data and resolve through the receiver's binding. |
| `view_model_identity_collision` | One binding resolves the same VM type through two different unkeyed specs, or through one unkeyed parameterized spec with different arguments. Every such resolution returns the first instance. Add a key that identifies each instance. |
| `view_model_spec_type_mismatch` | A `read`, `watch`, `listen*`, or `ViewModelBuilder` call resolves another type than its spec declares, usually because an omitted type argument was inferred from an interface-typed receiver. The type is part of instance identity, so the call gets a different instance. Write the spec's type at the call, or declare the spec as the interface. The rule also reports where a spec is handed on as a spec of a supertype, for example `Badge(spec: authSpec)` for a `ViewModelFactory<AuthService>` parameter. |
| `view_model_selector_with_watch` | `StateViewModelValueWatcher` or `StateViewModelSelector` receives a VM resolved by a `watch` variant, so every notification also rebuilds the owner. Resolve it with `read`. |
| `view_model_undisposed_binding` | A created `ViewModelBinding` is a temporary or is stored in a local variable or instance field that is never disposed and never handed to another owner. A binding held by a top-level variable or static field is an app-wide owner and is not reported. Call `dispose()`, for example in `tearDown` or `addTearDown`. |
| `view_model_temporary_spec` | A spec (`ViewModelSpec`, `ViewModelSpec.arg`, `ViewModelProvider`) is constructed anywhere other than the initializer of a top-level variable or static field, for example inline at a `read`/`watch` call, in a local variable or instance field, or in a non-generic function. A temporary spec is rebuilt on every evaluation and cannot be replaced by `setProxy`. Declare it once as a top-level or static final. A custom `ViewModelFactory` resolves by its own `key()` and may be constructed at the call. |
| `view_model_cached_lookup` (opt-in info) | A cached query such as `readCached`, `maybeWatchCached`, or `readCachesByTag` only finds instances another owner created. Prefer `watch/read(spec)`; keep cached lookup for intentional cross-owner queries. |

Parameterized specs may omit `key` without a diagnostic. Use an argument-derived
key when separate instances are intended. The `aliveForever` key requirement
still applies to both ordinary and parameterized specs.

Disable individual rules through the plugin's `diagnostics` map, for example
`view_model_cached_instance: false`. Enable the opt-in rule the same way:

```yaml
plugins:
  view_model_lint:
    version: ^1.5.1
    diagnostics:
      view_model_cached_lookup: true
```

For a narrowly scoped exception, use
`// ignore: view_model_lint/view_model_cached_instance` with a reason.
Remove old `view_model_parameterized_spec_key` settings and suppressions when
upgrading; that diagnostic is no longer registered.

## Quick fixes

Five diagnostics offer a quick fix from the IDE lightbulb:

| Diagnostic | Fix |
| --- | --- |
| `view_model_cached_instance` | Turns a `final` or `late final` field, or a top-level variable, initialized by a resolution into a getter, if every access finds the same instance. Not offered for a private field that is read as a promoted type, because Dart does not promote getters, or where the library can use the ViewModel after the binding is disposed, for example in the `dispose()` of a ViewModel or after an `await`, because a getter would throw there. |
| `view_model_alive_forever_key` | Adds a key named after the spec variable, such as `'auth'` for `authSpec` or `(arg) => ('userCache', arg)` for a parameterized spec, or replaces a literal `null` key. The key is unique among the specs of that type in the library. |
| `view_model_spec_type_mismatch` | Writes the type the spec declares as the type argument of the call. Not offered where a spec is only handed on. |
| `view_model_selector_with_watch` | Changes a direct `watch` variant passed to the watcher into its `read` counterpart. |
| `view_model_temporary_spec` | Makes the spec of a private instance field `static` if only its own class uses it, or moves a spec that does not depend on its place into a private top-level `final` of the same type. |

A fix is offered only where the edit is safe; other occurrences still need a
manual change.

The fix for `view_model_spec_type_mismatch` changes which instance the call
gets. Owners that use the interface, through a cached lookup or a spec that is
handed on, do not follow it, and cached lookups are not reported. For a service
used through its interface, declare the spec as the interface before you run the
fixes. Replacing a type argument that is already written can also narrow a type
that is inferred from the call, such as that of a list literal. The code can
then stop compiling, or throw a type error when another implementation is stored
there. Write that type explicitly, for example `<AuthService>[...]`.

`dart fix` cannot apply analyzer plugin fixes, so the package ships a batch
command. Run it from the consuming package root:

```sh
dart pub global activate view_model_lint
view_model_lint_fix --dry-run   # list the fixes
view_model_lint_fix             # apply them
```

`dart pub global run view_model_lint:fix` works without the executable on
`PATH`; for a local checkout, activate it with
`dart pub global activate --source path <path to view_model_lint>`. The command
reads diagnostics from `dart analyze`, so disabled rules and ignore comments are
respected. It applies the fixes in rounds: edits that touch the same code, or
that need the same variable name or key, wait for the next round, and
`--dry-run` lists only the first round. It then reports how many diagnostics
still need a manual change. Review the diff, then run `dart format`.

## Analysis boundaries

Rules identify resolved framework types and methods, including inherited VMs and
prefixed imports. Unrelated same-named classes and methods are not framework
APIs. Managed builders, local temporaries, getters, callbacks, and transformed
plain values are not treated as stored VM instances.

Cycle detection follows the VM's own `viewModelBinding.read/watch` calls. Within
the current library, including its parts, it checks statically visible calls.
Across libraries it follows VM getters/fields that directly return a resolution.
Dynamic calls, indirect helper-function dependencies, key/tag identity, and
runtime overrides are outside this proof. Type cycles are advisory and cannot
replace runtime instance-cycle validation. Unknown key/aliveForever expressions
are not guessed to be null/true.

`view_model_listen_in_build` checks only the member's own body; listeners
registered inside a callback or a builder closure are not reported. Nor is a
ViewModel's own `listen` if the callback that it returns is kept, as in
`_cancel = item.listen(...)`, because the code can then remove the old listener.
`view_model_identity_collision` compares resolutions within one class through
its own binding or a binding field, or through one binding variable. It reads the
spec declaration, including imported specs, and stays silent when the key is set
or unknown. An argument varies when it reads a variable declared in an enclosing
loop or closure, or a parameter of the enclosing method other than `build`,
unless each run declares or assigns the binding as well. Otherwise arguments are
compared by source text.

The rule compares two resolutions only if they can go through the same binding:

- An assignment between them, or a call of a function in the library that makes
  one, such as `restart()`, separates them.
- A variable that is assigned again, such as one that `setUp` fills for every
  test, is compared only within one function. So is a variable of another library
  that is not `final`, because its assignments are unknown.

The rule does not compare specs that an expression chooses between, such as
`read(flag ? a : b)`; give those distinct keys. `view_model_selector_with_watch`
follows final variables and single-expression getters in the current library.

`view_model_spec_type_mismatch` compares the written or inferred type argument
of a call with the one its spec declares. It says nothing when they match, so
type arguments can stay implicit, and it cannot check cached lookups, which have
no spec. A spec that loses its type before the call is reported where that
happens: an argument, a typed or overriding variable, an assignment, a cast, or
a return value, including each branch of `?:`, `??`, and a switch expression. A
spec constructed in place is skipped, because nothing else can resolve it, and so
is one handed on as `ViewModel`, because resolving that throws. The rule does not
see:

- a getter, `this.spec`, or `super.spec` that declares a narrower type than the
  member it overrides or sets;
- `widget.spec` in a `State<Badge>` that omits the type argument of its widget;
- a default parameter value, a `yield`, an element of a collection or record, or
  the result of a closure.

`view_model_temporary_spec` also accepts a generic top-level function or static
method whose body only returns the spec, because Dart has no generic variables;
this is the form `@GenSpec` generates for generic ViewModels. A replacement
passed directly to `setProxy`, `overrideWith`, or `runWithOverride` is accepted
because it is reached only through the stable spec it overrides.
`view_model_undisposed_binding` searches the whole library for `dispose()` or a
`dispose` tear-off on the stored variable. It also stays silent where a new owner
can get the binding: as an argument, a return value, an element of a collection
or record, or a variable of a pattern, and through an assignment to another
variable, a setter, or a field of another library.

## Development

```sh
dart pub get
dart analyze --fatal-infos --fatal-warnings lib test
dart test --concurrency=1
dart run bin/fix.dart --dry-run <consumer package>
```

Tests cover positive cases, false-positive boundaries, cross-file cycles and
specs, configuration, opt-in rules, every quick fix, plugin loading by a real
`dart analyze` process, and the batch fix command on a generated package. This package
shares its release version with `view_model`, `view_model_annotation`, and
`view_model_generator`. See the repository
[publishing skill](https://github.com/lwj1994/flutter_view_model/blob/main/.agents/skills/publish-process/SKILL.md)
for the coordinated release procedure.

Integration follows the [Dart analyzer plugin documentation](https://dart.dev/tools/analyzer-plugins).
