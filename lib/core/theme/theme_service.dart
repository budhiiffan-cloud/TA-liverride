import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.system);

class ThemeService {
  static const _themeModeKey = 'theme_mode';

  static Future<void> loadTheme() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      themeNotifier.value = _fromStorage(preferences.getString(_themeModeKey));
    } catch (_) {
      themeNotifier.value = ThemeMode.system;
    }
  }

  static Future<void> setTheme(ThemeMode mode) async {
    themeNotifier.value = mode;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_themeModeKey, _toStorage(mode));
  }

  static ThemeMode _fromStorage(String? value) => switch (value) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  static String _toStorage(ThemeMode mode) => switch (mode) {
    ThemeMode.light => 'light',
    ThemeMode.dark => 'dark',
    ThemeMode.system => 'system',
  };
}
