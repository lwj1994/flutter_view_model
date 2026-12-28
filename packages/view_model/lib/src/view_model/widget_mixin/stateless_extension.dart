import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:view_model/src/view_model/pause_aware.dart';
import 'package:view_model/src/view_model/pause_provider.dart';
import 'package:view_model/src/view_model/view_model_binding.dart';
import 'package:view_model/src/view_model/widget_mixin/view_model_binding.dart';

/// Stateless integration for ViewModel access from widgets.
///
/// Provides a mixin and a custom Element that bridge ViewModel
/// changes to StatelessWidget rebuilds. Supports watching and
/// reading ViewModels with or without listening. Rebuilds pause while the app
/// is hidden or [TickerMode] is off, as they do for [ViewModelStateMixin].
///
/// > **Warning**: This mixin intercepts Element lifecycle and may conflict
/// > with other mixins. Prefer StatefulWidget with [ViewModelStateMixin].
///
/// > **Limitation**: Each widget instance can refer to only one Element at a
/// > time. A cached instance may leave the tree and return, which gives it a
/// > new Element and a new binding, but do not mount the same instance in
/// > multiple locations simultaneously. Ordinary parent rebuilds reuse the
/// > existing Element and its binding.
mixin ViewModelStatelessMixin on StatelessWidget
    implements ViewModelBindingHost {
  // The final holder lets replacement widgets adopt the mounted Element without
  // introducing mutable fields on the immutable Widget configuration.
  final _elementReference = _ViewModelElementReference();

  _StatelessViewModelElement get _viewModelElement =>
      _elementReference.element ??= _StatelessViewModelElement(this);

  /// Returns true if the widget is currently considered paused.
  ///
  /// This state is determined by the [PauseAwareController] and its registered
  /// [ViewModelBindingPauseProvider]s. When paused,
  /// ViewModel updates are suppressed.
  ///
  /// A change of this value does not rebuild the widget. Resuming does, if
  /// updates were missed.
  bool get isPaused => _viewModelElement._binding.isPaused;

  @protected
  WidgetViewModelBinding get viewModelBinding => _viewModelElement._binding;

  /// (Deprecated) Use [viewModelBinding] instead.
  @Deprecated('Use viewModelBinding instead.')
  @protected
  WidgetViewModelBinding get vef => viewModelBinding;

  /// Creates the custom Element that bridges ViewModel updates.
  ///
  /// The Element owns `WidgetViewModelBinding` and connects its refresh to
  /// `markNeedsBuild` for this widget.
  @override
  StatelessElement createElement() {
    // An Element mounts only once, so an instance that returns to the tree
    // needs a new one. Before the first mount, keep the Element whose binding
    // may already have been used.
    if (_elementReference.element?._hasMounted ?? false) {
      _elementReference.element = null;
    }
    return _viewModelElement;
  }

  @visibleForTesting
  String getViewModelBindingName() => _viewModelElement._binding.getName();
}

class _ViewModelElementReference {
  _StatelessViewModelElement? element;
}

/// Custom Element for `ViewModelStatelessMixin`.
/// Owns `WidgetViewModelBinding` and binds its rebuild callback to
/// `markNeedsBuild`. Manages attach and dispose with element
/// lifecycle.
class _StatelessViewModelElement extends StatelessElement {
  late final WidgetViewModelBinding _binding = WidgetViewModelBinding(
    refreshWidget: _rebuildState,
  );

  late final _appPauseProvider = AppPauseProvider();
  late final _tickerModePauseProvider = TickerModePauseProvider()
    ..onShown = _catchUp;
  bool _hasMounted = false;

  _StatelessViewModelElement(super.widget);

  /// Attaches the element and starts ViewModel listening.
  @override
  void mount(Element? parent, dynamic newSlot) {
    _hasMounted = true;
    super.mount(parent, newSlot);
    _binding.init();
    _binding.addPauseProvider(_appPauseProvider);
    _binding.addPauseProvider(_tickerModePauseProvider);
    _followTickerMode();
  }

  @override
  void activate() {
    super.activate();
    // A GlobalKey move can change the TickerMode ancestor.
    _followTickerMode();
  }

  void _followTickerMode() {
    // ignore: deprecated_member_use
    _tickerModePauseProvider.subscribe(TickerMode.getNotifier(this));
  }

  /// Runs while an ancestor builds, so this is the frame that shows the host.
  void _catchUp() {
    if (_binding.resumeInFrame(_tickerModePauseProvider)) markNeedsBuild();
  }

  @override
  Widget build() {
    // The widget's context-free accessors must refer to the Element building
    // it, including right after a parent rebuild supplied a new widget.
    (widget as ViewModelStatelessMixin)._elementReference.element = this;
    return super.build();
  }

  void _rebuildState() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      markNeedsBuild();
    } else {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          markNeedsBuild();
        }
      });
    }
  }

  /// Disposes ViewModel listeners when the element is removed.
  @override
  void unmount() {
    super.unmount();
    _binding.dispose();
    _appPauseProvider.dispose();
    _tickerModePauseProvider.dispose();
  }
}
