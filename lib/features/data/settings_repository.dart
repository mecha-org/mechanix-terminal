import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mechanix_terminal/core/utils/app_logger.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:path_provider_linux/path_provider_linux.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsRepository {
  static const _settingsKey = 'settings';

  final SharedPreferencesWithCache _preferences;

  SettingsRepository._(this._preferences);

  static Future<SettingsRepository> create({
    @visibleForTesting PathProviderLinux? pathProvider,
  }) async {
    try {
      return SettingsRepository._(await _openPreferences());
    } on FormatException catch (e) {
      // shared_preferences overwrites its file in place, so a power loss while saving can
      // leave invalid JSON. It then fails on every read and save until the file is moved.
      AppLogger.e('Settings file is damaged, using defaults: $e');
      await _moveDamagedFile(pathProvider ?? PathProviderLinux());
      return SettingsRepository._(await _openPreferences());
    }
  }

  static Future<SharedPreferencesWithCache> _openPreferences() =>
      SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: {_settingsKey},
        ),
      );

  static Future<void> _moveDamagedFile(PathProviderLinux pathProvider) async {
    final directory = await pathProvider.getApplicationSupportPath();
    final file = File('$directory/shared_preferences.json');
    await file.rename('${file.path}.damaged');
  }

  AppSettings getSettings() {
    try {
      final text = _preferences.getString(_settingsKey);
      if (text == null) return AppSettings();
      return AppSettings.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } catch (e) {
      AppLogger.e('Unable to load settings, using defaults: $e');
      return AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    try {
      await _preferences.setString(_settingsKey, jsonEncode(settings.toJson()));
    } catch (e, stackTrace) {
      AppLogger.e('Unable to save settings: $e');
      AppLogger.e(stackTrace.toString());
    }
  }
}
