import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/tokens.dart';
import 'common.dart';
import 'subject_art_data.dart';

/// Subject art from the website: a coloured banner per subject, small
/// thumbnails, and a cover drawing per syllabus topic.

final List<(RegExp, String)> _keyRules = [
  (RegExp(r'math', caseSensitive: false), 'math'),
  (RegExp(r'physics', caseSensitive: false), 'physics'),
  (RegExp(r'chem', caseSensitive: false), 'chemistry'),
  (RegExp(r'sport|exercise|health', caseSensitive: false), 'sehs'),
  (RegExp(r'biolog', caseSensitive: false), 'biology'),
  (RegExp(r'econ', caseSensitive: false), 'economics'),
  (RegExp(r'business', caseSensitive: false), 'business'),
  (RegExp(r'computer', caseSensitive: false), 'cs'),
  (RegExp(r'environment|\bess\b|systems and societies', caseSensitive: false), 'ess'),
  (RegExp(r'politic|global', caseSensitive: false), 'politics'),
  (RegExp(r'psych', caseSensitive: false), 'psychology'),
  (RegExp(r'history', caseSensitive: false), 'history'),
  (RegExp(r'geograph', caseSensitive: false), 'geography'),
  (RegExp(r'philosoph|religion|anthropolog', caseSensitive: false), 'humanities'),
  (RegExp(r'music', caseSensitive: false), 'music'),
  (RegExp(r'visual arts|\bart\b|design|theatre|film|dance', caseSensitive: false), 'arts'),
  (RegExp(r'english|literature|language a', caseSensitive: false), 'english'),
  (RegExp(r'language|spanish|french|german|turkish|italian|mandarin|chinese|japanese|arabic|russian|ab initio', caseSensitive: false), 'language'),
];

/// The website's banner key for a subject name (physics, chemistry, math, …).
String subjectArtKey(String name) {
  for (final r in _keyRules) {
    if (r.$1.hasMatch(name)) return r.$2;
  }
  return 'default';
}

Map<String, int> _pal(String key) => kBannerPalette[key] ?? kBannerPalette['default']!;

/// One strong colour per subject (bars, numbers, notebook bands).
Color subjectTone(String name, {bool dark = false}) {
  final t = Color(_pal(subjectArtKey(name))['tone']!);
  return dark ? Color.lerp(t, const Color(0xFFFFFFFF), 0.35)! : t;
}

const Map<String, int> _darkInk = {
  'b1': 0xFF7B9BFF, 'b2': 0xFFFF7AA6, 'b3': 0xFFFFC25C, 'b4': 0xFFA98BFF, 'b5': 0xFF3DD6A6, 'b6': 0xFFFF8A52,
};

String _hex(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

final Map<String, String> _svgCache = {};

String _bannerSvg(String key, bool dark) {
  final id = '$key|$dark';
  return _svgCache.putIfAbsent(id, () {
    final p = _pal(key);
    var s = kBannerArt[key] ?? kBannerArt['default']!;
    for (var i = 1; i <= 6; i++) {
      final b = 'b$i';
      s = s.replaceAll('__${b}__', _hex(dark ? _darkInk[b]! : p[b]!));
    }
    return s.replaceAll('__ink__', dark ? '#FAF9F7' : '#141414').replaceAll('__paper__', dark ? '#1E1E22' : '#FFFFFF');
  });
}

List<Color> _wash(String key, PPColors c) {
  final p = _pal(key);
  final g = [Color(p['g1']!), Color(p['g2']!), Color(p['g3']!)];
  if (!c.dark) return g;
  return [Color.lerp(c.paper, g[0], .38)!, Color.lerp(c.paper, g[1], .33)!, Color.lerp(c.paper, g[2], .38)!];
}

/// The subject's colour wash with its pattern, no drawing.
class SubjectWash extends StatelessWidget {
  final String subject;
  final Widget? child;
  const SubjectWash({super.key, required this.subject, this.child});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final key = subjectArtKey(subject);
    final w = _wash(key, c);
    return DecoratedBox(
      decoration: BoxDecoration(gradient: LinearGradient(begin: const Alignment(-1, -0.6), end: const Alignment(1, 0.6), colors: w, stops: const [0, .55, 1])),
      child: CustomPaint(painter: _PatternPainter(key, c.dark), child: child),
    );
  }
}

/// A subject's banner: wash, pattern, the hand-drawn picture, and a soft fade
/// into [fadeTo] at the bottom (the card colour by default).
class SubjectBanner extends StatelessWidget {
  final String subject;
  final double height;
  final Color? fadeTo;
  final bool fade;
  final double artOpacity;
  final BorderRadius borderRadius;
  const SubjectBanner({
    super.key,
    required this.subject,
    this.height = 96,
    this.fadeTo,
    this.fade = true,
    this.artOpacity = 1,
    this.borderRadius = BorderRadius.zero,
  });
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final key = subjectArtKey(subject);
    final to = fadeTo ?? c.paper;
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: borderRadius,
        child: SizedBox(
          height: height,
          child: Stack(fit: StackFit.expand, children: [
            SubjectWash(subject: subject),
            Center(
              child: FractionallySizedBox(
                heightFactor: .88,
                widthFactor: 1,
                child: Opacity(
                  opacity: artOpacity,
                  child: SvgPicture.string(_bannerSvg(key, c.dark), fit: BoxFit.contain, alignment: Alignment.center),
                ),
              ),
            ),
            if (fade)
              Align(
                alignment: Alignment.bottomCenter,
                child: FractionallySizedBox(
                  heightFactor: .46,
                  widthFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [to.withValues(alpha: 0), to.withValues(alpha: .65), to],
                        stops: const [0, .58, 1],
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Small square: the subject's wash with its icon in the subject colour.
class SubjectThumb extends StatelessWidget {
  final String subject;
  final double size;
  final double radius;
  const SubjectThumb(this.subject, {super.key, this.size = 36, this.radius = 10});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: c.ink.withValues(alpha: .06)),
        ),
        child: SubjectWash(
          subject: subject,
          child: Center(child: SubjectIcon(subject, size: size * .56, color: subjectTone(subject, dark: c.dark))),
        ),
      ),
    );
  }
}

class _PatternPainter extends CustomPainter {
  final String key;
  final bool dark;
  _PatternPainter(this.key, this.dark);

  @override
  void paint(Canvas canvas, Size size) {
    final a = dark ? .10 : .55;
    final p = Paint()
      ..color = const Color(0xFFFFFFFF).withValues(alpha: a)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    switch (key) {
      case 'physics':
      case 'psychology':
      case 'geography':
        final o = Offset(size.width * (key == 'psychology' ? .18 : .76), size.height * .46);
        for (var r = 16.0; r < size.width * 1.2; r += 16.5) {
          canvas.drawCircle(o, r, p);
        }
        break;
      case 'math':
      case 'sehs':
        final step = key == 'math' ? 16.0 : 12.0;
        if (key == 'sehs') p.color = const Color(0xFFE03D63).withValues(alpha: dark ? .10 : .12);
        for (var x = 0.0; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
        }
        for (var y = 0.0; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
        }
        break;
      case 'economics':
      case 'history':
      case 'music':
      case 'english':
        for (var y = 0.0; y < size.height; y += 13) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
        }
        break;
      case 'business':
      case 'arts':
      case 'ess':
        for (var x = -size.height; x < size.width; x += 12) {
          canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), p);
        }
        break;
      default:
        final f = Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: dark ? .10 : .55);
        const step = 20.0;
        for (var y = step / 2; y < size.height; y += step) {
          for (var x = step / 2; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), 2.2, f);
          }
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PatternPainter old) => old.key != key || old.dark != dark;
}

// ---- topic covers ----

int _fnv(String s) {
  var h = 2166136261;
  for (final u in s.codeUnits) {
    h ^= u;
    h = (h * 16777619) & 0xFFFFFFFF;
  }
  return h;
}

int _s32(int u) => u >= 0x80000000 ? u - 0x100000000 : u;

String _norm(String s) => s.toLowerCase().replaceAll('&', ' ').replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

final List<(List<String>, RegExp, String)> _coverRules = [
  for (final r in kCoverRules) (r[0].isEmpty ? <String>[] : r[0].split(' '), RegExp(r[1]), r[2]),
];

final Map<String, String> _coverCache = {};

/// SVG for a topic's cover drawing, drawn in [tone].
String topicCoverSvg(String subject, String title, String code, Color tone) {
  final key = subjectArtKey(subject);
  final id = '$key|$title|$code|${tone.toARGB32()}';
  return _coverCache.putIfAbsent(id, () {
    final t = _norm(title);
    String? svg;
    for (final r in _coverRules) {
      if (r.$1.isNotEmpty && !r.$1.contains(key)) continue;
      if (r.$2.hasMatch(t)) {
        svg = r.$3;
        break;
      }
    }
    final matched = svg != null;
    svg ??= kCoverFallback[key] ?? kCoverFallback['default']!;
    final h = _fnv('$code|$title');
    final tilt = ((h % 9) - 4) * 1.2;
    final dx = (_s32(h) >> 4).remainder(7) - 3;
    final flip = !matched && (_s32(h) >> 8).remainder(2) == 1;
    final col = _hex(tone.toARGB32());
    var extra = '';
    if (!matched) {
      for (var i = 0; i < 3; i++) {
        final v = (_s32(h) >> (10 + i * 6)) & 63;
        extra += '<circle class="d" cx="${8 + (v % 13) * 8}" cy="${6 + ((v >> 3) % 4) * 26}" r="2.2"/>';
      }
    }
    final body = (svg + extra)
        .replaceAll('class="f"', 'fill="$col" fill-opacity="0.16"')
        .replaceAll('class="d"', 'fill="$col" stroke="none"')
        .replaceAll('class=""', '');
    final tf = 'translate(${60 + dx} 46) rotate(${tilt.toStringAsFixed(1)}) scale(${flip ? -1 : 1} 1) translate(-60 -46)';
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 92"><g fill="none" stroke="$col" stroke-width="2.4" '
        'stroke-linecap="round" stroke-linejoin="round" transform="$tf">$body</g></svg>';
  });
}

/// A topic's cover drawing.
class TopicCover extends StatelessWidget {
  final String subject;
  final String title;
  final String code;
  final Color? color;
  const TopicCover({super.key, required this.subject, required this.title, this.code = '', this.color});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final tone = color ?? subjectTone(subject, dark: c.dark);
    return ExcludeSemantics(child: SvgPicture.string(topicCoverSvg(subject, title, code, tone), fit: BoxFit.contain));
  }
}

/// Ten small ticks filled to [pct] (0–100) in [color]; empty when null.
class MasteryTicks extends StatelessWidget {
  final double? pct;
  final Color color;
  final double width;
  const MasteryTicks({super.key, required this.pct, required this.color, this.width = 5});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final n = pct == null ? 0 : (pct! / 10).round().clamp(0, 10);
    return ExcludeSemantics(
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < 10; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          Container(width: width, height: 8, decoration: BoxDecoration(color: i < n ? color : c.line, borderRadius: BorderRadius.circular(2))),
        ],
      ]),
    );
  }
}

/// The IB group a subject sits in, for small kickers.
String subjectGroupLabel(String subject) {
  switch (subjectArtKey(subject)) {
    case 'math':
      return 'Mathematics';
    case 'physics':
    case 'chemistry':
    case 'biology':
    case 'sehs':
    case 'cs':
    case 'ess':
      return 'Sciences';
    case 'english':
      return 'Language & literature';
    case 'language':
      return 'Language acquisition';
    case 'arts':
    case 'music':
      return 'The arts';
    case 'default':
      return 'Core';
    default:
      return 'Individuals & societies';
  }
}
