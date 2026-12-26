import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The metronome's own settings, kept on this device.
class MetronomePreferences {
  static const _settingsKey = 'metronome.last_manual_settings';
  static SharedPreferences? _store;

  /// Called once at start-up, so the metronome can read its settings at once.
  /// Without it nothing is read or saved.
  static Future<void> open() async {
    try {
      _store = await SharedPreferences.getInstance();
    } catch (error) {
      debugPrint('Metronome settings are not available: $error');
    }
  }

  /// Empty when nothing was saved or the text is damaged.
  Map<String, dynamic> loadManualSettings() {
    try {
      final value = _store?.getString(_settingsKey);
      if (value == null) return {};
      return Map<String, dynamic>.from(jsonDecode(value) as Map);
    } catch (error) {
      debugPrint('Unable to read metronome settings: $error');
      return {};
    }
  }

  /// Saves [changes]; settings that are not in it keep their saved value.
  Future<void> saveManualSettings(Map<String, dynamic> changes) async {
    await _store?.setString(
      _settingsKey,
      jsonEncode({...loadManualSettings(), ...changes}),
    );
  }
}
