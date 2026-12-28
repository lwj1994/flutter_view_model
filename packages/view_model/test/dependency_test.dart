// @author luwenjie on 2025/1/16 10:00:00

/// Tests for ViewModels that use other ViewModels inside a widget tree.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:view_model/view_model.dart';

final _authSpec = ViewModelSpec<AuthViewModel>(
  key: 'auth',
  builder: AuthViewModel.new,
);
final _settingsSpec = ViewModelSpec<SettingsViewModel>(
  key: 'settings',
  builder: SettingsViewModel.new,
);
final _profileSpec = ViewModelSpec<UserProfileViewModel>(
  key: 'profile',
  builder: UserProfileViewModel.new,
);
final _dashboardSpec = ViewModelSpec<DashboardViewModel>(
  builder: DashboardViewModel.new,
);

/// Test ViewModel for authentication functionality
class AuthViewModel with ViewModel {
  String? _currentUser;

  bool get isAuthenticated => _currentUser != null;

  String get currentUser => _currentUser ?? 'Guest';

  void login(String username) {
    _currentUser = username;
    notifyListeners();
  }
}

/// Test ViewModel for settings functionality
class SettingsViewModel with ViewModel {
  String _theme = 'light';

  String get theme => _theme;

  void setTheme(String newTheme) {
    _theme = newTheme;
    notifyListeners();
  }
}

/// Test ViewModel that reads its dependency
class UserProfileViewModel with ViewModel {
  AuthViewModel get _auth => viewModelBinding.read(_authSpec);

  String _data = 'No profile data';

  String get summary => '${_auth.currentUser}: $_data';

  void updateProfile(String data) {
    if (!_auth.isAuthenticated) return;
    _data = data;
    notifyListeners();
  }
}

/// Test ViewModel that watches multiple other ViewModels
class DashboardViewModel with ViewModel {
  AuthViewModel get _auth => viewModelBinding.watch(_authSpec);
  SettingsViewModel get _settings => viewModelBinding.watch(_settingsSpec);

  String get welcomeMessage =>
      'Welcome ${_auth.currentUser}! Theme: ${_settings.theme}';
}

void main() {
  late ViewModelBinding binding;

  AuthViewModel auth() => binding.read(_authSpec);

  setUp(() {
    ViewModel.reset();
    binding = ViewModelBinding();
  });

  tearDown(() => binding.dispose());

  group('ViewModel Dependency Access Tests', () {
    testWidgets('should read dependency successfully through widget context',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(home: TestDependencyWidget()));
      expect(find.text('Guest: No profile data'), findsOneWidget);
      final profile = binding.read(_profileSpec);

      profile.updateProfile('Ignored for guests');
      auth().login('Alice');
      await tester.pump();

      // read does not listen to the dependency.
      expect(find.text('Guest: No profile data'), findsOneWidget);

      profile.updateProfile('Writes Dart');
      await tester.pump();

      expect(find.text('Alice: Writes Dart'), findsOneWidget);
    });

    test('should throw error when no cached dependency exists', () {
      final settings = binding.read(_settingsSpec);

      expect(
        // ignore: invalid_use_of_protected_member
        () => settings.viewModelBinding.readCached<AuthViewModel>(),
        throwsA(isA<ViewModelError>().having(
          (error) => error.toString(),
          'toString',
          contains('no AuthViewModel instance found'),
        )),
      );
    });
  });

  group('Widget Dependency Binding Tests', () {
    testWidgets('should handle multiple dependent ViewModels correctly',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: TestMultipleDependencyWidget()),
      );
      expect(find.text('Welcome Guest! Theme: light'), findsOneWidget);

      auth().login('Alice');
      await tester.pump();
      expect(find.text('Welcome Alice! Theme: light'), findsOneWidget);

      binding.read(_settingsSpec).setTheme('dark');
      await tester.pump();
      expect(find.text('Welcome Alice! Theme: dark'), findsOneWidget);
    });
  });

  group('Integration Tests', () {
    testWidgets('should work end-to-end with real ViewModels through widgets',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Column(children: [
            TestDependencyWidget(),
            TestMultipleDependencyWidget(),
          ]),
        ),
      );
      final shared = auth();
      shared.login('Alice');
      binding.read(_profileSpec).updateProfile('Writes Dart');
      await tester.pump();

      expect(find.text('Alice: Writes Dart'), findsOneWidget);
      expect(find.text('Welcome Alice! Theme: light'), findsOneWidget);

      // The page keeps the shared dependency until it is gone.
      binding.dispose();
      expect(shared.isDisposed, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(shared.isDisposed, isTrue);
    });
  });
}

// Test widgets for dependency binding tests
class TestDependencyWidget extends StatefulWidget {
  const TestDependencyWidget({super.key});

  @override
  State<TestDependencyWidget> createState() => _TestDependencyWidgetState();
}

class _TestDependencyWidgetState extends State<TestDependencyWidget>
    with ViewModelStateMixin {
  UserProfileViewModel get _profile => viewModelBinding.watch(_profileSpec);

  @override
  Widget build(BuildContext context) => Text(_profile.summary);
}

class TestMultipleDependencyWidget extends StatefulWidget {
  const TestMultipleDependencyWidget({super.key});

  @override
  State<TestMultipleDependencyWidget> createState() =>
      _TestMultipleDependencyWidgetState();
}

class _TestMultipleDependencyWidgetState
    extends State<TestMultipleDependencyWidget> with ViewModelStateMixin {
  DashboardViewModel get _dashboard => viewModelBinding.watch(_dashboardSpec);

  @override
  Widget build(BuildContext context) => Text(_dashboard.welcomeMessage);
}
