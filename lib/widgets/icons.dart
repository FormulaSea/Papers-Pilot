import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Thin-line icons from the PaperPilot site (24×24, 1.8 stroke).
const Map<String, String> kIconPaths = {
  // navigation
  'home': '<path d="M3 11l9-7 9 7v9a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z"/>',
  'bank': '<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 8h8M8 12h8M8 16h5"/>',
  'cards': '<rect x="3" y="6" width="14" height="14" rx="2"/><path d="M7 6V4h14v14h-4"/>',
  'notes': '<path d="M4 5a2 2 0 0 1 2-2h6v18H6a2 2 0 0 1-2-2zM12 3h6a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2h-6"/>',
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
  'lock': '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/>',
  'book': '<path d="M4 19.5V5a2 2 0 0 1 2-2h13v15H6a2 2 0 0 0-2 2 2 2 0 0 0 2 2h13"/>',
  'calendar': '<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M3 10h18M8 3v4M16 3v4"/>',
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
    final col = color ?? DefaultTextStyle.of(context).style.color ?? IconTheme.of(context).color ?? Colors.black;
    final body = kIconPaths[name] ?? kIconPaths['subj-tok']!;
    final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="${_hex(col)}" '
        'stroke-opacity="${col.a.toStringAsFixed(3)}" stroke-width="$stroke" stroke-linecap="round" stroke-linejoin="round">$body</svg>';
    return SizedBox(width: size, height: size, child: SvgPicture.string(svg, width: size, height: size));
  }
}

/// The PaperPilot paper-plane mark on an ink square.
class BrandMark extends StatelessWidget {
  final double size;
  final Color tile;
  final Color plane;
  final Color fold;
  const BrandMark({super.key, this.size = 40, required this.tile, required this.plane, required this.fold});

  @override
  Widget build(BuildContext context) {
    final svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">'
        '<path d="M5 29L59 7L33 38Z" fill="${_hex(plane)}"/><path d="M33 38L59 7L39 58Z" fill="${_hex(fold)}"/></svg>';
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: tile, borderRadius: BorderRadius.circular(size * 0.25)),
      alignment: Alignment.center,
      child: SvgPicture.string(svg, width: size * 0.55, height: size * 0.55),
    );
  }
}

/// Streak flame: 'extinguished' (dashed outline), 'warning' (outline + ember), active/done (solid).
class StreakFlame extends StatelessWidget {
  final String state;
  final Color accent;
  final Color off;
  final double size;
  const StreakFlame({super.key, required this.state, required this.accent, required this.off, this.size = 40});

  @override
  Widget build(BuildContext context) {
    const outer = 'M18 3C21.6 9.4 29 14.3 29 25.2A11 11 0 0 1 7 25.2C7 19.6 9.6 15.7 12.6 12.8C13 16.7 14.6 19 16.9 20.1C15.9 14.3 16.2 8.3 18 3Z';
    const inner = 'M18 22.5C20.6 25.4 23 27.7 23 31.1A5 5 0 0 1 13 31.1C13 28 15.4 25.4 18 22.5Z';
    final a = _hex(accent);
    final ember = _hex(Color.lerp(accent, const Color(0xFFFFD9A8), 0.4)!);
    final core = _hex(Color.lerp(accent, const Color(0xFFFFE7A8), 0.78)!);
    String body;
    if (state == 'extinguished' || state.isEmpty) {
      body = '<path d="$outer" fill="none" stroke="${_hex(off)}" stroke-width="1.8" stroke-dasharray="2.6 2.6" stroke-linejoin="round"/>';
    } else if (state == 'warning') {
      body = '<path d="$outer" fill="none" stroke="$a" stroke-width="2" stroke-linejoin="round"/><path d="$inner" fill="$ember"/>';
    } else {
      body = '<path d="$outer" fill="$a"/><path d="$inner" fill="$core"/>';
    }
    return SvgPicture.string('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 36 44">$body</svg>',
        width: size * 36 / 44, height: size);
  }
}
