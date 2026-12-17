import 'package:flutter/material.dart';

import 'motion.dart';
import 'tokens.dart';

/// Typography helpers using locally bundled fonts (zero runtime network fetches).
/// Inter for body, InterTight for headings, JetBrainsMono for codes,
/// SourceSerif4 for question and note prose.
class PPType {
  /// Smallest text the app draws: below this, phone text is hard to read.
  static const double minSize = 11;

  static TextStyle display(
    BuildContext c, {
    double size = 32,
    FontWeight weight = FontWeight.w500,
    Color? color,
  }) {
    final cs = PPColors.of(c);
    return TextStyle(
      fontFamily: 'InterTight',
      fontSize: size,
      fontWeight: weight,
      letterSpacing: -0.02 * size,
      height: 1.12,
      color: color ?? cs.ink,
    );
  }

  static TextStyle body(
    BuildContext c, {
    double size = 15,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double height = 1.5,
    FontStyle fontStyle = FontStyle.normal,
  }) {
    final cs = PPColors.of(c);
    return TextStyle(
      fontFamily: 'Inter',
      fontSize: size < minSize ? minSize : size,
      fontWeight: weight,
      fontStyle: fontStyle,
      color: color ?? cs.ink,
      height: height,
    );
  }

  static TextStyle mono(
    BuildContext c, {
    double size = 12,
    Color? color,
    FontWeight weight = FontWeight.w500,
  }) {
    final cs = PPColors.of(c);
    return TextStyle(
      fontFamily: 'JetBrainsMono',
      fontFamilyFallback: const ['Inter'],
      fontSize: size < 10 ? 10 : size,
      fontWeight: weight,
      color: color ?? cs.muted,
    );
  }

  static TextStyle serif(
    BuildContext c, {
    double size = 18,
    Color? color,
    FontWeight weight = FontWeight.w400,
    FontStyle fontStyle = FontStyle.normal,
  }) {
    final cs = PPColors.of(c);
    return TextStyle(
      fontFamily: 'SourceSerif4',
      fontFamilyFallback: const ['Inter'],
      fontSize: size,
      height: 1.6,
      fontWeight: weight,
      fontStyle: fontStyle,
      color: color ?? cs.ink,
    );
  }
}

final Map<String, ThemeData> _themeCache = {};

ThemeData buildTheme(PPTheme theme, AccentOption accent) {
  final key = '${theme.name}:${accent.id}';
  final cached = _themeCache[key];
  if (cached != null) return cached;

  final c = PPColors.build(theme, accent);
  final base = c.dark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  final text = base.textTheme.apply(
    fontFamily: 'Inter',
    bodyColor: c.ink,
    displayColor: c.ink,
  );
  final scheme = ColorScheme(
    brightness: c.dark ? Brightness.dark : Brightness.light,
    primary: c.primary,
    onPrimary: c.onPrimary,
    secondary: c.accent,
    onSecondary: c.onAccent,
    error: c.bad,
    onError: c.dark ? c.bg : Colors.white,
    surface: c.bg,
    onSurface: c.ink,
    surfaceContainerHigh: c.paper,
    surfaceContainerHighest: c.surface2,
  );
  final built = base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    dividerColor: c.line,
    textTheme: text,
    extensions: [c],
    pageTransitionsTheme: PPMotion.pageTransitionsTheme,
    splashFactory: InkSparkle.splashFactory,
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 620),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.ink,
      contentTextStyle: TextStyle(fontFamily: 'Inter', color: c.bg),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.ink : Colors.transparent),
      checkColor: WidgetStatePropertyAll(c.bg),
      side: BorderSide(color: c.line2, width: 1.4),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? c.bg.withValues(alpha: 0.55) : c.bg),
      trackColor: WidgetStateProperty.resolveWith((s) {
        final baseCol = s.contains(WidgetState.selected) ? c.ink : c.line2;
        return s.contains(WidgetState.disabled) ? baseCol.withValues(alpha: 0.4) : baseCol;
      }),
    ),
  );
  _themeCache[key] = built;
  return built;
}

/// Standard text-field decoration (kept out of ThemeData for SDK compatibility).
InputDecoration ppInput(BuildContext context, {String? label, String? hint, Widget? prefix, Widget? suffix}) {
  final c = PPColors.of(context);
  OutlineInputBorder b(Color col, [double w = 1]) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: col, width: w));
  return InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: prefix,
    suffixIcon: suffix,
    filled: true,
    fillColor: c.paper,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    labelStyle: TextStyle(fontFamily: 'Inter', color: c.muted),
    hintStyle: TextStyle(fontFamily: 'Inter', color: c.muted),
    border: b(c.line2),
    enabledBorder: b(c.line2),
    focusedBorder: b(c.ink, 1.4),
  );
}
