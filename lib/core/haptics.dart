import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum HapticStrength {
  light('Light'),
  medium('Medium'),
  strong('Strong');

  final String label;
  const HapticStrength(this.label);
}

/// Centralized haptic feedback controller for V2A 1.4.0.
/// Respects global on/off toggle and Light / Medium / Strong intensity.
class AppHaptics {
  AppHaptics._();

  static const String _keyEnabled = 'v2a_haptics_enabled';
  static const String _keyStrength = 'v2a_haptics_strength';

  static bool _enabled = true;
  static HapticStrength _strength = HapticStrength.medium;

  static bool get enabled => _enabled;
  static HapticStrength get strength => _strength;

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(_keyEnabled) ?? true;
      final s = prefs.getString(_keyStrength);
      if (s != null) {
        _strength = HapticStrength.values.firstWhere(
          (e) => e.name == s,
          orElse: () => HapticStrength.medium,
        );
      }
    } catch (_) {}
  }

  static Future<void> setEnabled(bool value) async {
    _enabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyEnabled, value);
    } catch (_) {}
  }

  static Future<void> setStrength(HapticStrength value) async {
    _strength = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyStrength, value.name);
    } catch (_) {}
  }

  static Future<void> tap() async {
    if (!_enabled) return;
    switch (_strength) {
      case HapticStrength.light:
        await HapticFeedback.selectionClick();
      case HapticStrength.medium:
        await HapticFeedback.lightImpact();
      case HapticStrength.strong:
        await HapticFeedback.mediumImpact();
    }
  }

  static Future<void> primary() async {
    if (!_enabled) return;
    switch (_strength) {
      case HapticStrength.light:
        await HapticFeedback.lightImpact();
      case HapticStrength.medium:
        await HapticFeedback.mediumImpact();
      case HapticStrength.strong:
        await HapticFeedback.heavyImpact();
    }
  }

  static Future<void> success() async {
    if (!_enabled) return;
    await HapticFeedback.heavyImpact();
  }

  static Future<void> error() async {
    if (!_enabled) return;
    await HapticFeedback.vibrate();
  }

  static Future<void> playTestSequence() async {
    await tap();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    await primary();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    await success();
    await Future<void>.delayed(const Duration(milliseconds: 180));
    await error();
  }
}
