library;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:view_model/src/view_model/pause_provider.dart';
import 'package:view_model/src/view_model/view_model_binding.dart';
import 'package:view_model/src/view_model/widget_mixin/schedule_rebuild.dart';
import 'package:view_model/src/view_model/widget_mixin/view_model_binding.dart';

/// Mixin that integrates ViewModels with Flutter's State lifecycle.
///
/// This mixin provides methods to watch and read ViewModels from within a
/// StatefulWidget's State. It automatically handles:
/// - ViewModel creation and caching
/// - Widget rebuilding when ViewModels change
/// - Pausing those rebuilds while the app is hidden or [TickerMode] is off
/// - Proper cleanup when the widget is disposed
/// - Debug information for development tools
///
/// Flutter turns [TickerMode] off for a page fully covered by an opaque route,
/// an inactive `CupertinoTabScaffold` tab, and a hidden
/// `Visibility(maintainState: true)`. Such a host pauses without a route
/// observer, while a page under a dialog, sheet or transparent route stays
/// live. Children of an `IndexedStack` or a kept-alive `TabBarView` pause only
/// when wrapped in a [TickerMode]. To pause on route changes as well, subscribe
/// a [PageRoutePauseProvider] to the route, as its documentation shows.
///
/// Example usage:
/// ```dart
/// final counterSpec = ViewModelSpec<CounterViewModel>(
///   builder: CounterViewModel.new,
/// );
///
/// class MyPage extends StatefulWidget {
///   @override
///   State<MyPage> createState() => _MyPageState();
/// }
///
/// class _MyPageState extends State<MyPage> with ViewModelStateMixin<MyPage> {
///   CounterViewModel get viewModel => viewModelBinding.watch(counterSpec);
///
///   @override
///   Widget build(BuildContext context) {
///     return Text('Count: ${viewModel.count}');
///   }
/// }
/// ```
mixin ViewModelStateMixin<T extends StatefulWidget> on State<T>
    implements ViewModelBindingHost {
  @protected
  late final WidgetViewModelBinding viewModelBinding = WidgetViewModelBinding(
    refreshWidget: _rebuildState,
    debugOwner: kDebugMode ? '$runtimeType' : '',
  );

  /// (Deprecated) Use [viewModelBinding] instead.
  @Deprecated('Use viewModelBinding instead.')
  @protected
  WidgetViewModelBinding get vef => viewModelBinding;

  late final TickerModePauseProvider _tickerModePauseProvider =
      TickerModePauseProvider()..onShown = _catchUp;
  late final _appPauseProvider = AppPauseProvider();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _followTickerMode();
  }

  @override
  void activate() {
    super.activate();
    // A GlobalKey move can change the TickerMode ancestor. The notifier lookup
    // registers no dependency, so didChangeDependencies may not run.
    _followTickerMode();
  }

  void _followTickerMode() {
    // ignore: deprecated_member_use
    _tickerModePauseProvider.subscribe(TickerMode.getNotifier(context));
  }

  /// Runs while an ancestor builds, so this is the frame that shows the host.
  void _catchUp() {
    if (viewModelBinding.resumeInFrame(_tickerModePauseProvider)) {
      setState(() {});
    }
  }

  /// Whether updates are held back, because the app is hidden or [TickerMode]
  /// is off.
  ///
  /// A change of this value does not rebuild the host. Resuming does, if
  /// updates were missed.
  bool get isPaused => viewModelBinding.isPaused;

  @override
  void initState() {
    super.initState();
    viewModelBinding.init();
    viewModelBinding.addPauseProvider(_appPauseProvider);
    viewModelBinding.addPauseProvider(_tickerModePauseProvider);
  }

  @override
  void dispose() {
    viewModelBinding.dispose();
    _appPauseProvider.dispose();
    _tickerModePauseProvider.dispose();
    super.dispose();
  }

  void _rebuildState() {
    if (viewModelBinding.isDisposed || !mounted) return;
    scheduleRebuild(context, () => setState(() {}));
  }
}
