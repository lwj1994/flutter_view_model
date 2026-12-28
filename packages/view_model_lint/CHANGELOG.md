## Unreleased

- Add the `view_model_spec_type_mismatch` warning, enabled by default. It reports
  a `read`, `watch`, `listen*`, or `ViewModelBuilder` call that resolves another
  type than its spec declares, usually because the omitted type argument was
  inferred from an interface-typed receiver. The type is part of instance
  identity, so such a call does not get the instance the spec shares. The quick
  fix writes the spec's type at the call, which changes the instance it gets; the
  batch command therefore reminds you to check cached lookups. The rule also
  reports where a spec is handed on as a spec of a supertype, for example as a
  constructor argument, because the calls that resolve it there look consistent.
- The `view_model_temporary_spec` fix that moves an inline spec to a top-level
  variable keeps the type that the call gave the spec, such as `Auth` in
  `Auth get auth => read(ViewModelSpec(builder: AuthImpl.new))`. The variable used
  to take the type of the builder, which is another instance identity.
- The `view_model_temporary_spec` fixes no longer break or change working code.
  A field becomes `static` only if its own class is all that uses it and nothing
  assigns or overrides it. Any other field, for example one that is read as
  `widget.spec`, keeps a reference to a spec that moves to a top-level variable.
  A spec stays in place if an argument such as `key: Session.userId` can differ
  from call to call, or if its builder uses a member of the enclosing extension
  or only assigns a local variable or a field.
- Quick fixes write a type only where its name means that type. They no longer
  confuse classes that share a name, import the `src` libraries of another
  package or a library that gives another meaning to a name in use, or turn
  `(int, List<int>)` into `(int, List<dynamic>)`.
- The `view_model_alive_forever_key` fix no longer makes specs share an instance
  by accident. Another spec of the same type in the library gets a key of its
  own, and there is no fix for a spec that uses its scope, such as a parameter.
- The `view_model_cached_instance` fix is no longer offered where every access of
  the getter could resolve another instance, as with `itemSpec(Object())`.
- The batch command gives every variable and key that it adds in a library a name
  of its own, and no longer stops after ten rounds.
- `view_model_undisposed_binding` no longer reports
  `addTearDown(ViewModelBinding().dispose)`.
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
