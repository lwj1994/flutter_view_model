import 'package:view_model/src/view_model/view_model_binding.dart';

/// A specialized ViewModelBinding implementation for Flutter Widgets.
///
/// This class extends the base [ViewModelBinding]
/// functionality to integrate with
/// Flutter's widget lifecycle. It bridges ViewModel state changes to widget
/// rebuilds by calling the provided [refreshWidget] callback.
///
/// The [WidgetViewModelBinding] is used internally by [ViewModelStateMixin] and
/// [ViewModelStatelessMixin] to manage ViewModel lifecycles within widgets.
///
/// Key responsibilities:
/// - Triggers widget rebuilds when ViewModels notify changes via [onUpdate]
/// - Handles pause/resume lifecycle inherited from [ViewModelBinding]
/// - Manages ViewModel disposal when the widget is disposed
///
/// Example usage (typically handled internally by mixins):
/// ```dart
/// final binding = WidgetViewModelBinding(
///   refreshWidget: () => setState(() {}),
/// );
/// ```
class WidgetViewModelBinding with ViewModelBinding {
  /// Callback function to trigger widget rebuild.
  ///
  /// This is typically a reference to the widget's `setState` method or
  /// equivalent rebuild mechanism.
  final Function() refreshWidget;

  /// The class of the State or widget that owns this binding, in debug mode.
  ///
  /// The stack that creates the binding often has only frames of Flutter.
  final String debugOwner;

  WidgetViewModelBinding({
    required this.refreshWidget,
    this.debugOwner = '',
  });

  @override
  String getName() {
    final name = super.getName();
    return name.contains(debugOwner) ? name : '$debugOwner#$name';
  }

  @override
  void onUpdate() {
    super.onUpdate();
    refreshWidget();
  }
}
