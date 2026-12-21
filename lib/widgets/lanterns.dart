import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import 'lantern_art.dart';

/// Lanterns in place of the paper plane (website, Dec 2026): the loading mark, hanging lanterns for routes,
/// the ember that runs along a lit string, and the incense-stick focus timer.

/// Warm light colours shared by the lantern pieces (the website's lantern palette).
class LanternLight {
  static const Color core = Color(0xFFFFF1C2);
  static const Color warm = Color(0xFFFF9A3D);
  static const Color glow = Color(0xFFFFB451);
  static const Color rope = Color(0xFF7E746A);
  static const Color stick = Color(0xFF8C5534);
}

/// The website's tour route kind (tour.js _routeKind): a hash of the username picks a string of chōchin
/// or a path of stone tōrō, once per student.
bool tourRouteIsStonePath(String username) {
  var h = 0;
  for (final u in username.codeUnits) {
    h = (h * 31 + u) & 0xFFFFFFFF;
  }
  return h % 2 == 1;
}

/// Loading mark: a swaying chōchin and a revolving sōmatō take turns, like the website's loader.
class LanternLoader extends StatefulWidget {
  final double size;
  const LanternLoader({super.key, this.size = 40});

  static int _seq = 0;

  @override
  State<LanternLoader> createState() => _LanternLoaderState();
}

class _LanternLoaderState extends State<LanternLoader> with SingleTickerProviderStateMixin {
  late final bool _somato = LanternLoader._seq++ % 2 == 1;
  late final AnimationController _ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PPMotion.reduced(context)) {
      _ctl.stop();
      _ctl.value = .25; // upright
    } else if (!_ctl.isAnimating) {
      _ctl.repeat();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final art = SvgPicture.string(_somato ? kLanternSomato : kLanternChochin, width: widget.size, height: widget.size);
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _ctl,
          child: art,
          builder: (_, child) {
            final wave = math.sin(_ctl.value * 2 * math.pi);
            if (_somato) {
              // the sōmatō stands still; its light breathes
              return Opacity(opacity: .86 + .14 * (0.5 + 0.5 * wave), child: child);
            }
            // the chōchin swings ±4° from its cord
            return Transform.rotate(angle: wave * 4 * math.pi / 180, alignment: const Alignment(0, -.97), child: child);
          },
        ),
      ),
    );
  }
}

/// A small hanging chōchin (lit or not) or a stone tōrō, for route stops.
class RouteLantern extends StatelessWidget {
  final bool lit;
  final bool stone;
  final double width;
  const RouteLantern({super.key, required this.lit, this.stone = false, this.width = 22});

  @override
  Widget build(BuildContext context) {
    final svg = stone ? (lit ? kRouteToroLit : kRouteToroDim) : (lit ? kRouteLanternLit : kRouteLanternDim);
    final h = stone ? width * 70 / 48 : width * 36 / 24;
    return ExcludeSemantics(child: SvgPicture.string(svg, width: width, height: h));
  }
}

/// The glowing ember that runs ahead of a lit string (and burns at the end of the incense stick).
void paintEmber(Canvas canvas, Offset at, double radius, {double strength = 1}) {
  final rect = Rect.fromCircle(center: at, radius: radius);
  canvas.drawCircle(
    at,
    radius,
    Paint()
      ..shader = RadialGradient(
        colors: [
          LanternLight.core.withValues(alpha: strength),
          LanternLight.warm.withValues(alpha: strength),
          const Color(0x00FF6A2B),
        ],
        stops: const [.2, .45, .72],
      ).createShader(rect),
  );
}

/// The landing page's sky lantern (paper body, flame, halo).
class SkyLantern extends StatelessWidget {
  const SkyLantern({super.key});
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: SvgPicture.string(kSkyLantern, fit: BoxFit.contain));
}

/// A small glowing ember (the spark that runs to the next stop).
class EmberDot extends StatelessWidget {
  final double size;
  const EmberDot({super.key, this.size = 12});
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: CustomPaint(size: Size.square(size), painter: _EmberPainter()));
}

class _EmberPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) => paintEmber(canvas, size.center(Offset.zero), size.width / 2);
  @override
  bool shouldRepaint(_EmberPainter old) => false;
}

/// Focus timer: an incense stick burns from left to right, ash behind the ember and smoke above it
/// (replaces DEP → ARR). Same arguments as the old flight clock.
class IncenseClock extends StatefulWidget {
  final DateTime started;
  final Duration length;
  final Duration elapsed;
  const IncenseClock({super.key, required this.started, required this.length, required this.elapsed});

  static String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  State<IncenseClock> createState() => _IncenseClockState();
}

class _IncenseClockState extends State<IncenseClock> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PPMotion.reduced(context)) {
      _ctl.stop();
      _ctl.value = .5;
    } else if (!_ctl.isAnimating) {
      _ctl.repeat();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final end = widget.started.add(widget.length);
    final t = widget.length.inSeconds == 0 ? 0.0 : (widget.elapsed.inSeconds / widget.length.inSeconds).clamp(0.0, 1.0);
    final left = widget.length - widget.elapsed;
    final late = left.isNegative;
    final mins = left.abs().inMinutes;
    final secs = left.abs().inSeconds % 60;
    return Semantics(
      label: late ? 'Over time by $mins minutes' : '$mins minutes $secs seconds left, hand in at ${IncenseClock.hm(end)}',
      excludeSemantics: true,
      child: Row(children: [
        Text(IncenseClock.hm(widget.started), style: PPType.mono(context, size: 11, color: c.muted)),
        const SizedBox(width: 8),
        Expanded(
          child: RepaintBoundary(
            child: SizedBox(
              height: 26,
              child: AnimatedBuilder(
                animation: _ctl,
                builder: (_, __) => CustomPaint(
                  painter: _IncensePainter(
                    t: t,
                    phase: _ctl.value,
                    burnt: t >= 1,
                    ash: c.muted,
                    holder: late ? c.bad : c.accent,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(IncenseClock.hm(end), style: PPType.mono(context, size: 11, color: late ? c.bad : c.muted)),
      ]),
    );
  }
}

class _IncensePainter extends CustomPainter {
  final double t, phase;
  final bool burnt;
  final Color ash, holder;
  _IncensePainter({required this.t, required this.phase, required this.burnt, required this.ash, required this.holder});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 24) return;
    final y = size.height - 7;
    final usable = size.width - 8; // the holder sits at the right
    final x = usable * t;
    // ash: little dots behind the ember
    final ashPaint = Paint()..color = ash.withValues(alpha: .55);
    for (double d = 2; d < x - 3; d += 5) {
      canvas.drawCircle(Offset(d, y + 0.2), 1, ashPaint);
    }
    // the unburnt stick
    if (x < usable - 1) {
      final stick = RRect.fromRectAndRadius(Rect.fromLTRB(x, y - 1.2, usable, y + 1.2), const Radius.circular(2));
      canvas.drawRRect(
        stick,
        Paint()..shader = const LinearGradient(colors: [Color(0xFFA0603A), Color(0xFF7A4B2E)]).createShader(stick.outerRect),
      );
    }
    // the holder
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(size.width - 7, y - 4, 7, 8), const Radius.circular(2)), Paint()..color = holder);
    if (burnt) {
      canvas.drawCircle(Offset(x, y), 3.2, Paint()..color = const Color(0xFFB9B1A6).withValues(alpha: .8));
      return;
    }
    // ember, a little stronger and weaker
    paintEmber(canvas, Offset(x, y), 5.5, strength: .82 + .18 * math.sin(phase * 2 * math.pi).abs());
    // two curls of smoke rising from the ember
    final smoke = Paint()
      ..color = ash.withValues(alpha: .7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    for (final offset in [0.0, .5]) {
      final p = (phase + offset) % 1.0;
      final alpha = p < .25 ? p / .25 * .6 : (1 - p) / .75 * .6;
      final path = Path()..moveTo(x, y - 4);
      for (var k = 1; k <= 8; k++) {
        final yy = y - 4 - k * 2.2 - p * 6;
        path.lineTo(x + math.sin((k / 8 + p) * math.pi * 2) * 2.4, yy);
      }
      canvas.drawPath(path, smoke..color = ash.withValues(alpha: alpha.clamp(0, .6)));
    }
  }

  @override
  bool shouldRepaint(_IncensePainter old) => old.t != t || old.phase != phase || old.burnt != burnt || old.ash != ash || old.holder != holder;
}

/// A string of chōchin across [stops] places, lit up to [litUpTo] (inclusive), with an ember at [ember]
/// (0..1 along the string) and the current stop swaying a little. Used for Today's plan.
class LanternString extends StatefulWidget {
  final int stops;
  final List<bool> lit;
  final int current; // -1: none
  final double ember; // 0..1 from the first lantern to the last, or < 0 for none
  final double lanternWidth;
  const LanternString({super.key, required this.stops, required this.lit, this.current = -1, this.ember = -1, this.lanternWidth = 20});

  @override
  State<LanternString> createState() => _LanternStringState();
}

class _LanternStringState extends State<LanternString> with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(vsync: this, duration: const Duration(milliseconds: 3400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PPMotion.reduced(context)) {
      _ctl.stop();
      _ctl.value = .25;
    } else if (!_ctl.isAnimating) {
      _ctl.repeat();
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = math.max(widget.stops, 1);
    final lw = widget.lanternWidth;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final pad = lw / 2 + 2;
      double xAt(int i) => n == 1 ? w / 2 : pad + (w - 2 * pad) * i / (n - 1);
      return AnimatedBuilder(
        animation: _ctl,
        builder: (_, __) {
          final wave = math.sin(_ctl.value * 2 * math.pi);
          return Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: CustomPaint(
                painter: LanternRopePainter(
                  xs: [for (var i = 0; i < n; i++) xAt(i)],
                  lit: widget.lit,
                  ember: widget.ember,
                  pulse: .5 + .5 * wave,
                ),
              ),
            ),
            for (var i = 0; i < n; i++)
              Positioned(
                left: xAt(i) - lw / 2,
                top: 2,
                child: Transform.scale(
                  scale: i == widget.current ? 1.22 : 1,
                  alignment: Alignment.topCenter,
                  child: Transform.rotate(
                    angle: i == widget.current ? wave * 3 * math.pi / 180 : 0,
                    alignment: Alignment.topCenter,
                    child: Opacity(
                      opacity: i < widget.lit.length && widget.lit[i] && i != widget.current ? .9 : 1,
                      child: RouteLantern(lit: i < widget.lit.length && widget.lit[i], width: lw),
                    ),
                  ),
                ),
              ),
          ]);
        },
      );
    });
  }
}

/// The cord of a [LanternString], warm up to the ember.
class LanternRopePainter extends CustomPainter {
  final List<double> xs;
  final List<bool> lit;
  final double ember;
  final double pulse;
  LanternRopePainter({required this.xs, required this.lit, required this.ember, required this.pulse});

  /// The cord sags between lanterns, from the left edge to the right edge.
  Path _rope(Size size, double sag) {
    final pts = [0.0, ...xs, size.width];
    final p = Path()..moveTo(pts.first, 3);
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1], b = pts[i];
      if (b - a < 1) continue;
      p.quadraticBezierTo((a + b) / 2, 3 + sag * ((b - a) / math.max(size.width / math.max(xs.length, 1), 1)).clamp(.3, 1.0), b, 3);
    }
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (xs.isEmpty) return;
    final rope = _rope(size, 8);
    final metrics = rope.computeMetrics().toList();
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    canvas.drawPath(
      rope,
      Paint()
        ..color = LanternLight.rope
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    if (ember >= 0) {
      // the warm part of the string up to the ember, then the ember itself
      // ember is a fraction of the way from the first lantern to the last: find that x on the cord
      final targetX = xs.length == 1 ? xs.first : xs.first + (xs.last - xs.first) * ember.clamp(0.0, 1.0);
      var lo = 0.0, hi = metric.length;
      for (var k = 0; k < 24; k++) {
        final mid = (lo + hi) / 2;
        final pos = metric.getTangentForOffset(mid)?.position.dx ?? 0;
        if (pos < targetX) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      final at = (lo + hi) / 2;
      final warm = metric.extractPath(0, at);
      canvas.drawPath(
        warm,
        Paint()
          ..color = LanternLight.glow.withValues(alpha: .55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round,
      );
      final tan = metric.getTangentForOffset(at);
      if (tan != null) paintEmber(canvas, tan.position, 6 + 1.2 * pulse);
    }
  }

  @override
  bool shouldRepaint(LanternRopePainter old) => old.ember != ember || old.pulse != pulse || old.xs.toString() != xs.toString();
}
