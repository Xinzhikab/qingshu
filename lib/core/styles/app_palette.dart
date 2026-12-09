import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The palette behind the calm friendly-flat redesign.
///
/// A warm-neutral canvas with a gentle surface ladder carries the app; depth
/// comes from hairline borders and soft shadows, not colour. A single vivid
/// [accent] (a fresh leaf-green by default, nodding to the nutrition brand) is
/// the only loud colour and is user-overridable via the accent picker / Material
/// You. The macro trio (carbs amber, fat coral, protein teal) stays fixed so the
/// dashboard always reads the same, whatever accent is chosen.
class AppPalette {
  final Brightness brightness;
  final Color canvas; // scaffold background
  final Color surface; // cards / sheets
  final Color surfaceMuted; // secondary fills, track backgrounds
  final Color border; // hairline outline
  final Color shadow; // soft shadow colour
  final Color accent; // the one vivid colour (overridable)
  final Color onAccent;
  final Color carbsColor;
  final Color fatColor;
  final Color proteinColor;
  final Color textStrong;
  final Color textMuted;

  const AppPalette({
    required this.brightness,
    required this.canvas,
    required this.surface,
    required this.surfaceMuted,
    required this.border,
    required this.shadow,
    required this.accent,
    required this.onAccent,
    required this.carbsColor,
    required this.fatColor,
    required this.proteinColor,
    required this.textStrong,
    required this.textMuted,
  });

  Color get carbs => carbsColor;
  Color get fat => fatColor;
  Color get protein => proteinColor;

  static const light = AppPalette(
    brightness: Brightness.light,
    canvas: Color(0xFFF5F7F6),
    surface: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFE9EFEE),
    border: Color(0xFFDBE3E2),
    shadow: Color(0x12151919),
    accent: Color(0xFF1F6F6B),
    onAccent: Color(0xFFFFFFFF),
    carbsColor: Color(0xFF3E84BD),
    fatColor: Color(0xFFD69F2F),
    proteinColor: Color(0xFFD96B52),
    textStrong: Color(0xFF151919),
    textMuted: Color(0xFF56605F),
  );

  static const dark = AppPalette(
    brightness: Brightness.dark,
    canvas: Color(0xFF111414),
    surface: Color(0xFF191E1E),
    surfaceMuted: Color(0xFF242B2B),
    border: Color(0xFF2C3434),
    shadow: Color(0x33000000),
    accent: Color(0xFF68CFC8),
    onAccent: Color(0xFF032927),
    carbsColor: Color(0xFF7EBCEB),
    fatColor: Color(0xFFEEC468),
    proteinColor: Color(0xFFF0967E),
    textStrong: Color(0xFFE7ECEB),
    textMuted: Color(0xFF939E9D),
  );

  /// Returns a copy with the accent swapped for [newAccent] (accent picker or a
  /// harmonized Material You primary). The neutral canvas, surfaces and macro
  /// colours are untouched, so only the one vivid role follows the user.
  /// The text colour on the accent comes from [readableOn].
  AppPalette withAccent(Color newAccent) {
    final onNew = readableOn(newAccent);
    return AppPalette(
      brightness: brightness,
      canvas: canvas,
      surface: surface,
      surfaceMuted: surfaceMuted,
      border: border,
      shadow: shadow,
      accent: newAccent,
      onAccent: onNew,
      carbsColor: carbsColor,
      fatColor: fatColor,
      proteinColor: proteinColor,
      textStrong: textStrong,
      textMuted: textMuted,
    );
  }

  /// Harmonizes [seed] for the active [brightness] before applying it via
  /// [withAccent], so picked colours stay refined on light glass cards and
  /// crisp/luminous on dark glass cards without washing out or looking muddy.
  AppPalette withHarmonizedAccent(Color seed) {
    final hsl = HSLColor.fromColor(seed);
    final harmonized = brightness == Brightness.light
        ? hsl
              .withSaturation(hsl.saturation.clamp(0.36, 0.80))
              .withLightness(hsl.lightness.clamp(0.30, 0.46))
              .toColor()
        : hsl
              .withSaturation(hsl.saturation.clamp(0.42, 0.82))
              .withLightness(hsl.lightness.clamp(0.60, 0.76))
              .toColor();
    return withAccent(harmonized);
  }

  /// The text or icon colour for content drawn on [background]: whichever of
  /// white or the warm dark ink gives the higher WCAG contrast ratio. When
  /// neither reaches AA (4.5:1), as on red, teal, blue and pink, pure black
  /// replaces the ink: white or black always reaches at least 4.58:1.
  static Color readableOn(Color background) {
    const darkInk = Color(0xFF20201C);
    const black = Color(0xFF000000);
    final white = _contrastRatio(Colors.white, background);
    final ink = _contrastRatio(darkInk, background);
    if (math.max(white, ink) >= 4.5) {
      return white >= ink ? Colors.white : darkInk;
    }
    return white >= _contrastRatio(black, background) ? Colors.white : black;
  }

  /// WCAG 2.x contrast ratio between two opaque colours.
  static double _contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
  }

  ColorScheme get colorScheme => ColorScheme(
        brightness: brightness,
        primary: accent,
        onPrimary: onAccent,
        primaryContainer: accent,
        onPrimaryContainer: onAccent,
        secondary: proteinColor,
        onSecondary: onAccent,
        secondaryContainer: surfaceMuted,
        onSecondaryContainer: textStrong,
        tertiary: carbsColor,
        onTertiary: onAccent,
        tertiaryContainer: surfaceMuted,
        onTertiaryContainer: textStrong,
        error: brightness == Brightness.light ? const Color(0xFFC4453A) : const Color(0xFFFFB4AB),
        onError: brightness == Brightness.light ? Colors.white : const Color(0xFF690005),
        surface: surface,
        onSurface: textStrong,
        surfaceContainerLowest: canvas,
        surfaceContainerLow: canvas,
        surfaceContainer: surfaceMuted,
        surfaceContainerHigh: surfaceMuted,
        surfaceContainerHighest: surfaceMuted,
        onSurfaceVariant: textMuted,
        outline: border,
        outlineVariant: border,
        surfaceTint: Colors.transparent,
        shadow: shadow,
      );
}
