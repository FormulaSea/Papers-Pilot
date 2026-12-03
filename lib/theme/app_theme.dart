import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'tokens.dart';

/// Typography helpers. Inter for text, Inter Tight for headings,
/// JetBrains Mono for codes, Source Serif 4 for question and note text.
class PPType {
  static TextStyle display(BuildContext c, {double size = 32, FontWeight weight = FontWeight.w500, Color? color}) {
    final cs = PPColors.of(c);
    return GoogleFonts.getFont('Inter Tight',
        fontSize: size, fontWeight: weight, letterSpacing: -0.02 * size, height: 1.12, color: color ?? cs.ink);
  }

  static TextStyle body(BuildContext c, {double size = 15, FontWeight weight = FontWeight.w400, Color? color, double height = 1.5}) {
    final cs = PPColors.of(c);
    return GoogleFonts.getFont('Inter', fontSize: size, fontWeight: weight, color: color ?? cs.ink, height: height);
  }

  static TextStyle mono(BuildContext c, {double size = 12, Color? color, FontWeight weight = FontWeight.w500}) {
    final cs = PPColors.of(c);
    return GoogleFonts.getFont('JetBrains Mono', fontSize: size, fontWeight: weight, color: color ?? cs.muted);
  }

  static TextStyle serif(BuildContext c, {double size = 18, Color? color, FontWeight weight = FontWeight.w400}) {
    final cs = PPColors.of(c);
    return GoogleFonts.getFont('Source Serif 4', fontSize: size, height: 1.6, fontWeight: weight, color: color ?? cs.ink);
  }
}

ThemeData buildTheme(PPTheme theme, AccentOption accent) {
  final c = PPColors.build(theme, accent);
  final base = c.dark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
  final text = GoogleFonts.interTextTheme(base.textTheme).apply(bodyColor: c.ink, displayColor: c.ink);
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
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    dividerColor: c.line,
    textTheme: text,
    extensions: [c],
    splashFactory: InkSparkle.splashFactory,
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.ink,
      contentTextStyle: TextStyle(color: c.bg),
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
      thumbColor: WidgetStatePropertyAll(c.bg),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.ink : c.line2),
    ),
  );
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
    labelStyle: TextStyle(color: c.muted),
    hintStyle: TextStyle(color: c.muted),
    border: b(c.line2),
    enabledBorder: b(c.line2),
    focusedBorder: b(c.ink, 1.4),
  );
}
