import 'package:flutter/foundation.dart';
import 'package:una/una.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeController extends ChangeNotifier {
  ThemeController();

  static const _key = 'theme_mode';

  /// The system's appearance until the user picks otherwise in the menu. A
  /// choice they made is stored and wins. The side panel is dark whatever
  /// this says (`buildPanelTheme`).
  static const defaultMode = UnaThemeMode.system;

  UnaThemeMode _mode = defaultMode;
  UnaThemeMode get mode => _mode;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    _mode = switch (raw) {
      'light' => UnaThemeMode.light,
      'dark' => UnaThemeMode.dark,
      'system' => UnaThemeMode.system,
      _ => defaultMode,
    };
    notifyListeners();
  }

  Future<void> cycle() async {
    final next = switch (_mode) {
      UnaThemeMode.light => UnaThemeMode.dark,
      UnaThemeMode.dark => UnaThemeMode.system,
      UnaThemeMode.system => UnaThemeMode.light,
    };
    await setMode(next);
  }

  Future<void> setMode(UnaThemeMode mode) async {
    if (_mode == mode) return;
    _mode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      switch (_mode) {
        UnaThemeMode.light => 'light',
        UnaThemeMode.dark => 'dark',
        UnaThemeMode.system => 'system',
      },
    );
  }

  String get label => switch (_mode) {
        UnaThemeMode.light => 'Light',
        UnaThemeMode.dark => 'Dark',
        UnaThemeMode.system => 'System',
      };
}
