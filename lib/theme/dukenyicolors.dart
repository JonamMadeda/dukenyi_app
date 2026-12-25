import 'package:material_ui/material_ui.dart';

abstract final class DukenyiColors {
  static const primary = Color(0xFF5C3A21);
  static const primaryDark = Color(0xFF3E2716);
  // Dark amber (was #D97706, only ~3:1 on the cream surfaces it is used
  // as text on). #B45309 keeps the same hue at ~4.7:1+ on surface/white
  // and ~5:1 under white icons/text.
  static const accent = Color(0xFFB45309);
  static const background = Color(0xFFFFFFFF);
  static const surface = Color(0xFFFAF7F4);
  static const border = Color(0xFFE6DDD5);
  static const textPrimary = Color(0xFF1F1915);
  static const textSecondary = Color(0xFF6E6259);
  static const success = Color(0xFF2E7D32);
  static const error = Color(0xFFB91C1C);
}
