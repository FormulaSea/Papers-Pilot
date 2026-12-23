import 'package:flutter/material.dart';

/// The four Studylantern themes the server stores, then the website's experimental ones, which stay on this device.
enum PPTheme {
  light,
  ivory,
  midnight,
  plum,
  nixie,
  blueprint,
  chalk,
  festival,
  sumi,
  aizome,
  bojagi,
  dancheong,
  iznik,
  zellige,
  diwali,
  nouveau;

  static const List<PPTheme> standard = [light, ivory, midnight, plum];
  static final List<PPTheme> experimental = [for (final t in values) if (t.isExperimental) t];

  bool get isExperimental => index > 3;

  String get label => switch (this) {
        light => 'Light',
        ivory => 'Ivory',
        midnight => 'Midnight',
        plum => 'Plum',
        _ => kThemeSheets[this]!.label,
      };
}

/// What page and card titles are set in: some experimental themes use a serif, the mono or a handwritten face.
enum PPTitles { sans, serif, mono, chalk }

/// The colours of one experimental theme (the website's window.PP_XTHEMES).
class ThemeSheet {
  final String label;
  final String note;
  final bool dark;
  final PPTitles titles;
  final int bg, surface2, paper, line, line2, ink, ink2, muted, primary, onPrimary, accent, accentSoft, onAccent;
  const ThemeSheet(this.label, this.note, this.dark, this.titles, this.bg, this.surface2, this.paper, this.line, this.line2, this.ink, this.ink2,
      this.muted, this.primary, this.onPrimary, this.accent, this.accentSoft, this.onAccent);
}

const Map<PPTheme, ThemeSheet> kThemeSheets = {
  PPTheme.nixie: ThemeSheet('Nixie', 'Warm black and orange neon', true, PPTitles.sans,
      0xFF0D0A08, 0xFF1D1510, 0xFF17110D, 0xFF2E2219, 0xFF45332A, 0xFFFFE3BE, 0xFFD9B48D, 0xFFB48C69, 0xFFFF8A2A, 0xFF1A0F08, 0xFFFF7A1F, 0xFF3A1E0C, 0xFF1A0F08),
  PPTheme.blueprint: ThemeSheet('Blueprint', 'A blue grid, dashed lines and a yellow pencil', true, PPTitles.mono,
      0xFF0F3A6E, 0xFF0D3463, 0xFF134680, 0xFF3C6AA6, 0xFF5C86BD, 0xFFF2F7FF, 0xFFC8DBF5, 0xFFA9C3E6, 0xFFFFD34D, 0xFF10233F, 0xFFFFD34D, 0xFF2A4B6B, 0xFF10233F),
  PPTheme.chalk: ThemeSheet('Chalkboard', 'Slate green with chalk', true, PPTitles.chalk,
      0xFF1F3328, 0xFF1A2C22, 0xFF263C30, 0xFF4A6253, 0xFF62796A, 0xFFEDEBE3, 0xFFC9D3C9, 0xFFA9B8AC, 0xFFF5D76E, 0xFF1F3328, 0xFFF5D76E, 0xFF3A4A30, 0xFF1F3328),
  PPTheme.festival: ThemeSheet('Lantern festival', 'Indigo night with red and gold lanterns', true, PPTitles.sans,
      0xFF131932, 0xFF161D3B, 0xFF1D2647, 0xFF2E3966, 0xFF404C7E, 0xFFF6EEDC, 0xFFC9CEE2, 0xFFA6AECB, 0xFFC23B26, 0xFFFFF6EA, 0xFFF2B544, 0xFF3A3222, 0xFF1A1205),
  PPTheme.sumi: ThemeSheet('Sumi-e', 'Japan: ink wash on washi paper', false, PPTitles.serif,
      0xFFF3EEE3, 0xFFEAE3D4, 0xFFFCF9F3, 0xFFD8CFBD, 0xFFC4B8A2, 0xFF1B1A17, 0xFF5A5347, 0xFF6E675B, 0xFF1B1A17, 0xFFF3EEE3, 0xFFC8372D, 0xFFF3DCD4, 0xFFFFFFFF),
  PPTheme.aizome: ThemeSheet('Aizome', 'Japan: indigo-dyed cotton with shibori rings', true, PPTitles.sans,
      0xFF1B2A4A, 0xFF182543, 0xFF243860, 0xFF3B5283, 0xFF506AA0, 0xFFEEF1F7, 0xFFC6CFE2, 0xFFA9B4CC, 0xFFEEF1F7, 0xFF1B2A4A, 0xFFE9DFC4, 0xFF33456B, 0xFF1B2A4A),
  PPTheme.bojagi: ThemeSheet('Bojagi', 'Korea: patchwork wrapping cloth', false, PPTitles.sans,
      0xFFF7F1E8, 0xFFEFE6D8, 0xFFFFFDF9, 0xFFE2D6C3, 0xFFCDBFA8, 0xFF2B2A33, 0xFF5D5866, 0xFF6A6570, 0xFF2B2A33, 0xFFF7F1E8, 0xFFD6455D, 0xFFF8DDE2, 0xFFFFFFFF),
  PPTheme.dancheong: ThemeSheet('Dancheong', 'Korea: painted temple eaves', true, PPTitles.sans,
      0xFF1E4A44, 0xFF1A3F3A, 0xFF265B53, 0xFF3E7A70, 0xFF55918A, 0xFFFBF3E2, 0xFFD6E5E0, 0xFFB9D3CB, 0xFFB8392A, 0xFFFFF7EA, 0xFFF2C14E, 0xFF3D5A3C, 0xFF1E2A1A),
  PPTheme.iznik: ThemeSheet('İznik', 'Türkiye: cobalt, red and turquoise tiles', false, PPTitles.serif,
      0xFFFBF8F2, 0xFFEEF3F7, 0xFFFFFFFF, 0xFFB9C6DD, 0xFF94A6C6, 0xFF13306B, 0xFF3E5486, 0xFF4E628F, 0xFF13306B, 0xFFFFFFFF, 0xFFC8372D, 0xFFF6DDD8, 0xFFFFFFFF),
  PPTheme.zellige: ThemeSheet('Zellige', 'Morocco: star tiles and a brass lantern', false, PPTitles.sans,
      0xFFEEF3EF, 0xFFDDE8E1, 0xFFFFFFFF, 0xFFB7CDC2, 0xFF93B2A3, 0xFF0E3B39, 0xFF3F625C, 0xFF4D6F69, 0xFF0E3B39, 0xFFEEF3EF, 0xFF1F6FB2, 0xFFDCE8F4, 0xFFFFFFFF),
  PPTheme.diwali: ThemeSheet('Diwali', 'India: the festival of lamps', true, PPTitles.sans,
      0xFF2A0F2E, 0xFF240A28, 0xFF391540, 0xFF5A2A63, 0xFF723B7C, 0xFFFFF1DC, 0xFFE9CFE3, 0xFFD8B6D2, 0xFFFF9F1C, 0xFF2A0F2E, 0xFFFF9F1C, 0xFF4A2524, 0xFF2A0F2E),
  PPTheme.nouveau: ThemeSheet('Art Nouveau', 'Cream paper, sage and gold, whiplash curves', false, PPTitles.serif,
      0xFFF2EAD8, 0xFFE9DFC6, 0xFFFCF8EE, 0xFFD6C7A3, 0xFFBFAE86, 0xFF2E3A2C, 0xFF5E6A4F, 0xFF6E6A55, 0xFF8C2F39, 0xFFFFF8EE, 0xFF8C2F39, 0xFFF1DCD6, 0xFFFFFFFF),
};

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
      return PPTheme.values.firstWhere((t) => t.name == s, orElse: () => PPTheme.light);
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
  // An experimental theme has its own accent.
  final sheet = kThemeSheets[theme];
  if (sheet != null) return AccentOption('clay', sheet.label, Color(sheet.accent));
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

  /// An experimental theme's page background in assets/art ('' for a plain colour), how many of its top points
  /// (at a width of 430) are ornament, and what titles are set in.
  final String backdrop;
  final double topStrip;
  final PPTitles titles;

  const PPColors({
    this.backdrop = '',
    this.topStrip = 0,
    this.titles = PPTitles.sans,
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

  factory PPColors._sheet(PPTheme theme, ThemeSheet s) {
    final base = PPColors.build(s.dark ? PPTheme.midnight : PPTheme.light, accentFor(PPTheme.light, null));
    return PPColors(
      bg: Color(s.bg),
      surface2: Color(s.surface2),
      paper: Color(s.paper),
      line: Color(s.line),
      line2: Color(s.line2),
      ink: Color(s.ink),
      ink2: Color(s.ink2),
      muted: Color(s.muted),
      sl: Color(s.ink2),
      primary: Color(s.primary),
      onPrimary: Color(s.onPrimary),
      ok: base.ok,
      okSoft: base.okSoft,
      warn: base.warn,
      warnSoft: base.warnSoft,
      bad: base.bad,
      badSoft: base.badSoft,
      accent: Color(s.accent),
      accentSoft: Color(s.accentSoft),
      onAccent: Color(s.onAccent),
      brandFold: base.brandFold,
      brandPlane: Color(s.bg),
      dark: s.dark,
      backdrop: 'assets/art/theme_${theme.name}.webp',
      // The stained glass and the string of lanterns run along the top edge; pages start below them.
      topStrip: theme == PPTheme.nouveau ? 30 : (theme == PPTheme.festival ? 26 : 0),
      titles: s.titles,
    );
  }

  factory PPColors.build(PPTheme theme, AccentOption accent) {
    final sheet = kThemeSheets[theme];
    if (sheet != null) return PPColors._sheet(theme, sheet);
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
      default:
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
      backdrop: t < 0.5 ? backdrop : other.backdrop,
      topStrip: t < 0.5 ? topStrip : other.topStrip,
      titles: t < 0.5 ? titles : other.titles,
    );
  }
}
