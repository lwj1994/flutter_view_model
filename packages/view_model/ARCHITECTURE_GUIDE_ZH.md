# ViewModel 架构指南

> **核心哲学：**功能、服务、仓库、协调器或领域能力都可以成为受管理的
> ViewModel。模块之间通过 `viewModelBinding` 组合，不默认引入全局单例或
> service locator。

## 1. 定义受管理的功能模块

每个受管理实例都通过 `ViewModelSpec` 声明，模块依赖则通过解析型 getter
暴露：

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

优先使用 getter，不要通过 `late final`、构造函数字段或 `??=` 长期缓存子
ViewModel。这样显式 `recycle`、child disposal 或异步生命周期竞争后，下一次
访问仍能解析新的 generation。

## 2. Parent 持有的子 ViewModel 生命周期

每个成功创建的 parent 对象 generation 都会按需拥有一个稳定的内部 dependency
binding。通过它解析 child 会建立 `parent → child` 生命周期边，因此 child 不会
早于该 parent generation 被销毁。

parent dependency binding 还会把 parent 当前的 root bindings 实时传播到所有
已解析 child。owner path 按 source 区分：同一个 root 的直接路径，以及经过一个
或多个 parent 的路径可以同时存在，释放一条路径不会误删其他路径。

DevTools 会把已初始化/参与解析的 binding 作为显式节点登记，包括尚未连接 VM
的 root binding。内部 dependency binding 标记为 virtual，并通过
`parent VM → virtual binding → child VM` 展示 generation 所有权；root 实时传播
到 child 的实际 owner path 使用 `bindingOwnsViewModel` relationship 表达。
新协议不再保留旧的无类型 edge 格式。

下面的时序假设 parent 是普通实例（`aliveForever: false`）：

```mermaid
sequenceDiagram
    participant A as Root Binding A
    participant B as Root Binding B
    participant P as Parent VM generation
    participant D as Parent dependency binding
    participant C as Child VM

    A->>P: watch/read(parentSpec)
    P->>D: 延迟创建 generation scope
    P->>D: read/watch(childSpec)
    D->>C: 建立 parent 保活边并传播 A

    B->>P: 绑定同一个 keyed parent
    D->>C: 实时传播 B

    A-->>P: dispose / unbind
    D-->>C: 仅移除 A source
    Note over P,C: B 让同一 parent 与 child generation 继续存活

    B-->>P: 最后一个 root 离开
    P-->>D: 销毁 generation scope
    D-->>C: 释放 parent 保活边与 B source
    Note over C: 仅在没有 direct 或其他 parent owner 时销毁
```

这为 child 提供的是**生命周期下限**，不是完全相同的生命周期。若还有 direct
或其他 parent owner，child 可以比其中一个 parent 活得更久。若 parent 是
`aliveForever`，最后一个 root 离开也不会销毁 generation scope 或 child；它们会
保留到 `recycle` 或 `ViewModel.reset()`。

### Identity 规则

- 实例 identity 是解析泛型 ViewModel 类型 `T` 加 effective `key`；`tag` 只用于
  分组。spec 对象、builder、构造参数都不参与身份：同一 binding 内两个不同的
  无 key spec 只要 `T` 相同，就解析到同一个实例。
- `T` 是解析调用处的类型参数。省略不写时，Dart 先按接收处的类型推断，然后才看
  spec；getter 声明成接口，解析的就是接口，而不是 spec 声明的实现类。应在调用处
  写出 spec 的类型，或者直接把 spec 声明为接口类型。
- root 内的 unkeyed VM 使用该 root binding 的私有 default key。
- unkeyed child 使用 parent generation 的私有 default key。只要 parent 对象仍
  存活，即使 A/B root 加入或离开，该 key 也保持稳定。
- parent 被 `recycle` 后，下一次按 spec 解析会创建新的 generation，并获得新的
  child 私有作用域；旧的 unkeyed dependency tree 不迁移。
- 跨独立 parent generation 共享 child，或同一 binding 内需要多个同类型 child
  时，应显式提供 key。
- 所有 `aliveForever` ViewModel 都必须显式提供 key；root 与 nested 解析会在
  builder 执行前应用同一条校验，底层 Store 还会为内部 factory 再做一次兜底。

## 3. 优先使用带 spec 的 read 与 watch

正常模块依赖应使用稳定 spec。两个 API 都能在缺失时创建实例并建立生命周期
所有权。`read` 的含义是“不监听 ViewModel 自身的 `notifyListeners()`”，不是
“不 bind”；它仍会感知 handle 的 dispose/recycle。

| API | 创建实例 | bind | VM 自身通知 | Handle dispose/recycle |
| --- | --- | --- | --- | --- |
| `watch(spec)` | 是 | 是 | 是 | 是 |
| `read(spec)` | 是 | 是 | 否 | 是 |

child 更新需要通知 parent 时，在 parent 内使用 `watch`。依赖通知逐条向上
传播，同步事务只合并 root binding 的刷新：事务内的通知全部送达之后，每个 root
刷新一次；只有另一个 root 的 `onUpdate` 又改了它监听的状态，才会再刷新。只需命令式
调用且不希望 child 状态通知冒泡时，使用 `read`。

业务响应使用 `listen*`，不再覆写已移除的 `onDependencyNotify`。在初始化时
注册一次，不放进会重复求值的 getter。业务监听不参与 root 刷新去重，多个
依赖更新时可能观察到中间值。状态监听中再次设置状态时，新状态立即生效，
新的事件等待当前事件交付给所有剩余监听者后再派发。`recycle` 之后，同一个
binding 再次解析该 identity 时，订阅会接到新实例上。

### Cached lookup 是高级 escape hatch

> [!CAUTION]
> 一般不要绕过 spec，去获取“恰好已经存在”的缓存。cached lookup 依赖其他
> owner 先创建实例，会让调用方耦合缓存 identity/顺序，而且不能创建缺失的
> 依赖。只有明确需要跨 owner 查询缓存，并完全理解其生命周期时才使用。

| API | 缺失时创建 | 命中后 bind | VM 自身通知 | Handle dispose/recycle |
| --- | --- | --- | --- | --- |
| `watchCached(key/tag)` | 否 | 是 | 是 | 是 |
| `readCached(key/tag)` | 否 | 是 | 否 | 是 |
| `maybeWatchCached(key/tag)` | 否；返回 `null` | 是 | 是 | 是 |
| `maybeReadCached(key/tag)` | 否；返回 `null` | 是 | 否 | 是 |
| `watchCachesByTag(tag)` | 否；返回全部命中 | 是 | 是 | 是 |
| `readCachesByTag(tag)` | 否；返回全部命中 | 是 | 否 | 是 |

不传 `key` 和 `tag` 时，单实例查询返回该类型共享缓存中仍存在的、创建时间最新的
实例。访问旧实例不会改变创建顺序；后续新建或回收实例可能改变下一次查询结果。
按 tag 查询单个实例时返回匹配实例中最新创建的一个，命中多个实例时打印 debug
歧义提示。需要所有匹配实例时使用 tag 批量 API。

## 4. 构造与判环

受管理的依赖图必须保持无环：

- 同步构造期间，construction lineage 内重复出现的 unkeyed ViewModel 类型会快速
  失败；重复的显式 `T + key` identity 也会失败。
- 运行期新增依赖边时，self 或间接 owner cycle 会在提交边之前被拒绝。
- diamond graph 合法，不会被误判为环。

builder 或 constructor 失败具有原子性：期间暂存的 dependency scope、children、
listeners 与 owner paths 都会回滚，已经用 `addDispose` 注册的清理回调随之执行。此后
这个 ViewModel 视为已销毁，对构造函数里启动的异步任务也一样，除非之后的 builder 再次
使用同一个对象。builder 用到的其他 ViewModel，以及顺带创建的其他类型的全局 ViewModel，
都不受影响。`onCreate` 异常继续沿用现有策略：交给 `ViewModelConfig.onError`，没有配置时
交给 `FlutterError.reportError`，已构造的实例继续使用。

所有权写入统一通过 handle 的 `bindOwner` / `unbindOwner`。解析先验证依赖边，
登记依赖关系与销毁跟踪，再提交 handle sources 和 ViewModel refs，之后才调用
`onBind`。owner 传播读取已提交的状态；重入释放不会留下迟到的 ref，也不会误删
重新建立的依赖边。绑定失败只回滚本次增加的 sources；没有 owner 的新 generation
即使声明了 retention 也会销毁，已有共享 generation 的 owners 和订阅保持不变。
生命周期 hook 抛错仍沿用上报后继续执行的策略。

## 5. 生命周期控制

- 普通实例在最后一个 binding source 离开时自动销毁。
- `aliveForever` parent 的外部 roots 归零后，已经解析的依赖图仍被传递性保活，
  直到显式 `recycle` 或 `ViewModel.reset()`。
- `recycle(vm)` 是全局强制销毁 escape hatch。它会移除所有 root/parent owner，
  其他使用方和 `aliveForever` 实例也会受影响。
- 不提供原位替换 API。独立的新实例应使用新的显式 key；若明确要全局替换，先
  `recycle(vm)`，再让解析型 getter 在下次访问时通过 `watch(spec)`/`read(spec)`
  创建新的 handle 与 dependency tree。
- 在 `onDispose(arg)` 里、`super.onDispose(arg)` 之前，依赖仍然可用。不要在
  `dispose()` 或 `addDispose` 回调中解析依赖，它们在此之后才执行。
- `ViewModel.reset()` 拒绝一切解析，`onDispose` 里的解析也不例外。覆写抛错时，
  ViewModel 自身的清理照常完成，但会跳过这个覆写剩下的代码，所以要先销毁持有它的
  Binding，再 reset。`aliveForever` 实例比 Binding 活得久，要在这两步之间
  `recycle`。提前回收的话，还活着的 Owner 可能又把它创建出来。
- 销毁之后才注册的 `addDispose` 回调会立即执行。

## 6. 独立 Binding Host

启动逻辑、服务或测试需要持有 ViewModel，但自身不需要成为 ViewModel 时，使用
`with ViewModelBinding`：

```dart
class AppInitializer with ViewModelBinding {
  Future<void> init() async {
    await viewModelBinding.read(configSpec).fetch();
    await viewModelBinding.read(authSpec).check();
  }
}
```

host 应存活到其所有权结束，并在结束时始终调用 `dispose()`。
