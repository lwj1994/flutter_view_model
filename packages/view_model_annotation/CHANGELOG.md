## 1.5.1

- Align the version with `view_model` 1.5.1. The annotation API is unchanged.

## 1.5.0

- Align the version with `view_model` 1.5.0. The annotation API is unchanged.
- Correct the template example in the documentation of `GenSpec`: a `key` or
  `tag` that interpolates parameters has to be a raw string.

## 1.4.0

- Align the version with `view_model` 1.4.0. The annotation API is unchanged.

## 1.3.4

- Align the version with `view_model` 1.3.4. The annotation API is unchanged.

## 1.3.1

- Align the version with `view_model` 1.3.1. The annotation API is unchanged.

## 1.3.0

- Align the version with `view_model` 1.3.0. The annotation API is unchanged.

## 1.2.1

- Align the version with `view_model` 1.2.1. The annotation API is unchanged.

## 1.2.0

- Align the version with `view_model` 1.2.0. The annotation API is unchanged.

## 1.1.2

- Version bump for consistency with the `view_model` 1.1.2 release.

## 1.1.1

- Version bump for consistency with the `view_model` 1.1.1 release.

## 1.1.0
- Version bump for consistency with the `view_model` 1.1.0 release line.
- Document that `aliveForever` declarations require an explicit non-null key.

## 1.0.7
- Version bump for consistency with `view_model` 1.0.7 release.

## 1.0.6
- Version bump for consistency with `view_model` 1.0.6 release.

## 1.0.5
- Version bump for consistency with `view_model` 1.0.5 release.

## 1.0.4
- Version bump for consistency with `view_model` 1.0.4 release.

## 1.0.3
- Fix documentation references from `@GenProvider` to `@GenSpec`.

## 1.0.2
- Improve release consistency for annotation package.

## 1.0.1
- Version bump for consistency

## 1.0.0
- Final release following API standardization and naming refinement.


## 0.14.2
- Update version for consistency

## 0.14.1
- Minor documentation updates

## 0.14.0-dev.1
- Development release

## 0.14.0-dev.0
- Development release

## 0.13.0
- Support `aliveForever`

## 0.2.1
- Rename `Expr` to `Expression`

## 0.2.0
- Add `key` and `tag` support in `@GenProvider` for both strings and
  non-string expressions.
- Introduce `Expression('code')` marker to unwrap expressions into builder closures.
- Prefer `factory ClassName.provider(...)` when present.
- Support up to 4 args with `arg`, `arg2`, `arg3`, `arg4`.
- Exclude `super` forwarded parameters from spec arguments.
- Special naming: `PostViewModel` -> `postSpec`.

## 0.1.0

- Initial release: extracted `GenProvider` and `genProvider` annotations
  from generator package to a standalone `view_model_annotation` package.
- Added README and example.
