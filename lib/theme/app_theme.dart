import 'package:flutter/material.dart';

import 'motion.dart';
import 'tokens.dart';

/// Typography helpers using locally bundled fonts (zero runtime network fetches).
/// Inter for body, InterTight for headings, JetBrainsMono for codes,
/// SourceSerif4 for question and note prose.
class PPType {
  /// Centralized font family tokens (all bundled locally under `assets/fonts/`).
  static const String fontSans = 'Inter';
  static const String fontDisplay = 'InterTight';
  static const String fontMono = 'JetBrainsMono';
  static const String fontSerif = 'SourceSerif4';
  static const List<String> fallbackSans = <String>[fontSans];

  /// Semantic typography scale tokens.
  static const double sizeCaption = 12;
  static const double sizeBody = 16;
  static const double sizeTitle = 20;
  static const double sizeHeadline = 28;
  static const double sizeDisplay = 34;

  /// The six text sizes, the same as on the website. Every other size asked for becomes the nearest of them;
  /// only big figures (a timer, a score) go above.
  static const List<double> steps = [sizeCaption, 14, sizeBody, sizeTitle, sizeHeadline, sizeDisplay];

  static double step(double size) => switch (size) {
        < 12.25 => 12,
        < 14.75 => 14,
        < 17.75 => 16,
        < 24.5 => 20,
        < 31 => 28,
        < 41 => 34,
        _ => size,
      };

  static TextStyle display(
    BuildContext c, {
    double size = sizeDisplay,
    FontWeight weight = FontWeight.w500,
    Color? color,
  }) {
    size = step(size);
    final cs = PPColors.of(c);
    if (size >= 18 && cs.titles != PPTitles.sans) {
      final mono = cs.titles == PPTitles.mono;
      return TextStyle(
        // 'casual' is Android's own handwritten face.
        fontFamily: mono ? fontMono : (cs.titles == PPTitles.serif ? fontSerif : 'casual'),
        fontFamilyFallback: const [fontDisplay],
        fontSize: mono ? size * .88 : size,
        fontWeight: cs.titles == PPTitles.chalk ? FontWeight.w400 : FontWeight.w600,
        letterSpacing: mono ? -.02 * size : 0,
        height: 1.16,
        color: color ?? cs.ink,
      );
    }
    return TextStyle(
      fontFamily: fontDisplay,
      fontSize: size,
      fontWeight: weight,
      letterSpacing: -0.02 * size,
      height: 1.12,
      color: color ?? cs.ink,
    );
  }

  static TextStyle body(
    BuildContext c, {
    double size = sizeBody,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double height = 1.5,
    FontStyle fontStyle = FontStyle.normal,
  }) {
    final cs = PPColors.of(c);
    return TextStyle(
      fontFamily: fontSans,
      fontSize: step(size),
      fontWeight: weight,
      fontStyle: fontStyle,
      letterSpacing: 0, // else the text takes over Android's wide spacing and no longer fits like on the website
      color: color ?? cs.ink,
      height: height,
    );
  }

  static TextStyle mono(
    BuildContext c, {
    double size = sizeCaption,
    Color? color,
    FontWeight weight = FontWeight.w500,
  }) {
    final cs = PPColors.of(c);
    return TextStyle(
      fontFamily: fontMono,
      fontFamilyFallback: fallbackSans,
      fontSize: step(size),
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
    double height = 1.6,
  }) {
    final cs = PPColors.of(c);
    return TextStyle(
      fontFamily: fontSerif,
      fontFamilyFallback: fallbackSans,
      fontSize: step(size),
      height: height,
      letterSpacing: 0,
      fontWeight: weight,
      fontStyle: fontStyle,
      color: color ?? cs.ink,
    );
  }
}

/// Centralized modal bottom-sheet design tokens and launcher.
/// Enforces consistent 24px top corners, 620px max width, and reduced-motion-aware
/// [PPMotion.sheetStyle] across every sheet in the app.
abstract final class PPSheet {
  static const double radius = 24.0;
  static const double maxWidth = 620.0;
  static const ShapeBorder shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
  );
  static const BoxConstraints constraints = BoxConstraints(maxWidth: maxWidth);

  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool isScrollControlled = true,
    bool showDragHandle = false,
    bool useSafeArea = true,
    Color? backgroundColor,
  }) {
    final c = PPColors.of(context);
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      useSafeArea: useSafeArea,
      showDragHandle: showDragHandle,
      backgroundColor: backgroundColor ?? c.bg,
      shape: shape,
      constraints: constraints,
      sheetAnimationStyle: PPMotion.sheetStyle(context),
      builder: builder,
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
  final inter = base.textTheme.apply(
    fontFamily: 'Inter',
    bodyColor: c.ink,
    displayColor: c.ink,
  );
  // Android's wide spacing makes every line longer than on the website
  final text = inter.copyWith(
    bodyLarge: inter.bodyLarge?.copyWith(letterSpacing: 0),
    bodyMedium: inter.bodyMedium?.copyWith(letterSpacing: 0),
    bodySmall: inter.bodySmall?.copyWith(letterSpacing: 0),
    titleMedium: inter.titleMedium?.copyWith(letterSpacing: 0),
    titleSmall: inter.titleSmall?.copyWith(letterSpacing: 0),
    labelLarge: inter.labelLarge?.copyWith(letterSpacing: 0),
    labelMedium: inter.labelMedium?.copyWith(letterSpacing: 0),
    labelSmall: inter.labelSmall?.copyWith(letterSpacing: 0),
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
      constraints: PPSheet.constraints,
      shape: PPSheet.shape,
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
      OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: col, width: w));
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
