# AGENTS.md

Repository guidance for agents working in the `view_model` monorepo.

## Repository Scope

This repository is a Flutter monorepo centered on the `view_model` ecosystem.

Packages under `packages/`:

- `view_model`: main Flutter package
- `view_model_annotation`: annotation package for code generation
- `view_model_generator`: source_gen/build package for `@GenSpec`
- `view_model_lint`: optional native analyzer plugin (Dart 3.13+), eleven usage
  warnings plus the opt-in `view_model_cached_lookup` info, IDE quick fixes, and
  the `view_model_lint:fix` batch command; recommend enabling it in business
  packages. Test with
  `zsh -ic 'fd test --concurrency=1'` in its package directory. Keep its version aligned
  with the other three published packages and follow the publishing skill.
- `view_model_devtools_extension`: local DevTools extension, not published
- `view_model_benchmark`: local runtime and widget/frame benchmark app, not published

Examples under `example/`:

- `counter`
- `todo_list`

## Skills

A skill is a set of local instructions stored in a `SKILL.md` file. Use the smallest set of skills that fully covers the request.

Available repo-local skills:

- `Publish Process`
  - Description: workflow for publishing `view_model` packages in the correct order
  - Path: `.agents/skills/publish-process/SKILL.md`
- `view_model`
  - Description: build or refactor Flutter state management with the `view_model` package, including `ViewModel`, `ViewModelBinding`, `ViewModelSpec`, watch/read semantics, lifecycle, pause-resume, testing, and code generation
  - Path: `.agents/skills/view_model/SKILL.md`

## Skill Trigger Rules

Use a skill in the current turn when either condition is true:

- The user explicitly names the skill.
- The task clearly matches the skill description.

Do not carry skills across turns unless the user re-mentions them or the new request clearly triggers them again.

If multiple skills apply:

- Choose the minimal set that covers the request.
- State which skills you are using and in what order.

If a skill file is missing or blocked:

- Say so briefly.
- Continue with the best fallback approach.

## How To Use Skills

1. Open the relevant `SKILL.md`.
2. Read only what is necessary to complete the task.
3. When a skill references relative paths, resolve them relative to that skill directory first.
4. Load extra references only when needed.
5. Reuse scripts, examples, and assets from the skill folder when they exist.

## Repository Working Rules

- Read the codebase before making assumptions.
- Prefer existing patterns in the target package.
- Keep changes scoped to the relevant package.
- Do not update package dependency versions unless the task is explicitly about releases or compatibility.
- If working on `view_model` architecture, prefer the `view_model` skill as the source of truth.
- If working on publishing, prefer the `Publish Process` skill.

## ViewModel Test Rules

- ViewModel tests must run single-threaded and in declaration/runner order.
  The runtime registry, configuration, lifecycle observers, and legacy spec
  proxies are process-global mutable state; do not enable parallel test files,
  test sharding, or concurrent groups. Use `zsh -ic 'ff test --concurrency=1'`.
- Never instantiate a ViewModel directly in a test body or `setUp` callback.
  Put constructor calls inside a `ViewModelSpec`/factory builder and resolve the
  instance through a `ViewModelBinding` with `read` or `watch`.
- Do not retain ViewModels in `late`/`final` test fields. Expose them through a
  getter that resolves via the test binding, and dispose that binding in
  `tearDown` or `addTearDown`.

## Package-Specific Notes

### `packages/view_model`

- Primary library entrypoint: `lib/view_model.dart`
- Contains the main runtime and the broadest test coverage
- Depends on `view_model_annotation`

### `packages/view_model_annotation`

- Primary library entrypoint: `lib/view_model_annotation.dart`
- Keep it lightweight and stable
- Changes here can require coordinated updates in generator and main package

### `packages/view_model_generator`

- Primary library entrypoint: `lib/view_model_generator.dart`
- Generator behavior should remain aligned with `view_model_annotation`
- Test generated behavior when changing parsing or output

### `packages/view_model_devtools_extension`

- Local DevTools extension
- `publish_to: none`
- Depends on local path `../view_model`

### `packages/view_model_benchmark`

- Local runtime and widget/frame benchmark app
- `publish_to: none`
- Depends on local path `../view_model`
- Run physical-device benchmarks in profile mode

## getInstance 获取逻辑

实例获取分为三层：`ViewModelBinding` → `AutoDisposeInstanceController` → `Store`。

### 公开 API（ViewModelBinding）

#### 推荐的 spec-based 解析

| 方法 | 创建实例 | bind | addRef | ViewModel listener | handle dispose listener |
|------|---------|------|--------|-------------------|------------------|
| `watch(factory)` | 是 | 是 | 是 | 是（root 更新 / parent 冒泡） | 是 |
| `read(factory)` | 是 | 是 | 是 | 否 | 是 |

#### 高级 cached 查询（通常不推荐）

这些 API 只查询已由其他路径创建的缓存，不能替代 spec-based 依赖解析。

| 方法 | 创建实例 | bind | addRef | ViewModel listener | handle dispose listener |
|------|---------|------|--------|-------------------|------------------|
| `watchCached(key/tag)` | 否 | 是 | 是 | 是 | 是 |
| `maybeWatchCached(key/tag)` | 否 | 命中时是 | 命中时是 | 命中时是 | 命中时是 |
| `readCached(key/tag)` | 否 | 是 | 是 | 否 | 是 |
| `maybeReadCached(key/tag)` | 否 | 命中时是 | 命中时是 | 否 | 命中时是 |
| `watchCachesByTag(tag)` | 否 | 是 | 是 | 是 | 是 |
| `readCachesByTag(tag)` | 否 | 是 | 是 | 否 | 是 |

关键区别：

- **watch vs read**：watch 注册 ViewModel listener（`_addListener`）；root/widget
  binding 会触发 `onUpdate`/rebuild，dependency binding 会向 parent 冒泡。read
  不响应 ViewModel 自身通知，但仍感知 handle dispose/recycle。
- **有 factory vs Cached**：有 factory 时可以创建新实例；Cached 只查找已有缓存。
- **Cached API 是高级查询入口**：正常模块依赖应保留 spec，并通过
  `watch(spec)`/`read(spec)` 解析。不要绕过 spec 去捞“恰好存在”的缓存；只有
  明确需要跨 owner 查询，并理解 cache identity、创建顺序、未命中、tag 多匹配
  与生命周期耦合时才使用 cached/maybe/tag batch API。
- **handle dispose listener**：注册在 `InstanceHandle`（ChangeNotifier）上，仅在
  handle 被 dispose（包括强制 `recycle`）时触发，不响应 ViewModel 自身的
  `notifyListeners()`。
- **`readCachesByTag` 是批量版 `read`**：它不会响应 ViewModel 自身的
  `notifyListeners()`，但会注册 handle dispose listener，因此实例被回收时仍会
  触发 binding 更新；同时它也会执行 `bind + addRef`，并在 binding dispose 时
  自动 `unbind/removeRef`。

### 内部调用链

```
watch/read/watchCached/readCached
  → ViewModelBinding._getViewModel(listen)
    → 按 key 查找 → _requireExistingViewModel
    → 有 factory → _createViewModel → 已直接持有时用 _resolvedHandles 里的 handle
                                    → 否则 AutoDisposeInstanceController.getHandle
    → 按 tag 回退 → _requireExistingViewModel
    → listen=true 时追加 _addListener（ViewModel listener）

watchCachesByTag/readCachesByTag
  → AutoDisposeInstanceController.getInstancesByTag(tag)
    → 预检全部依赖边，再逐个统一 attachment（持有 + handle listener）
    → 失败时回滚本次新建的 registration，保留原有持有与订阅
  → listen=true 时追加 _addListener（仅 watchCachesByTag）
```

### AutoDisposeInstanceController.getInstance

1. 将 `viewModelBinding.id` 注入 factory arg 的 `bindingId`
2. 调用 `instanceManager.getNotifier(factory, onResolve: ...)` → `Store.getNotifier()`
   - 缓存命中：交给 controller 的统一 attachment 入口，不提前 bind
   - 缓存未命中：builder + `onCreate` 完成后登记 handle/cache/dispose listener，
     再进入同一个 attachment 入口；失败时回收没有 owner 的暂存新 generation
3. attachment 先判环，再登记 parent-child edge 与 handle dispose listener；通过
   `InstanceHandle.bindOwner` 一次提交 handle source 和 ViewModel ref，之后才
   派发 `onBind` 与 owner 传播。重复解析不会重复持有或注册 listener
4. direct 与 parent 传播统一使用 `bindOwner` / `unbindOwner`，不要在 controller
   或 dependency binding 中分别写 `bind + addRef` / `removeRef + unbind`。
   RefHandler 的 owner 列表从 sources 推导；重入清理只释放原 registration/edge

### 注意事项

- `getInstance` 内部无条件注册 handle dispose listener，`listen` 参数只在
  ViewModelBinding 层控制 ViewModel listener（`_addListener`）。
  `getInstancesByTag(tag)` 同样为每个命中 handle 注册 dispose listener；
  `watchCachesByTag` 与 `readCachesByTag` 的差别只在于前者会额外追加
  `_addListener` 响应 ViewModel 自身的 `notifyListeners()`。
- 修改 `listen` 传参时必须理解 watch/read 语义差异，不可随意将 `false` 改为 `true`。

## Parent → Child 生命周期契约

- 每个成功创建的 parent ViewModel 对象 generation 都按需拥有一个稳定的内部
  `ViewModelDependencyBinding`。通过 parent 的 `viewModelBinding` 成功解析 child
  后，会建立 `parent → child` 保活边，因此 child 生命周期不能短于该 parent
  generation。
- parent 当前所有 external root bindings 会实时传播到已解析 child；root 后续
  bind/unbind 也必须同步。`InstanceHandle` 与 `ViewModelBindingHandler` 按 source
  区分 direct、parent 及多 parent 路径：首 source 触发 `onBind(id)`，最后 source
  才触发 `onUnbind(id)`。
- unkeyed child 使用 parent generation dependency binding 的私有 default key；
  root owner 切换不会换 key。parent 被 `recycle` 后，旧 dependency tree 会随旧
  generation 释放；下一次按 spec 解析的新 parent 获得新的 binding/key。
- `watch/read`、cached/maybeCached 与 tag batch API 命中时都建立相同的 parent
  生命周期边。只有 watch 变体冒泡 child 的 `notifyListeners()`；read 变体仍感知
  handle dispose/recycle。
- 所有 `aliveForever` ViewModel 都必须显式 key，root 与 nested 解析统一在
  builder 执行前校验，底层 Store 也必须兜底。`aliveForever` parent 会传递性
  保活其已解析 child，直到 `recycle` 或 `ViewModel.reset()`。
- 依赖图必须无环。构造期按 construction lineage 判定 unkeyed self/indirect
  recursion，运行期在提交 owner edge 前判环；diamond graph 合法。builder 或
  constructor 失败必须回滚暂存 scope。
- 不提供原位替换实例的 `recreate` API。需要新实例时，使用显式新 key；若明确
  接受影响所有 owners，也可先 `recycle`，再由 getter 通过 `watch/read(spec)`
  重新解析。
- 同步通知使用 propagation transaction，仅合并 root binding 的刷新请求，并在
  最外层通知全部送达后让每个 root 刷新一次；只有另一个 root 的 `onUpdate` 又改动
  它监听的状态，才会再刷新。dependency binding 逐条转发通知，
  业务响应使用显式 `listen*`，`recycle` 后随同一 binding 的再次解析接续。状态事件按
  发生顺序派发，包括监听回调中再次设置状态。异步 microtask/Future 通知必须
  开启新事务。

## Publishing Notes

When publishing, follow `.agents/skills/publish-process/SKILL.md`.

Current expected publish order:

1. `view_model_lint`, by hand before the release tag is pushed
2. `view_model_annotation`
3. `view_model_generator`
4. `view_model`

Pushing the tag publishes the last three.

Do not publish `view_model_devtools_extension`.
