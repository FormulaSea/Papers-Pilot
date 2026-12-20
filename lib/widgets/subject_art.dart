import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';
import 'common.dart';
import 'subject_art_assets.dart';
import 'subject_art_data.dart';

/// Subject art from the website: a coloured banner per subject, small
/// thumbnails, and a cover drawing per syllabus topic. The drawings are the
/// website's own, rendered to images by tool/web_art/render.py.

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

/// The banner drawing for a subject: maths courses each have their own.
String _bannerArtKey(String name) {
  final key = subjectArtKey(name);
  if (key == 'math') {
    if (RegExp(r'analysis|\baa\b', caseSensitive: false).hasMatch(name)) return 'math-aa';
    if (RegExp(r'applications|interpretation|\bai\b', caseSensitive: false).hasMatch(name)) return 'math-ai';
    if (RegExp(r'studies', caseSensitive: false).hasMatch(name)) return 'math-studies';
  }
  return kBannerKeys.contains(key) ? key : 'default';
}

/// Asset path of a subject's banner drawing (400 x 110) for the light or dark themes.
String bannerAsset(String subject, {required bool dark}) => 'assets/art/bn_${_bannerArtKey(subject)}_${dark ? 'd' : 'l'}.webp';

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
                  child: Image.asset(
                    bannerAsset(subject, dark: c.dark),
                    fit: BoxFit.contain,
                    alignment: Alignment.center,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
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

final List<(List<String>, RegExp, String, bool)> _coverRules = [
  for (final r in kCoverRules) (r.$1.isEmpty ? <String>[] : r.$1.split(' '), RegExp(r.$2), r.$3, r.$4),
];

/// How a topic's cover is drawn: which picture, and its small per-topic tilt, offset and mirror, plus
/// three dots of its own when no picture matched (so no two covers on a shelf look the same).
class CoverPick {
  final String asset; // without the _<l|d>.webp ending
  final double tilt; // degrees
  final double dx; // drawing units (of 120)
  final bool flip;
  final List<Offset> dots; // drawing units, for topics that matched no drawing
  const CoverPick(this.asset, this.tilt, this.dx, this.flip, this.dots);
}

final Map<String, CoverPick> _coverCache = {};

/// The website's cover for a topic (same matching, tilt, offset, mirror and dots as ppTopicCoverSvg).
CoverPick topicCover(String subject, String title, String code) {
  final key = subjectArtKey(subject);
  return _coverCache.putIfAbsent('$key|$title|$code', () {
    final t = _norm(title);
    String? prefix;
    var hasText = false;
    for (final r in _coverRules) {
      if (r.$1.isNotEmpty && !r.$1.contains(key)) continue;
      if (r.$2.hasMatch(t)) {
        prefix = r.$3;
        hasText = r.$4;
        break;
      }
    }
    final matched = prefix != null;
    if (!matched) hasText = kFallbackWithText.contains(key);
    final h = _fnv('$code|$title');
    final tilt = ((h % 9) - 4) * 1.2;
    // JS shifts are signed 32-bit and % keeps the sign: match them exactly.
    final dx = (_s32(h) >> 4).remainder(7) - 3;
    final flip = !matched && !hasText && (_s32(h) >> 8).remainder(2) == 1;
    final dots = <Offset>[];
    if (!matched) {
      for (var i = 0; i < 3; i++) {
        final v = (h >> (10 + i * 6)) & 63;
        dots.add(Offset(8 + (v % 13) * 8.0, 6 + ((v >> 3) % 4) * 26.0));
      }
    }
    return CoverPick('assets/art/${prefix ?? 'fb'}_$key', tilt, dx.toDouble(), flip, dots);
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
    final pick = topicCover(subject, title, code);
    final tone = color ?? subjectTone(subject, dark: c.dark);
    return ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: 120 / 92,
        child: LayoutBuilder(builder: (context, box) {
          final u = box.maxWidth / 120; // pixels per drawing unit
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..translateByDouble(pick.dx * u, 0, 0, 1)
              ..rotateZ(pick.tilt * 3.141592653589793 / 180)
              ..scaleByDouble(pick.flip ? -1 : 1, 1, 1, 1),
            child: Stack(fit: StackFit.expand, children: [
              Image.asset(
                '${pick.asset}_${c.dark ? 'd' : 'l'}.webp',
                fit: BoxFit.fill,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
              if (pick.dots.isNotEmpty) CustomPaint(painter: _CoverDots(pick.dots, tone)),
            ]),
          );
        }),
      ),
    );
  }
}

class _CoverDots extends CustomPainter {
  final List<Offset> dots;
  final Color tone;
  _CoverDots(this.dots, this.tone);
  @override
  void paint(Canvas canvas, Size size) {
    final u = size.width / 120;
    for (final d in dots) {
      final o = d * u;
      final r = 2.2 * u;
      final rect = Rect.fromCircle(center: o, radius: r);
      canvas.drawCircle(
        o,
        r,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-.3, -.4),
            radius: .9,
            colors: [const Color(0xFFFFFFFF), tone, tone.withValues(alpha: .85)],
            stops: const [0, .5, 1],
          ).createShader(rect),
      );
    }
  }

  @override
  bool shouldRepaint(_CoverDots old) => old.tone != tone || old.dots != dots;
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
