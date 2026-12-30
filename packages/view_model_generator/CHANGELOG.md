## 1.5.1

- Align the version and exact annotation dependency with `view_model` 1.5.1.
  Code generation behavior is unchanged.

## 1.5.0

- Align the version and exact annotation dependency with `view_model` 1.5.0.
- Copy the code of an interpolation in a `key` or `tag` template as it is.
  Quoted strings in it, as in `r"user-${params['id']}"`, no longer give a part
  file that cannot be parsed.
- Do not take text inside an argument for another argument. `key: r'tag:$id'`
  gave a part file that cannot be parsed, and `Expression('(id, tag: 5)')` added
  a tag.
- Write parameter types and type parameter bounds the way the library names
  them. A type from an import with a prefix keeps the prefix, so the part file
  compiles, and a typedef stays a typedef.
- README: write `@GenSpec()` with parentheses, and say that a class without an
  unnamed constructor or a `spec` factory reports an error.

## 1.4.0

- Align the version and exact annotation dependency with `view_model` 1.4.0.
  Code generation behavior is unchanged.

## 1.3.4

- Align the version and exact annotation dependency with `view_model` 1.3.4.
  Code generation behavior is unchanged.

## 1.3.1

- Align the version and exact annotation dependency with `view_model` 1.3.1.
  Code generation behavior is unchanged.

## 1.3.0

- Align the version and exact annotation dependency with `view_model` 1.3.0.
  Code generation behavior is unchanged.

## 1.2.1

- Align the version with `view_model` 1.2.1 and update the
  `view_model_annotation` dependency to 1.2.1.
- Code generation behavior is unchanged.

## 1.2.0

- Align the version with `view_model` 1.2.0 and update the
  `view_model_annotation` dependency to 1.2.0.
- Code generation behavior is unchanged.

## 1.1.2

- Update `view_model_annotation` to 1.1.2 for release consistency.

## 1.1.1

- Include required named and positional `super` parameters in generated specs;
  preserve constructor defaults for optional parameters.
- Update `view_model_annotation` to 1.1.1.

## 1.1.0
- Version bump for consistency with the `view_model` 1.1.0 release line.
- Reject `@GenSpec(aliveForever: true)` when it has no explicit non-null key.

## 1.0.7
- Version bump for consistency with `view_model` 1.0.7 release.

## 1.0.6
- Version bump for consistency with `view_model` 1.0.6 release.

## 1.0.5
- Version bump for consistency with `view_model` 1.0.5 release.

## 1.0.4
- Version bump for consistency with `view_model` 1.0.4 release.

## 1.0.3
- Support generic type parameters in ViewModelSpec generation.
- Improve string interpolation and escaping handling for `key`/`tag` annotations.
- Improve annotation source parsing with proper delimiter matching (supports nested generics, maps, lists).
- Support prefixed annotation syntax (e.g., `@vm.GenSpec`).
- Add tests for escaping, raw templates, const references, generic classes, and comma-containing const expressions.

## 1.0.2
- Improve generator error reporting with explicit source errors.

## 1.0.1
- Version bump for consistency

## 1.0.0
- Final release supporting the new `@GenSpec` annotation and `ViewModelSpec` generation patterns.


## 0.14.2
- Update version for consistency

## 0.14.1
- Minor documentation updates

## 0.14.0-dev.1
- Development release

## 0.14.0-dev.0
- Development release

## 0.13.0
- Support `aliveForever` in generator

## 0.3.1
- Fix bugs

## 0.3.0
- Support nullable args

## 0.2.4
- Add `$view_model_Singleton_` prefix to the generated key for Singleton ViewModels to prevent naming collisions.

## 0.2.3
- fix bugs

## 0.2.1
- fix bugs

## 0.2.0
* Add key/tag support in `@GenProvider` for both strings and
  non-string expressions
* Introduce `Expression('code')` marker to unwrap expressions into builder
  closures
* Prefer `factory ClassName.provider(...)` when present
* Support up to 4 args with `arg`, `arg2`, `arg3`, `arg4`
* Exclude `super` forwarded parameters from spec arguments
* Special naming: `PostViewModel` -> `postSpec`



## 0.1.1
* fix bugs
## 0.1.0

* Initial release.
