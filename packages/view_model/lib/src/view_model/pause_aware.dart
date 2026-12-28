import 'dart:async';

import 'package:meta/meta.dart' show internal;
import 'package:view_model/src/log.dart';
import 'package:view_model/src/view_model/pause_provider.dart';
import 'package:view_model/src/view_model/config.dart';

/// A controller that manages pause/resume lifecycle for a ViewModel, based on a
/// collection of [ViewModelBindingPauseProvider]s.
///
/// This class is designed to be flexible and can work with any source of
/// lifecycle events, such as route navigation or application state changes. For
/// Flutter's default behavior, use the provided default providers. For custom
/// or mixed-stack environments, implement your own
/// [ViewModelBindingPauseProvider] and
/// pass them to the constructor.
class PauseAwareController {
  // A callback triggered when the view model should pause.
  final Function() onWidgetPause;

  // A callback triggered when the view model should resume.
  final Function() onWidgetResume;

  /// Creates a [PauseAwareController] with the given pause/resume callbacks.
  ///
  /// [providers] is a required list of [ViewModelBindingPauseProvider]s that
  /// determine the pause state. The default provider setup happens in
  /// `ViewModelStateMixin.initState()`.
  ///
  /// For custom lifecycle sources (e.g., mixed-stack environments), provide a
  /// list of your custom [ViewModelBindingPauseProvider] implementations.
  PauseAwareController({
    required this.onWidgetPause,
    required this.onWidgetResume,
    required List<ViewModelBindingPauseProvider> providers,
    List<ViewModelBindingPauseProvider>? disposableProviders,
  }) : _disposableProviders = disposableProviders ?? [] {
    _providers.addAll(providers);
    _setupSubscriptions();
  }

  bool _disposed = false;

  // A list of providers that determine the pause state.
  final List<ViewModelBindingPauseProvider> _providers = [];

  List<ViewModelBindingPauseProvider> get providers =>
      List.unmodifiable(_providers);

  // Providers that should be disposed when this controller is disposed.
  final List<ViewModelBindingPauseProvider> _disposableProviders;

  // Holds subscriptions to the pause state streams of the providers.
  final Map<ViewModelBindingPauseProvider, StreamSubscription<bool>>
      _subscriptions = {};

  // Combines all provider states to determine the final pause state.
  // Returns true if the view model is currently paused.
  bool get isPaused => _isPausedByProviders;

  // The current combined pause state from all providers.
  bool _isPausedByProviders = false;

  // Subscribes to all providers to listen for pause state changes.
  void _setupSubscriptions() {
    for (final provider in _providers) {
      _subscribeToProvider(provider);
    }
  }

  void _subscribeToProvider(ViewModelBindingPauseProvider provider) {
    if (_subscriptions.containsKey(provider)) return;
    // ignore: cancel_subscriptions
    final subscription = provider.onPauseStateChanged.listen(
      (shouldPause) {
        _handleProviderStateChange(provider, shouldPause);
      },
      onError: (Object e, StackTrace stack) {
        reportViewModelError(
            e, stack, ErrorType.pauseResume, 'PauseProvider stream error');
      },
    );
    _subscriptions[provider] = subscription;
  }

  void addProvider(ViewModelBindingPauseProvider provider) {
    if (_disposed || _providers.contains(provider)) return;
    _providers.add(provider);
    _subscribeToProvider(provider);
  }

  void removeProvider(ViewModelBindingPauseProvider provider) {
    if (_disposed) return;
    if (_providers.remove(provider)) {
      final subscription = _subscriptions.remove(provider);
      subscription?.cancel();
      _providerPauseStates.remove(provider);
      _reevaluatePauseState();
    }
  }

  /// Handles a pause state change signaled by a single provider.
  void _handleProviderStateChange(
    ViewModelBindingPauseProvider provider,
    bool shouldPause,
  ) {
    _providerPauseStates[provider] = shouldPause;
    _reevaluatePauseState();
  }

  /// Ends the pause of [provider] before its resume event arrives.
  @internal
  void resumeNow(ViewModelBindingPauseProvider provider) =>
      _handleProviderStateChange(provider, false);

  /// Tracks the individual pause state of each provider.
  final Map<ViewModelBindingPauseProvider, bool> _providerPauseStates = {};

  /// Re-evaluates the combined pause state from all providers.
  void _reevaluatePauseState() {
    if (_disposed) return;
    final newPauseState =
        _providerPauseStates.values.any((isPaused) => isPaused);
    if (_isPausedByProviders != newPauseState) {
      _isPausedByProviders = newPauseState;
      _updatePauseState();
    }
  }

  /// Updates the view model's pause/resume state and triggers callbacks.
  void _updatePauseState() {
    try {
      if (_isPausedByProviders) {
        onWidgetPause();
      } else {
        onWidgetResume();
      }
    } catch (e, stack) {
      reportViewModelError(e, stack, ErrorType.pauseResume,
          'PauseAwareController callback error');
    }
  }

  /// Disposes the controller and all its subscriptions.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subscriptions.values) {
      sub.cancel();
    }
    _subscriptions.clear();
    for (final provider in _disposableProviders) {
      try {
        provider.dispose();
      } catch (e, stack) {
        reportViewModelError(e, stack, ErrorType.dispose,
            'PauseAwareController provider dispose error');
      }
    }
    _providerPauseStates.clear();
  }
}
