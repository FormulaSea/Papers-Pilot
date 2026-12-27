import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Thin-line icons from the PaperPilot site (24×24, 1.8 stroke).
const Map<String, String> kIconPaths = {
  // navigation
  'home': '<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z"/>',
  'bank': '<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 8h8M8 12h8M8 16h5"/>',
  'cards': '<rect x="3" y="6" width="14" height="14" rx="2"/><path d="M7 6V4h14v14h-4"/>',
  'notes': '<path d="M4 5a2 2 0 0 1 2-2h6v18H6a2 2 0 0 1-2-2zM12 3h6a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-6"/>',
  'coursework': '<path d="M6 3h9l4 4v14H6z"/><path d="M14 3v5h5"/><path d="M9 13l2 2 4-4"/>',
  'checklist': '<path d="M9 6h11M9 12h11M9 18h11M4 6l1.2 1.2L7.4 5M4 12l1.2 1.2L7.4 11M4 18l1.2 1.2L7.4 17"/>',
  'shield-check': '<path d="M12 3l8 3v6c0 4.5-3.4 8.3-8 9-4.6-.7-8-4.5-8-9V6z"/><path d="M9 12l2 2 4-4"/>',
  'grid': '<rect x="3" y="3" width="7" height="7" rx="1.5"/><rect x="14" y="3" width="7" height="7" rx="1.5"/><rect x="3" y="14" width="7" height="7" rx="1.5"/><rect x="14" y="14" width="7" height="7" rx="1.5"/>',
  'info': '<circle cx="12" cy="12" r="9"/><path d="M12 16v-4M12 8h.01"/>',
  'flip': '<path d="M21 12a9 9 0 0 0-9-9 9.75 9.75 0 0 0-6.74 2.74L3 8"/><path d="M3 3v5h5"/><path d="M3 12a9 9 0 0 0 9 9 9.75 9.75 0 0 0 6.74-2.74L21 16"/><path d="M16 16h5v5"/>',
  'seal': '<circle cx="12" cy="12" r="9"/><path d="M9 12l2 2 4-4"/>',
  'progress': '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
  'pack': '<path d="M8 3h9a2 2 0 0 1 2 2v12"/><rect x="4" y="7" width="12" height="14" rx="2"/><path d="M7.5 11.5h5M7.5 15h5"/>',
  // actions
  'settings': '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
  'more': '<circle cx="5" cy="12" r="1.3"/><circle cx="12" cy="12" r="1.3"/><circle cx="19" cy="12" r="1.3"/>',
  'chev-left': '<path d="M15 6l-6 6 6 6"/>',
  'grip': '<circle cx="9" cy="6" r="1"/><circle cx="15" cy="6" r="1"/><circle cx="9" cy="12" r="1"/><circle cx="15" cy="12" r="1"/><circle cx="9" cy="18" r="1"/><circle cx="15" cy="18" r="1"/>',
  'filter': '<path d="M4 6h16M7 12h10M10 18h4"/>',
  'search': '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/>',
  'star': '<path d="M12 3l2.8 5.8 6.2.9-4.5 4.4 1 6.3L12 17.5 6.5 20.4l1-6.3L3 9.7l6.2-.9z"/>',
  'plus': '<path d="M12 5v14M5 12h14"/>',
  'check': '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  'close': '<path d="M6 6l12 12M18 6L6 18"/>',
  'approx': '<path d="M5 9c3-3 5 3 7 0s4-3 7 0M5 15c3-3 5 3 7 0s4-3 7 0"/>',
  'flame': '<path d="M12 21c-4 0-7-3-7-7 0-4 3-6 3-10 3 2 5 5 5 8 1-1 2-2 2-4 2 2 4 4 4 7 0 4-3 6-7 6z"/>',
  'chev-down': '<path d="M6 9l6 6 6-6"/>',
  'chev-right': '<path d="M9 6l6 6-6 6"/>',
  'arrow-left': '<path d="M19 12H5M11 6l-6 6 6 6"/>',
  'arrow-right': '<path d="M5 12h14M13 6l6 6-6 6"/>',
  'list': '<path d="M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01"/>',
  'download': '<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
  'trash': '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>',
  'undo': '<path d="M9 14L4 9l5-5"/><path d="M4 9h10a6 6 0 0 1 0 12h-3"/>',
  'redo': '<path d="M15 14l5-5-5-5"/><path d="M20 9H10a6 6 0 0 0 0 12h3"/>',
  'pen': '<path d="M4 20l1-4L16 5l3 3L8 19z"/><path d="M14 7l3 3"/>',
  'highlighter': '<path d="M9 15l-4 4h6l1.5-1.5"/><path d="M9 15l7.5-10.5 4 4L10 16z"/>',
  'text': '<path d="M5 6V4h14v2M12 4v16M9 20h6"/>',
  'rect': '<rect x="4" y="5" width="16" height="14" rx="1.5"/>',
  'ellipse': '<ellipse cx="12" cy="12" rx="9" ry="7"/>',
  'arrow': '<path d="M5 19L19 5M10 5h9v9"/>',
  'eraser': '<path d="M8 20h12M5.5 14.5l8-8a2 2 0 0 1 2.8 0l2.2 2.2a2 2 0 0 1 0 2.8L12 18H8.5z"/>',
  'note': '<path d="M5 4h14v12l-4 4H5z"/><path d="M15 20v-4h4M8 9h8M8 13h5"/>',
  'eye': '<path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>',
  'shuffle': '<path d="M16 3h5v5M4 20L21 3M21 16v5h-5M15 15l6 6M4 4l5 5"/>',
  'logout': '<path d="M15 4h4a1 1 0 0 1 1 1v14a1 1 0 0 1-1 1h-4M10 17l-5-5 5-5M5 12h11"/>',
  'user': '<circle cx="12" cy="12" r="9"/><circle cx="12" cy="10" r="3"/><path d="M6.5 18.5a7 7 0 0 1 11 0"/>',
  'users': '<circle cx="9" cy="8" r="3.4"/><path d="M2.5 20c0-3.8 2.9-6 6.5-6s6.5 2.2 6.5 6M15.8 4.9a3.4 3.4 0 0 1 0 6.2M18 14.4c2.2.8 3.5 2.7 3.5 5.6"/>',
  'lock': '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  'book': '<path d="M4 19.5V5a2 2 0 0 1 2-2h13v15H6a2 2 0 0 0-2 2 2 2 0 0 0 2 2h13"/>',
  'calendar': '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
  'bell': '<path d="M6 9a6 6 0 0 1 12 0c0 6 2 7.5 2 7.5H4S6 15 6 9zM10 20.5a2.2 2.2 0 0 0 4 0"/>',
  'palette': '<path d="M12 3a9 9 0 1 0 0 18c1.4 0 2-.9 2-1.8 0-1.4-1-1.6-1-2.7 0-.9.7-1.5 1.7-1.5H17a4 4 0 0 0 4-4c0-4.4-4-8-9-8z"/><path d="M7.5 12h.01M9.5 8h.01M14.5 8h.01"/>',
  'server': '<rect x="3" y="4" width="18" height="7" rx="1.5"/><rect x="3" y="13" width="18" height="7" rx="1.5"/><path d="M7 7.5h.01M7 16.5h.01"/>',
  'refresh': '<path d="M20 11a8 8 0 1 0-2.3 5.7M20 4v7h-7"/>',
  'zoom-in': '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4M8 11h6M11 8v6"/>',
  'zoom-out': '<circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4M8 11h6"/>',
  'palm': '<path d="M7 11V6a1.5 1.5 0 0 1 3 0v5M10 10V4.5a1.5 1.5 0 0 1 3 0V10M13 10V5.5a1.5 1.5 0 0 1 3 0V12M16 9.5a1.5 1.5 0 0 1 3 0V14a7 7 0 0 1-7 7h-1a6 6 0 0 1-5-2.7L3.5 14a1.6 1.6 0 0 1 2.6-1.8L7 13.5"/>',
  'select': '<path d="M5 3l14 7-6.5 2L10 18.5z"/>',
  'line': '<path d="M5 19L19 5"/>',
  'expand': '<path d="M15 3h6v6M9 21H3v-6M21 3l-7 7M3 21l7-7"/>',
  'collapse': '<path d="M4 14h6v6M20 10h-6V4M14 10l7-7M10 14l-7 7"/>',
  'layers': '<path d="M12 3l9 4.5-9 4.5-9-4.5zM3 12l9 4.5 9-4.5M3 16.5L12 21l9-4.5"/>',
  'sparkle': '<path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9zM19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z"/>',
  'sliders': '<path d="M4 6h16M4 12h16M4 18h16"/><circle cx="9" cy="6" r="2"/><circle cx="15" cy="12" r="2"/><circle cx="10" cy="18" r="2"/>',
  'wifi-off': '<path d="M2 2l20 20M8.5 16.5a5 5 0 0 1 7 0M5 12.6a10 10 0 0 1 5.2-2.4M14.2 10.2A10 10 0 0 1 19 12.6M12 20h.01"/>',
  'toc': '<path d="M4 6h16M8 12h12M8 18h12M4 12h.01M4 18h.01"/>',
  'timer': '<circle cx="12" cy="13" r="8"/><path d="M12 9v4l2.5 2M9 2h6M19 5l1.5 1.5"/>',
  'play': '<polygon points="6 4 20 12 6 20 6 4"/>',
  // subjects
  'subj-math': '<path d="M4 3v17h17"/><path d="M7 16c2-7 4.5-8 6.5-4s4 4 6.5-5"/>',
  'subj-physics': '<circle cx="12" cy="12" r="1.6"/><ellipse cx="12" cy="12" rx="9.5" ry="3.8"/><ellipse cx="12" cy="12" rx="9.5" ry="3.8" transform="rotate(60 12 12)"/><ellipse cx="12" cy="12" rx="9.5" ry="3.8" transform="rotate(120 12 12)"/>',
  'subj-chemistry': '<path d="M9 3h6"/><path d="M10 3v6.5L4.6 18.2A1.9 1.9 0 0 0 6.2 21h11.6a1.9 1.9 0 0 0 1.6-2.8L14 9.5V3"/><path d="M7.2 15h9.6"/>',
  'subj-biology': '<path d="M7 3c0 5 10 4 10 9s-10 4-10 9"/><path d="M17 3c0 5-10 4-10 9s10 4 10 9"/><path d="M8.5 6.5h7M8.5 17.5h7"/>',
  'subj-economics': '<path d="M4 20h16"/><path d="M5 16l4.5-4.5 3 3L19 8"/><path d="M14.5 8H19v4.5"/>',
  'subj-politics': '<circle cx="12" cy="12" r="9"/><path d="M3 12h18"/><path d="M12 3c3.2 3.3 3.2 14.7 0 18M12 3c-3.2 3.3-3.2 14.7 0 18"/>',
  'subj-psychology': '<path d="M15 21v-3.5h2a2 2 0 0 0 2-2V13l1.6-.7-1.8-3.2A7.5 7.5 0 1 0 8 15.8V21"/><path d="M10.5 9.5a1.8 1.8 0 1 1 2.2 1.8v1.2"/>',
  'subj-business': '<rect x="3" y="7" width="18" height="13" rx="2"/><path d="M9 7V5.5A1.5 1.5 0 0 1 10.5 4h3A1.5 1.5 0 0 1 15 5.5V7"/><path d="M3 13h18"/>',
  'subj-history': '<path d="M3 21h18"/><path d="M4 9h16L12 3.5z"/><path d="M6.5 9v9M10 9v9M14 9v9M17.5 9v9"/><path d="M4.5 18h15"/>',
  'subj-geography': '<path d="M3 20l6-10 4 6 3-4 5 8z"/><circle cx="17" cy="6" r="2"/>',
  'subj-english': '<path d="M4 19.5V5a2 2 0 0 1 2-2h13v15H6a2 2 0 0 0-2 2 2 2 0 0 0 2 2h13"/><path d="M8.5 7.5h6"/>',
  'subj-language': '<path d="M4 5h16v11H10l-5 4v-4H4z"/><path d="M9 13l3-6 3 6M10 11h4"/>',
  'subj-cs': '<path d="M8 8l-4 4 4 4M16 8l4 4-4 4M13.5 5l-3 14"/>',
  'subj-ess': '<path d="M5 19c0-8.5 6-14 15-14 0 9-5.5 14.5-14 14.5z"/><path d="M5 19l8.5-8.5"/>',
  'subj-arts': '<path d="M12 3a9 9 0 1 0 0 18c1.1 0 1.6-.9 1.2-1.8-.5-1.1.3-2.2 1.5-2.2H17a4 4 0 0 0 4-4c0-5.5-4-10-9-10z"/><circle cx="7.5" cy="11" r="1"/><circle cx="10.5" cy="7.2" r="1"/><circle cx="15" cy="7.8" r="1"/>',
  'subj-music': '<path d="M9 18V5l11-2v13"/><circle cx="6.5" cy="18" r="2.5"/><circle cx="17.5" cy="16" r="2.5"/>',
  'subj-tok': '<path d="M2 9l10-5 10 5-10 5z"/><path d="M6 11v5c3 2.5 9 2.5 12 0v-5"/><path d="M22 9v5"/>',
};

/// Picks the subject icon from a subject's name (same rules as the website).
String subjectIconKey(String name) {
  final n = name.toLowerCase();
  bool has(String p) => RegExp(p).hasMatch(n);
  if (has(r'math')) return 'subj-math';
  if (has(r'physics')) return 'subj-physics';
  if (has(r'chem')) return 'subj-chemistry';
  if (has(r'biolog')) return 'subj-biology';
  if (has(r'econ')) return 'subj-economics';
  if (has(r'politic')) return 'subj-politics';
  if (has(r'psych')) return 'subj-psychology';
  if (has(r'business')) return 'subj-business';
  if (has(r'history')) return 'subj-history';
  if (has(r'geograph')) return 'subj-geography';
  if (has(r'computer')) return 'subj-cs';
  if (has(r'environment|\bess\b|systems and societies')) return 'subj-ess';
  if (has(r'music')) return 'subj-music';
  if (has(r'visual arts|\bart\b|design|theatre|film|dance')) return 'subj-arts';
  if (has(r'english|literature|language a')) return 'subj-english';
  if (has(r'spanish|french|german|turkish|italian|mandarin|chinese|japanese|arabic|russian|language b|ab initio')) return 'subj-language';
  return 'subj-tok';
}

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// A line icon drawn in [color] (defaults to the surrounding text colour).
class PPIcon extends StatelessWidget {
  final String name;
  final double size;
  final Color? color;
  final double stroke;
  const PPIcon(this.name, {super.key, this.size = 20, this.color, this.stroke = 1.8});

  @override
  Widget build(BuildContext context) {
    final col = color ?? DefaultTextStyle.of(context).style.color ?? IconTheme.of(context).color ?? const Color(0xFF000000);
    final body = kIconPaths[name] ?? kIconPaths['subj-tok']!;
    final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="${_hex(col)}" '
        'stroke-opacity="${col.a.toStringAsFixed(3)}" stroke-width="$stroke" stroke-linecap="round" stroke-linejoin="round">$body</svg>';
    return SizedBox(width: size, height: size, child: SvgPicture.string(svg, width: size, height: size));
  }
}

/// The PaperPilot paper-plane mark on an ink square.
/// The Studylantern logo: the lamp seal (灯 on vermilion), the same in every theme, as on the website.
class BrandMark extends StatelessWidget {
  final double size;
  const BrandMark({super.key, this.size = 40});

  static const String svg = '''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect x="1" y="1" width="62" height="62" rx="12" fill="#C4593A"/><rect x="6.5" y="6.5" width="51" height="51" rx="8" fill="none" stroke="#F8F2E8" stroke-opacity="0.78" stroke-width="1.6"/><path fill="#F8F2E8" d="M28.5 22.58Q28.75 22.58 28.99 22.72Q32.38 24.75 32.38 25.2Q32.38 25.31 32.07 25.38L31.9 25.41Q31.37 25.48 31.02 25.76Q29.03 27.41 26.12 29.23Q25.63 29.51 25.6 30.07Q25.35 33.6 24.97 35.81Q24.93 35.88 24.93 36.02Q24.93 36.51 25.53 36.68Q28.54 37.7 29.97 39.31Q31.41 40.92 31.41 42.49Q31.41 43.51 30.86 44.17Q30.32 44.84 29.48 44.84Q28.96 44.84 28.36 44.52Q27.91 44.28 27.8 43.72Q27.21 41.2 25.25 38.54Q24.97 38.22 24.76 38.22Q24.41 38.22 24.23 38.75Q23.32 41.58 21.57 43.8Q19.82 46.03 16.99 47.78Q16.36 48.16 16.18 47.88Q16.15 47.85 16.15 47.74Q16.15 47.53 16.46 47.15Q18.77 44.77 19.96 41.74Q21.15 38.71 21.55 35.09Q21.96 31.47 21.99 26.15Q21.99 25.59 21.96 25.24Q21.82 19.39 21.61 16.7V16.56Q21.61 16 22.17 16Q22.34 16 22.45 16.03Q24.83 16.56 25.74 16.89Q26.65 17.22 26.65 17.47Q26.65 17.61 26.37 17.78L26.23 17.85Q25.74 18.17 25.74 18.73L25.67 26.29Q25.67 26.53 25.77 26.69Q25.88 26.85 26.02 26.85Q26.37 26.85 26.65 26.25Q27.63 23.94 27.98 23.03Q28.12 22.58 28.5 22.58ZM47.82 19.11Q47.99 19.29 47.99 19.5Q47.99 19.71 47.78 19.88Q47.54 20.06 47.12 20.06H42.78Q42.43 20.06 42.24 20.25Q42.04 20.44 42.04 20.79V42.95Q42.04 44.38 41.73 45.36Q41.41 46.34 40.45 47.02Q39.49 47.71 37.67 47.99H37.53Q36.93 47.99 36.83 47.29Q36.65 45.75 36.13 45.08Q35.74 44.66 35.15 44.35Q34.55 44.03 33.57 43.82Q32.91 43.65 32.91 43.44Q32.91 43.26 33.68 43.26Q37.04 43.47 37.46 43.47Q37.88 43.47 38.05 43.3Q38.23 43.12 38.23 42.77V20.79Q38.23 20.44 38.04 20.25Q37.84 20.06 37.49 20.06H33.96Q31.83 20.09 29.34 20.44H29.13Q28.64 20.44 28.43 19.99L28.29 19.74Q28.19 19.53 28.19 19.36Q28.19 18.83 28.89 18.9Q30.08 19.01 32.49 19.08H41.9Q42.46 19.08 42.78 18.59L43.37 17.68Q43.55 17.43 43.81 17.05Q44.07 16.66 44.23 16.47Q44.39 16.28 44.53 16.28Q44.81 16.28 46.05 17.36Q47.29 18.45 47.82 19.11ZM16.01 31.36Q16.01 30.28 17.13 29.3Q17.79 28.74 18.33 27.41Q18.88 26.08 18.95 24.4Q18.95 23.66 19.16 23.66Q19.37 23.66 19.58 24.26Q20.56 26.88 20.56 28.88Q20.56 31.43 19.05 32.59Q18.39 33.11 17.69 33.11Q16.99 33.11 16.5 32.61Q16.01 32.1 16.01 31.36Z"/></svg>''';

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(child: SvgPicture.string(svg, width: size, height: size));
  }
}

/// "Studylantern" with "lantern" in the accent colour, like the website's wordmark.
class Wordmark extends StatelessWidget {
  final double size;
  final Color ink;
  final Color accent;
  const Wordmark({super.key, this.size = 21, required this.ink, required this.accent});

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: 'Study', style: PPType.display(context, size: size, weight: FontWeight.w600, color: ink)),
        TextSpan(text: 'lantern', style: PPType.display(context, size: size, weight: FontWeight.w600, color: accent)),
      ]),
      semanticsLabel: 'Studylantern',
    );
  }
}

/// Streak flame: 'extinguished' (dashed outline), 'warning' (outline + ember), active/done (solid).
/// Living progress-scaled streak flame (matching the web Today polish):
/// - At 0% / extinguished: calm dashed outline.
/// - At 1%..100%: accent-colored flame whose scale, fill, warm core, breathing glow,
///   licking morph, and rising embers grow dynamically with today's progress.
class StreakFlame extends StatefulWidget {
  final String state;
  final double? progress;
  final Color accent;
  final Color off;
  final double size;

  const StreakFlame({
    super.key,
    required this.state,
    this.progress,
    required this.accent,
    required this.off,
    this.size = 40,
  });

  @override
  State<StreakFlame> createState() => _StreakFlameState();
}

class _StreakFlameState extends State<StreakFlame> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl;
  bool _reduced = false;

  double get _effProgress {
    if (widget.progress != null) return widget.progress!.clamp(0.0, 1.0);
    if (widget.state == 'extinguished' || widget.state.isEmpty) return 0.0;
    if (widget.state == 'warning') return 0.35;
    return 1.0;
  }

  @override
  void initState() {
    super.initState();
    _ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = PPMotion.reduced(context);
    _syncAnim();
  }

  @override
  void didUpdateWidget(covariant StreakFlame old) {
    super.didUpdateWidget(old);
    if (old.progress != widget.progress || old.state != widget.state) {
      _syncAnim();
    }
  }

  void _syncAnim() {
    final p = _effProgress;
    if (_reduced || p <= 0.01) {
      if (_ctl.isAnimating) _ctl.stop();
      if (p <= 0.01) _ctl.value = 0.0;
    } else {
      final ms = (2400 - (p * 950)).round().clamp(1300, 2400);
      _ctl.duration = Duration(milliseconds: ms);
      if (!_ctl.isAnimating) _ctl.repeat();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = _effProgress;
    final w = widget.size * 36 / 44;
    final h = widget.size;
    return RepaintBoundary(
      child: SizedBox(
        width: w,
        height: h,
        child: AnimatedBuilder(
          animation: _ctl,
          builder: (context, _) => CustomPaint(
            painter: _LivingFlamePainter(
              progress: p,
              phase: _reduced ? 0.0 : _ctl.value * math.pi * 2,
              accent: widget.accent,
              off: widget.off,
              showEmbers: widget.size >= 28,
            ),
          ),
        ),
      ),
    );
  }
}

class _LivingFlamePainter extends CustomPainter {
  final double progress;
  final double phase;
  final Color accent;
  final Color off;
  final bool showEmbers;

  const _LivingFlamePainter({
    required this.progress,
    required this.phase,
    required this.accent,
    required this.off,
    required this.showEmbers,
  });

  Path _flamePath(double sx, double sy, double tipDx, double tipDy, double bulge) {
    final p = Path();
    p.moveTo((18 + tipDx) * sx, (3 + tipDy) * sy);
    p.cubicTo(
      (21.6 + bulge) * sx,
      9.4 * sy,
      (29 + bulge * 0.6) * sx,
      14.3 * sy,
      29 * sx,
      25.2 * sy,
    );
    p.arcToPoint(Offset(7 * sx, 25.2 * sy), radius: Radius.circular(11 * sx), clockwise: true);
    p.cubicTo(7 * sx, 19.6 * sy, 9.6 * sx, 15.7 * sy, 12.6 * sx, 12.8 * sy);
    p.cubicTo(13 * sx, 16.7 * sy, 14.6 * sx, 19 * sy, 16.9 * sx, 20.1 * sy);
    p.cubicTo(15.9 * sx, 14.3 * sy, (16.2 + tipDx * 0.5) * sx, 8.3 * sy, (18 + tipDx) * sx, (3 + tipDy) * sy);
    p.close();
    return p;
  }

  void _drawDashedPath(Canvas canvas, Path path, Paint paint) {
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        final end = math.min(metric.length, d + 2.8);
        canvas.drawPath(metric.extractPath(d, end), paint);
        d += 5.4;
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 36.0;
    final sy = size.height / 44.0;

    // 0% -> calm dashed outline
    if (progress <= 0.01) {
      final outline = _flamePath(sx, sy, 0, 0, 0);
      _drawDashedPath(
        canvas,
        outline,
        Paint()
          ..color = off
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.2, 1.8 * sx)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      return;
    }

    final p = progress;
    final breath = 0.85 + 0.15 * math.sin(phase);
    final lick = math.sin(phase) * (0.6 + 1.4 * p) + math.cos(phase * 2) * (0.3 + 0.6 * p);
    final tipDy = -math.cos(phase * 2) * (0.4 + 0.9 * p);
    final bulge = math.sin(phase + 0.8) * (0.3 + 0.8 * p);

    // 1. Soft breathing radial glow behind the flame
    final glowR = size.width * (0.55 + 0.35 * p) * breath;
    final glowCenter = Offset(size.width * 0.5, size.height * 0.64);
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: (0.12 + 0.24 * p) * breath),
          accent.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: glowCenter, radius: glowR));
    canvas.drawCircle(glowCenter, glowR, glowPaint);

    // 2. Scale flame from bottom pivot (0.68..1.00 based on today's progress)
    final scale = 0.68 + 0.32 * p;
    canvas.save();
    canvas.translate(size.width * 0.5, size.height * 0.88);
    canvas.scale(scale, scale);
    canvas.translate(-size.width * 0.5, -size.height * 0.88);

    final outer = _flamePath(sx, sy, lick, tipDy, bulge);
    if (p < 0.35) {
      // Low progress ("warming up"): accented outline + soft tinted fill
      canvas.drawPath(outer, Paint()..color = accent.withValues(alpha: 0.22 + p * 0.6));
      canvas.drawPath(
        outer,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.2, 1.9 * sx)
          ..strokeJoin = StrokeJoin.round,
      );
    } else {
      // Active flame with vertical luminous gradient
      final outerPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            accent,
            Color.lerp(accent, const Color(0xFFFFD599), 0.28 + 0.16 * p)!,
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
      canvas.drawPath(outer, outerPaint);
    }

    // 3. Incandescent inner core dancing slightly out of phase
    final coreScale = 0.55 + 0.48 * p;
    final coreDx = math.sin(phase * 2 + 1.1) * (0.5 + 0.7 * p);
    final corePath = Path()
      ..moveTo((18 + coreDx) * sx, (31.1 - 8.6 * coreScale) * sy)
      ..cubicTo(
        (18 + 2.6 * coreScale + coreDx * 0.5) * sx,
        (31.1 - 5.7 * coreScale) * sy,
        (18 + 5.0 * coreScale) * sx,
        (31.1 - 3.4 * coreScale) * sy,
        (18 + 5.0 * coreScale) * sx,
        31.1 * sy,
      )
      ..arcToPoint(
        Offset((18 - 5.0 * coreScale) * sx, 31.1 * sy),
        radius: Radius.circular(5.0 * coreScale * sx),
        clockwise: true,
      )
      ..cubicTo(
        (18 - 5.0 * coreScale) * sx,
        (31.1 - 3.1 * coreScale) * sy,
        (18 - 2.6 * coreScale + coreDx * 0.5) * sx,
        (31.1 - 5.7 * coreScale) * sy,
        (18 + coreDx) * sx,
        (31.1 - 8.6 * coreScale) * sy,
      )
      ..close();
    final coreCol = Color.lerp(accent, const Color(0xFFFFEAB0), 0.55 + 0.3 * p)!;
    canvas.drawPath(corePath, Paint()..color = coreCol);
    canvas.restore();

    // 4. Tiny rising embers on medium/large flames when progress >= 30%
    if (showEmbers && p >= 0.30) {
      for (var i = 0; i < 2; i++) {
        final t = ((phase / (math.pi * 2)) + i * 0.5) % 1.0;
        final ey = size.height * (0.48 - t * 0.42);
        final ex = size.width * (0.5 + math.sin(t * math.pi * 2 + i * 2.1) * (0.14 + 0.06 * i));
        final alpha = math.sin(t * math.pi).clamp(0.0, 1.0) * (0.4 + 0.5 * p);
        final er = (1.3 + 0.9 * p) * (1.0 - t * 0.45);
        canvas.drawCircle(Offset(ex, ey), er, Paint()..color = coreCol.withValues(alpha: alpha));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LivingFlamePainter old) =>
      old.progress != progress || old.phase != phase || old.accent != accent || old.off != off;
}
