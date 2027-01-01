import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../../core/storage/hive_boxes.dart';

/// Persists and manages the active [ThemeMode] (`light`, `dark`, `system`)
/// backed synchronously by [HiveBoxes.preferences].
///
/// New installations with no saved preference default to [ThemeMode.light].
/// Existing saved preferences (`light`, `dark`, `system`) are always preserved.
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    return readStoredThemeMode();
  }

  static ThemeMode readStoredThemeMode() {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.preferences)) {
        return ThemeMode.light;
      }
      final raw = Hive.box<dynamic>(HiveBoxes.preferences).get(
        PreferenceKeys.themeMode,
      );
      return parseThemeMode(raw);
    } catch (_) {
      return ThemeMode.light;
    }
  }

  static ThemeMode parseThemeMode(Object? raw) {
    if (raw is! String) return ThemeMode.light;
    switch (raw.trim().toLowerCase()) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
        return ThemeMode.system;
      default:
        return ThemeMode.light;
    }
  }

  static String serializeThemeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (state == mode) return;
    state = mode;
    try {
      if (Hive.isBoxOpen(HiveBoxes.preferences)) {
        await Hive.box<dynamic>(HiveBoxes.preferences).put(
          PreferenceKeys.themeMode,
          serializeThemeMode(mode),
        );
      }
    } catch (_) {
      // Preserve in-memory theme state even if storage write fails.
    }
  }
}

final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);
