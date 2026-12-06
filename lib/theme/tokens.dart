import 'package:flutter/material.dart';

/// The four PaperPilot themes, matching the website.
enum PPTheme { light, ivory, midnight, plum }

PPTheme ppThemeFromName(String? s) {
  switch (s) {
    case 'ivory':
      return PPTheme.ivory;
    case 'midnight':
    case 'dark':
      return PPTheme.midnight;
    case 'plum':
      return PPTheme.plum;
    default:
      return PPTheme.light;
  }
}

String ppThemeName(PPTheme t) => t.name;

/// One accent option. [id] matches the website's stored value.
class AccentOption {
  final String id;
  final String label;
  final Color color;
  const AccentOption(this.id, this.label, this.color);
}

/// Accent colours tuned per theme (all pass 4.5:1 against the theme background).
const Map<PPTheme, List<AccentOption>> kAccents = {
  PPTheme.light: [
    AccentOption('clay', 'Clay', Color(0xFFC4410C)),
    AccentOption('crimson', 'Crimson', Color(0xFFB4233C)),
    AccentOption('blue', 'Blue', Color(0xFF2456C7)),
    AccentOption('violet', 'Violet', Color(0xFF6B3FC2)),
    AccentOption('teal', 'Teal', Color(0xFF0E7480)),
    AccentOption('amber', 'Amber', Color(0xFF8A5A00)),
  ],
  PPTheme.ivory: [
    AccentOption('clay', 'Clay', Color(0xFFB4471B)),
    AccentOption('crimson', 'Crimson', Color(0xFFA3263A)),
    AccentOption('blue', 'Blue', Color(0xFF245BB8)),
    AccentOption('violet', 'Violet', Color(0xFF663DB0)),
    AccentOption('teal', 'Teal', Color(0xFF0B6B75)),
    AccentOption('amber', 'Amber', Color(0xFF7E5300)),
  ],
  PPTheme.midnight: [
    AccentOption('clay', 'Ember', Color(0xFFF0894A)),
    AccentOption('crimson', 'Rose', Color(0xFFFF8FA3)),
    AccentOption('blue', 'Sky', Color(0xFF7FA8FF)),
    AccentOption('violet', 'Lilac', Color(0xFFB9A0FF)),
    AccentOption('teal', 'Mint', Color(0xFF4CC9C0)),
    AccentOption('amber', 'Gold', Color(0xFFE8C25A)),
  ],
  PPTheme.plum: [
    AccentOption('clay', 'Apricot', Color(0xFFF4A27A)),
    AccentOption('crimson', 'Rose', Color(0xFFFF8FB0)),
    AccentOption('blue', 'Sky', Color(0xFF8DB0FF)),
    AccentOption('violet', 'Orchid', Color(0xFFD7A6FF)),
    AccentOption('teal', 'Mint', Color(0xFF5FD0C0)),
    AccentOption('amber', 'Gold', Color(0xFFEBC866)),
  ],
};

AccentOption accentFor(PPTheme theme, String? id) {
  final list = kAccents[theme]!;
  for (final a in list) {
    if (a.id == id) return a;
  }
  return list.first;
}

/// Colour tokens for one theme + accent. Read with `PPColors.of(context)`.
@immutable
class PPColors extends ThemeExtension<PPColors> {
  final Color bg, surface2, paper, line, line2, ink, ink2, muted, sl;
  final Color primary, onPrimary, ok, okSoft, warn, warnSoft, bad, badSoft;
  final Color accent, accentSoft, onAccent, brandFold, brandPlane;
  final bool dark;

  const PPColors({
    required this.bg,
    required this.surface2,
    required this.paper,
    required this.line,
    required this.line2,
    required this.ink,
    required this.ink2,
    required this.muted,
    required this.sl,
    required this.primary,
    required this.onPrimary,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.bad,
    required this.badSoft,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.brandFold,
    required this.brandPlane,
    required this.dark,
  });

  static PPColors of(BuildContext context) => Theme.of(context).extension<PPColors>()!;

  factory PPColors.build(PPTheme theme, AccentOption accent) {
    switch (theme) {
      case PPTheme.ivory:
        return PPColors(
          bg: const Color(0xFFF3EDE1),
          surface2: const Color(0xFFE9E1D1),
          paper: const Color(0xFFFCF9F2),
          line: const Color(0xFFE1D8C6),
          line2: const Color(0xFFCDC2AD),
          ink: const Color(0xFF1E1A15),
          ink2: const Color(0xFF3A342B),
          muted: const Color(0xFF655C4E),
          sl: const Color(0xFF5A5245),
          primary: const Color(0xFF1E1A15),
          onPrimary: const Color(0xFFF3EDE1),
          ok: const Color(0xFF2F6E3F),
          okSoft: const Color(0xFFE3EBDA),
          warn: const Color(0xFF93530A),
          warnSoft: const Color(0xFFF2E3C8),
          bad: const Color(0xFFA6301F),
          badSoft: const Color(0xFFF2DED6),
          accent: accent.color,
          accentSoft: Color.alphaBlend(accent.color.withValues(alpha: 0.14), const Color(0xFFF3EDE1)),
          onAccent: Colors.white,
          brandFold: const Color(0xFFE9935C),
          brandPlane: const Color(0xFFF3EDE1),
          dark: false,
        );
      case PPTheme.midnight:
        return PPColors(
          bg: const Color(0xFF111110),
          surface2: const Color(0xFF1D1C1A),
          paper: const Color(0xFF191917),
          line: const Color(0xFF2A2926),
          line2: const Color(0xFF3B3934),
          ink: const Color(0xFFF1EEE8),
          ink2: const Color(0xFFD5D1C8),
          muted: const Color(0xFFA19C92),
          sl: const Color(0xFFBDB7AC),
          primary: const Color(0xFFF1EEE8),
          onPrimary: const Color(0xFF111110),
          ok: const Color(0xFF6FCB91),
          okSoft: const Color(0xFF17291E),
          warn: const Color(0xFFE7B24E),
          warnSoft: const Color(0xFF2D2413),
          bad: const Color(0xFFF28A7E),
          badSoft: const Color(0xFF321B18),
          accent: accent.color,
          accentSoft: Color.alphaBlend(accent.color.withValues(alpha: 0.16), const Color(0xFF111110)),
          onAccent: const Color(0xFF111110),
          brandFold: const Color(0xFFC4410C),
          brandPlane: const Color(0xFF111110),
          dark: true,
        );
      case PPTheme.plum:
        return PPColors(
          bg: const Color(0xFF1A1120),
          surface2: const Color(0xFF2A1D33),
          paper: const Color(0xFF221729),
          line: const Color(0xFF37283F),
          line2: const Color(0xFF4D3959),
          ink: const Color(0xFFF3ECF4),
          ink2: const Color(0xFFDACDDC),
          muted: const Color(0xFFAC98B1),
          sl: const Color(0xFFC6B6CA),
          primary: const Color(0xFFF3ECF4),
          onPrimary: const Color(0xFF1A1120),
          ok: const Color(0xFF74CFA0),
          okSoft: const Color(0xFF1A2C25),
          warn: const Color(0xFFE9B656),
          warnSoft: const Color(0xFF33291A),
          bad: const Color(0xFFF58C8C),
          badSoft: const Color(0xFF3B1D27),
          accent: accent.color,
          accentSoft: Color.alphaBlend(accent.color.withValues(alpha: 0.16), const Color(0xFF1A1120)),
          onAccent: const Color(0xFF1A1120),
          brandFold: const Color(0xFFC4410C),
          brandPlane: const Color(0xFF1A1120),
          dark: true,
        );
      case PPTheme.light:
        return PPColors(
          bg: const Color(0xFFFAF9F7),
          surface2: const Color(0xFFF0EEE9),
          paper: const Color(0xFFFFFFFF),
          line: const Color(0xFFE7E4DD),
          line2: const Color(0xFFD4D0C7),
          ink: const Color(0xFF141414),
          ink2: const Color(0xFF34322E),
          muted: const Color(0xFF6A665E),
          sl: const Color(0xFF57534C),
          primary: const Color(0xFF141414),
          onPrimary: const Color(0xFFFAF9F7),
          ok: const Color(0xFF2E7A4B),
          okSoft: const Color(0xFFE6F1E9),
          warn: const Color(0xFF9A5B0A),
          warnSoft: const Color(0xFFF7EEDD),
          bad: const Color(0xFFB3261E),
          badSoft: const Color(0xFFF8E7E4),
          accent: accent.color,
          accentSoft: Color.alphaBlend(accent.color.withValues(alpha: 0.14), const Color(0xFFFAF9F7)),
          onAccent: Colors.white,
          brandFold: const Color(0xFFF08A4B),
          brandPlane: const Color(0xFFFAF9F7),
          dark: false,
        );
    }
  }

  @override
  PPColors copyWith() => this;

  @override
  PPColors lerp(ThemeExtension<PPColors>? other, double t) {
    if (other is! PPColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return PPColors(
      bg: l(bg, other.bg),
      surface2: l(surface2, other.surface2),
      paper: l(paper, other.paper),
      line: l(line, other.line),
      line2: l(line2, other.line2),
      ink: l(ink, other.ink),
      ink2: l(ink2, other.ink2),
      muted: l(muted, other.muted),
      sl: l(sl, other.sl),
      primary: l(primary, other.primary),
      onPrimary: l(onPrimary, other.onPrimary),
      ok: l(ok, other.ok),
      okSoft: l(okSoft, other.okSoft),
      warn: l(warn, other.warn),
      warnSoft: l(warnSoft, other.warnSoft),
      bad: l(bad, other.bad),
      badSoft: l(badSoft, other.badSoft),
      accent: l(accent, other.accent),
      accentSoft: l(accentSoft, other.accentSoft),
      onAccent: l(onAccent, other.onAccent),
      brandFold: l(brandFold, other.brandFold),
      brandPlane: l(brandPlane, other.brandPlane),
      dark: t < 0.5 ? dark : other.dark,
    );
  }
}
