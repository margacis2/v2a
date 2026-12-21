import 'package:flutter/material.dart';

class NamedAccentTheme {
  final String id;
  final String name;
  final Color seedColor;

  const NamedAccentTheme({
    required this.id,
    required this.name,
    required this.seedColor,
  });
}

/// Calm, minimal Material 3 design tokens for V2A 1.4.0.
class V2ADesignTokens {
  V2ADesignTokens._();

  // Spacing scale (4 / 8 / 12 / 16 / 24)
  static const double s4 = 4.0;
  static const double s8 = 8.0;
  static const double s12 = 12.0;
  static const double s16 = 16.0;
  static const double s24 = 24.0;

  // Border radii (12 / 16 / 24)
  static const double radiusSm = 12.0;
  static const double radiusMd = 16.0;
  static const double radiusLg = 24.0;

  // Minimum accessible touch target
  static const double minTouchTarget = 48.0;

  // Subtle transition durations
  static const Duration motionFast = Duration(milliseconds: 180);
  static const Duration motionPage = Duration(milliseconds: 260);

  // 8 named Material 3 accent themes
  static const List<NamedAccentTheme> accentThemes = [
    NamedAccentTheme(id: 'ocean', name: 'Ocean', seedColor: Color(0xFF2563EB)),
    NamedAccentTheme(id: 'forest', name: 'Forest', seedColor: Color(0xFF16A34A)),
    NamedAccentTheme(id: 'sunset', name: 'Sunset', seedColor: Color(0xFFEA580C)),
    NamedAccentTheme(id: 'rose', name: 'Rose', seedColor: Color(0xFFE11D48)),
    NamedAccentTheme(id: 'violet', name: 'Violet', seedColor: Color(0xFF7C3AED)),
    NamedAccentTheme(id: 'slate', name: 'Slate', seedColor: Color(0xFF475569)),
    NamedAccentTheme(id: 'mint', name: 'Mint', seedColor: Color(0xFF0D9488)),
    NamedAccentTheme(id: 'amber', name: 'Amber', seedColor: Color(0xFFD97706)),
  ];

  static NamedAccentTheme findAccent(String? id) {
    if (id == null) return accentThemes.first;
    return accentThemes.firstWhere(
      (t) => t.id == id,
      orElse: () => accentThemes.first,
    );
  }
}
