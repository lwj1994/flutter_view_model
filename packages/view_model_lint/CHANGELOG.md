## Unreleased

- The `view_model_cached_instance` fix, in the IDE and in the batch command, is no
  longer offered where the library can use the ViewModel after the binding is
  disposed: in the `dispose()` of a ViewModel or an `addDispose` callback, after
  `super.dispose()` in a `State`, after an `await` or a `yield` without a check of
  `isDisposed` or `mounted`, or in a callback that can run later. The field still
  had its ViewModel there, but the getter threw, and the rest of a `dispose()` did
  not run. RULES.md says how to change such code by hand.

## 1.5.0

Rules that can report more in existing code:

- Add the `view_model_spec_type_mismatch` warning, enabled by default. It reports
  a `read`, `watch`, `listen*`, or `ViewModelBuilder` call that resolves another
  type than its spec declares, usually because the omitted type argument was
  inferred from an interface-typed receiver. The type is part of instance
  identity, so such a call does not get the instance the spec shares. The quick
  fix writes the spec's type at the call, which changes the instance it gets; the
  batch command therefore reminds you to check cached lookups. The rule also
  reports where a spec is handed on as a spec of a supertype, for example as a
  constructor argument, because the calls that resolve it there look consistent.
- `view_model_cached_instance` also reports a ViewModel whose type is a type
  parameter, such as `late final VM viewModel` in a base page class with
  `VM extends ViewModel`, and a resolution inside a cascade, `?:`, `??`, a switch
  expression, or a cast, such as `late final auth = read(authSpec)..load()`.
- `view_model_selector_with_watch` also checks `StateViewModelSelector`, and
  `view_model_instance_handoff` also checks primary constructors.
- `view_model_identity_collision` also sees a loop variable that a pattern
  declares, as in `for (final (index, id) in ids.indexed)`, and checks every file
  of a library that has `part` files. It used to stop after the first one.

False positives that are gone:

- `view_model_identity_collision` no longer compares resolutions that go through
  different bindings: one that `setUp`, a loop, or a function creates for every
  run, one that the code replaces between two resolutions, for example through a
  `restart()` function, or a binding field that two classes inherit. Nor does it
  compare a `Paged<User>` with a `Paged<Post>`; they are different types.
- `view_model_undisposed_binding` sees a `dispose()` call behind `!`, a cast, or a
  cascade. It no longer reports a binding that a map, a record, a setter, a
  pattern, or a field of another library takes over, or
  `addTearDown(ViewModelBinding().dispose)`.
- `view_model_temporary_spec` accepts a replacement passed to `overrideWith` or
  `runWithOverride`, as it did for `setProxy`, and a top-level or static spec that
  `?:` or a switch expression chooses.
- `view_model_unmanaged_construction` accepts a builder that `?:` or a switch
  expression chooses, a `builder:` argument of a subclass of a spec or of a
  function that returns a spec, and the `build` method of a mixin or an enum that
  implements `ViewModelFactory`.
- `view_model_listen_in_build` no longer reports a ViewModel's own `listen` if the
  callback that it returns is kept, as in `_cancel = item.listen(...)`.

Quick fixes and the batch command:

- The `view_model_temporary_spec` fix that moves an inline spec to a top-level
  variable keeps the type that the call gave the spec, such as `Auth` in
  `Auth get auth => read(ViewModelSpec(builder: AuthImpl.new))`. The variable used
  to take the type of the builder, which is another instance identity.
- The `view_model_temporary_spec` fixes no longer break or change working code.
  A field becomes `static` only if it is private, its own class is all that uses
  it, and nothing assigns or overrides it. Any other field, for example one that is
  read as `widget.spec`, keeps a reference to a spec that moves to a top-level
  variable.
  A spec stays in place if an argument such as `key: Session.userId` can differ
  from call to call, or if its builder uses a member of the enclosing extension
  or only assigns a local variable or a field.
- Quick fixes write a type only where its name means that type. They no longer
  confuse classes that share a name, or use a name that a type parameter or a
  member around the code hides. They no longer import the `src` libraries of
  another package, or a library that gives another meaning to a name in use.
- Quick fixes no longer change the type they write. A type parameter of a mixin,
  an extension, or a local function became its bound, and `(int, List<int>)`
  became `(int, List<dynamic>)`.
- Quick fixes keep comments where they are: behind a member, between `=` and the
  value, and above an `aliveForever` argument.
- The `view_model_alive_forever_key` fix no longer makes specs share an instance
  by accident. Another spec of the same type in the library gets a key of its
  own, and there is no fix for a spec that uses its scope, such as a parameter.
  A `$` in the name of a spec is escaped in its key.
- The `view_model_cached_instance` fix is no longer offered where a getter would
  not do the same: every access could resolve another instance, as with
  `itemSpec(Object())` or a getter of the library that creates a value, or the
  library reads a private field as a promoted type, as after
  `if (_auth != null)`. It is not offered either where the value reads a
  primary constructor parameter that is not a field, or while the type of the
  spec is unresolved, for example before `build_runner` has run.
- The batch command gives every variable and key that it adds in a library a name
  of its own, and runs as many rounds as it takes, not ten. It also says when
  `dart analyze` reported nothing at all, because a plugin that is not enabled or
  cannot be downloaded looks the same.

Documentation:

- Correct the `view_model_instance_handoff` example in RULES.md: separate owners
  share an instance only through a keyed spec.

## 1.4.0

- Migrate to analyzer 14 (`analyzer` >=14.3.0 <15.0.0, `analysis_server_plugin`
  ^0.3.22). The Dart 3.14 / Flutter 3.50 analysis server only loads plugins
  built on analyzer 14, so 1.3.x silently reported nothing there.
- Require Dart 3.13 / Flutter 3.47 or newer; older SDKs can stay on 1.3.x.
- Rules, quick fixes, and the batch fix command are unchanged. Named arguments
  in record literals now count as an escape for
  `view_model_undisposed_binding`, as they did before analyzer 14 split
  `NamedExpression`.

## 1.3.4

- Align the version with `view_model` 1.3.4. The analyzer rules are unchanged.

## 1.3.3

- `view_model_temporary_spec` no longer reports a custom `ViewModelFactory`
  constructed at the call. It resolves by its own `key()` and often takes
  per-call constructor arguments, so this is the intended legacy usage.
- `view_model_undisposed_binding` no longer reports a binding held by a
  top-level variable or static field, which is an app-wide owner.
- This release ships only `view_model_lint`; `view_model`,
  `view_model_annotation`, and `view_model_generator` stay at 1.3.1.

## 1.3.2

- Add six warnings: `view_model_listen_in_build`, `view_model_instance_handoff`,
  `view_model_identity_collision`, `view_model_selector_with_watch`,
  `view_model_undisposed_binding`, and `view_model_temporary_spec`.
- Add the opt-in `view_model_cached_lookup` info for cached queries. Enable it
  through the plugin's `diagnostics` map.
- `view_model_cached_instance` also reports VMs from host extensions and single
  cached queries.
- Add IDE quick fixes for `view_model_cached_instance`,
  `view_model_alive_forever_key`, `view_model_selector_with_watch`, and
  `view_model_temporary_spec`.
- Add the `view_model_lint_fix` batch command (`dart pub global run
  view_model_lint:fix [--dry-run]`), because `dart fix` cannot apply analyzer
  plugin fixes.
- Add `RULES.md` with good and bad examples for every rule.
- This release ships only `view_model_lint`; `view_model`,
  `view_model_annotation`, and `view_model_generator` stay at 1.3.1.

## 1.3.1

- Remove `view_model_parameterized_spec_key`. Parameterized specs may omit a
  key without a diagnostic. Keep the four remaining warnings, including the
  explicit key requirement for `aliveForever`.

## 1.3.0

- Add a native analyzer plugin with five ViewModel usage warnings.
- Support IDE diagnostics, `dart analyze`, per-rule configuration, and ignores.
- Add rule regression tests and real analyzer-process integration tests.
- Support analyzer 8.4 through 10.x, including native plugin loading on newer Dart SDKs.
