---
name: view_model
description: Guide for building and using ViewModels with reference-counted lifecycle and reactive binding in Flutter.
mintlify-proj: flutter-view-model
---

# view_model Skill

This skill provides comprehensive instructions for using the `view_model` state management library in Flutter. It focuses on architecture, reactivity, and lifecycle management.

## 核心设计哲学 (Core Philosophy)

`view_model` 是一个基于 **类型键 (Type-keyed)** 和 **引用计数 (Reference Counting)** 的状态管理系统.
- **自动生命周期**: ViewModel 的存活取决于是否有活跃的 Binding。
- **跨 Context 自由**: 在任何混入了 `ViewModelBinding` 的类中都可以访问 ViewModel，无需 `BuildContext`。
- **高性能**: 自动处理 暂停/恢复 逻辑，不可见时不刷新。

## 1. 核心 Mixins

### `with ViewModel`
用于定义受管实例。
- 提供 `onCreate`, `onBind`, `onUnbind`, `onDispose` 钩子。
- 使用 `notifyListeners()` 或 `update(() => ...)` 触发通知。
- 可通过 `viewModelBinding` 访问其他依赖。
- 使用 `addDispose(callback)` 注册清理逻辑。

### `with ViewModelBinding`
用于访问 ViewModels (Binding Host)。
- 在 Widget 中通常使用 `ViewModelStateMixin` 或 `ViewModelStatelessMixin`。
- 提供 `viewModelBinding.watch()` (响应式) 和 `viewModelBinding.read()` (非响应式)。

## 2. 定义 ViewModelSpec

`ViewModelSpec` 是 ViewModel 的工厂定义。

**实例身份 = 解析泛型类型 `T` + 有效 `key`。** Spec 对象、构造参数、builder
返回对象的运行时类型和 `tag` 都不会独立区分实例。缓存命中时复用已有实例，
不会重新执行 builder。

| 用法 | 实例行为 |
| --- | --- |
| 同一 Binding、同一 `T`、未设置 key | 复用一个实例，即使使用不同 Spec 或传入不同参数。 |
| 不同 Binding、同一 `T`、未设置 key | 各自创建实例；不同父 ViewModel 的依赖也遵循此规则。 |
| 同一 `T`、相等的显式 key | 在实例存活期间跨 Binding 共享。 |
| 不同 `T`、相等的显式 key | 各自独立。 |

普通模块需要每个 Binding 一份实例时，保持无 key 即可。需要共享或按实体 ID
区分实例时，显式设置 key。参数不会自动成为 key：同一 Binding 中，无 key 的
`userSpec('A')` 和 `userSpec('B')` 会返回第一次创建的实例；不同父模块使用同一个
无 key Spec，也不会共享子实例。参数改变但 key 不变时，不会重新配置已有实例。

`T` 是调用处的类型参数。省略不写时，Dart 先按接收处的类型推断，然后才看 Spec。
Spec 声明为 `AuthServiceImpl`，而 getter 写成 `AuthService get auth => ...read(authSpec)`
时，解析的是 `AuthService`，会得到另一个实例。接收处是父类型时，要写成
`read<AuthServiceImpl>(authSpec)`；通过接口使用的服务，直接把 Spec 声明为
`ViewModelSpec<AuthService>(builder: AuthServiceImpl.new)`。把 Spec 传给类型为
`ViewModelFactory<AuthService>` 的参数也一样，接收方解析的是 `AuthService`。
`view_model_lint` 的 `view_model_spec_type_mismatch` 会报告这两种情况。

key 只决定身份，不决定永久保活。共享实例默认在最后一个 owner 离开后释放；
只有需要在没有 owner 时继续存活，才设置带显式 key 的 `aliveForever: true`。

```dart
// 1. 无参数，单例共享
final authSpec = ViewModelSpec<AuthViewModel>(
  builder: () => AuthViewModel(),
  key: 'global_auth',
  aliveForever: true, // 全局常驻
);

// 2. 带参数，按需创建
final userSpec = ViewModelSpec.arg<UserViewModel, String>(
  builder: (id) => UserViewModel(id),
  key: (id) => 'user-$id', // 相同 ID 共享同一实例
);
```

## 3. Widget 集成

### 在 StatefulWidget 中
```dart
class MyPage extends StatefulWidget { ... }

class _MyPageState extends State<MyPage> with ViewModelStateMixin {
  CounterViewModel get vm => viewModelBinding.watch(counterSpec);

  @override
  Widget build(BuildContext context) {
    return Text(vm.count.toString());
  }
}
```

### 在 StatelessWidget 中
```dart
class MyWidget extends StatelessWidget with ViewModelStatelessMixin {
  CounterViewModel get vm => viewModelBinding.watch(counterSpec);
  
  @override
  Widget build(BuildContext context) => Text(vm.count.toString());
}
```

## 4. viewModelBinding 常用接口

| 方法 | 说明 |
| :--- | :--- |
| `watch(spec)` | 创建/获取并监听。UI 随通知刷新。 |
| `read(spec)` | 创建/获取但不监听。常用于事件回调。 |
| `watchCached<T>(key: ...)` | 寻找已存在的实例并监听。若无则报错。 |
| `readCached<T>(key: ...)` | 寻找已存在的实例但不监听。 |
| `listenState(spec, onChanged: ...)` | 监听 StateViewModel 的完整状态变化。 |
| `listenStateSelect(spec, selector: ..., onChanged: ...)` | 针对性地监听某个字段。 |
| `recycle(vm)` | 强制销毁实例，解绑所有连接。 |

### ViewModel 内的 read、watch 与 listen

| 用法 | child 变化时的行为 |
| --- | --- |
| `viewModelBinding.read(childSpec)` | 持有 child，不转发其普通状态通知。 |
| `viewModelBinding.watch(childSpec)` | child 通知 → parent 通知 → 监听 parent 的 binding 请求刷新。 |
| `viewModelBinding.listen*` | 执行显式业务回调，例如更新 parent 自身状态或触发副作用。 |

`read` 与 `watch` 的依赖持有、释放规则相同，区别在通知传播。`watch` 的目的
是最终触发 binding 刷新，不负责执行自定义业务逻辑；不再提供
`onDependencyNotify` 钩子。业务响应使用 `listen`、`listenState` 或
`listenStateSelect`，在初始化时注册一次，不要放入反复访问的 getter。
绑定持有的监听会在 binding 释放时自动清理。`recycle` 之后，同一个 binding 再次
解析该实例时，监听会接到新实例上；只监听、不读取的 host 需要自己调用一次
`read(spec)`。不要再注册一遍，否则每个回调会执行两次。

同步事务只合并 root binding 的刷新请求，dependency 通知和业务回调逐条
交付。所有通知送达之后，root `onUpdate` 才执行一次；只有另一个 root 的 `onUpdate`
又改了它监听的状态，才会再执行。需要响应每一次变化的业务逻辑放在显式监听中。多依赖更新可能产生中间值；状态监听内再次设置
状态时，状态立即生效，新事件等当前事件派发完毕后按顺序交付。

## 5. 状态管理进阶

### `StateViewModel<T>`
用于不可变状态。
```dart
class CounterViewModel extends StateViewModel<CounterState> {
  CounterViewModel() : super(state: const CounterState());
  
  void inc() => setState(state.copyWith(count: state.count + 1));
}
```

### 细粒度更新
使用 `StateViewModelValueWatcher` 只在特定字段变化时 rebuild。

## 6. 暂停/恢复 (Pause / Resume)

Widget host 默认会自动暂停，不需要注册 route observer：App 隐藏，或 Flutter 关闭
该子树的 `TickerMode` 时暂停刷新，恢复后如果期间有变化，只补一次刷新。只有 `recycle`
会立即刷新已暂停的 host，让它解析到新实例。

| 场景 | 默认行为 |
| --- | --- |
| 被不透明路由盖住的页面 | 暂停 |
| `CupertinoTabScaffold` 的非活动 tab、`Visibility(maintainState: true)` | 暂停 |
| 被弹窗、底部面板或透明路由盖住，仍然可见 | 继续更新 |
| App 可见但没有焦点，例如没有激活的桌面窗口、分屏 | 继续更新 |
| `IndexedStack` 子页面 | 不暂停，用 `TickerMode(enabled: index == i, ...)` 包一层 |
| 保活的 `TabBarView` 子页面 | 不暂停，用下面的写法包一层 |
| `StateViewModelValueWatcher`、`StateViewModelSelector` | 自己监听状态，不暂停 |

`TabBarView` 切换时会同时露出两个子页面，只按“是否选中”启用会在滑动时显示旧内容：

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

被透明的页面路由盖住时也要暂停，才需要 `PageRoutePauseProvider`，三步缺一不可：
通过 `viewModelBinding.addPauseProvider` 添加；在 `didChangeDependencies` 里调用它的
`subscribe(route)`；在 `navigatorObservers` 中注册 `ViewModel.routeObserver`。完整示例见
它的类文档。

## 7. 自动测试 (Testing)

`view_model` 使单元测试变得非常简单，因为它不强依赖于 `BuildContext`。

```dart
test('counter increments', () {
  final binding = ViewModelBinding(); // 创建测试用的 Binding
  final vm = binding.watch(counterSpec);

  expect(vm.count, 0);
  vm.increment();
  expect(vm.count, 1);

  binding.dispose(); // 销毁并解绑
});
```

监听和生命周期中的错误，只有发生在 `testWidgets` 的测试体执行期间才会让测试失败。纯
`test` 和 `tearDown` 里的错误不会；文件里只要声明过 `testWidgets`，连打印都没有。每个
测试文件都在 `setUp` 里先 `ViewModel.reset()`，再用转发到
`Zone.current.handleUncaughtError` 的 `onError` 初始化。

## 8. 代码生成 (Code Generation)

使用 `@GenSpec` 可以自动生成 `ViewModelSpec` 代码，减少样板代码。

```dart
@GenSpec()
class CounterViewModel with ViewModel { ... }
```

生成的文件将包含 `counterSpec`：类名去掉 `ViewModel` 后缀，首字母小写，再加 `Spec`。

## 9. 最佳实践

1. **依赖注入**: 在 ViewModel 内部直接使用 `viewModelBinding.read(otherSpec)` 获取依赖。
2. **清理**: 永远优先使用 `addDispose()` 注册清理回调，而非手动覆写 `dispose()`。销毁之后才注册的回调会立即执行。清理时还需要依赖的，写在 `onDispose(arg)` 里、`super.onDispose(arg)` 之前。`ViewModel.reset()` 期间不能解析，测试里先销毁 Binding，再 `recycle` 比它活得久的 `aliveForever` 实例，最后 reset；提前回收的话，还活着的 Owner 可能又把它创建出来。
3. **单例**: 对全局状态（如 Auth, Config）使用 `aliveForever: true`。
4. **性能**: 在 `ListView` 的 Item 中，如果只是为了获取数据而不期望整个 Item 随全局状态刷新，优先使用 `read`。
5. **代码生成**: 配合 `view_model_annotation` 和 `view_model_generator` 使用 `@GenSpec` 减少样板代码。
