import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';

/// Small aviation details shared with the website: each one uses a different
/// mechanic (split-flap board, runway, flight clock, holding pattern, boarding pass).
/// All of them respect the phone's "remove animations" setting.

bool _reduceMotion(BuildContext context) => PPMotion.reduced(context);

// ---------------------------------------------------------------------------
// Navigation chart background (sign-in)
// ---------------------------------------------------------------------------

class NavChartBackground extends StatelessWidget {
  final Widget child;
  const NavChartBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Stack(children: [
      Positioned.fill(child: ColoredBox(color: c.bg)),
      Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _ChartPainter(c.line, c.accent, c.muted)))),
      Positioned.fill(child: child),
    ]);
  }
}

class _ChartPainter extends CustomPainter {
  final Color line;
  final Color accent;
  final Color label;
  _ChartPainter(this.line, this.accent, this.label);

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = line.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    const step = 64.0;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    // Compass rose, top right.
    final rc = Offset(size.width - 56, 86);
    final rose = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(rc, 40, rose);
    canvas.drawCircle(rc, 27, rose);
    final star = Path();
    for (var i = 0; i < 4; i++) {
      final a = i * math.pi / 2 - math.pi / 2;
      final tip = rc + Offset(math.cos(a), math.sin(a)) * 50;
      final l = rc + Offset(math.cos(a - math.pi / 4), math.sin(a - math.pi / 4)) * 5;
      final r = rc + Offset(math.cos(a + math.pi / 4), math.sin(a + math.pi / 4)) * 5;
      star
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(l.dx, l.dy)
        ..lineTo(rc.dx, rc.dy)
        ..lineTo(r.dx, r.dy)
        ..close();
    }
    canvas.drawPath(star, Paint()..color = line);
    final n = TextPainter(
      text: TextSpan(text: 'N', style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 11, color: label)),
      textDirection: TextDirection.ltr,
    )..layout();
    n.paint(canvas, rc + Offset(-n.width / 2, -66));
    // Dashed flight path with two waypoints.
    final path = Path()
      ..moveTo(-20, size.height * 0.88)
      ..cubicTo(size.width * 0.25, size.height * 0.78, size.width * 0.35, size.height * 0.92, size.width * 0.5, size.height * 0.72)
      ..cubicTo(size.width * 0.7, size.height * 0.46, size.width * 0.82, size.height * 0.5, size.width + 20, size.height * 0.30);
    final dash = Paint()
      ..color = accent.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 14) {
        canvas.drawPath(m.extractPath(d, math.min(d + 7, m.length)), dash);
      }
    }
    void wp(Offset p, String t) {
      canvas.drawCircle(p, 4, Paint()..color = accent.withValues(alpha: 0.6));
      final tp = TextPainter(
        text: TextSpan(text: t, style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 10, color: label.withValues(alpha: 0.8), letterSpacing: 0.8)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p + const Offset(8, -14));
    }

    wp(Offset(size.width * 0.5, size.height * 0.72), 'PAPER 1');
    wp(Offset(size.width * 0.84, size.height * 0.44), 'PAPER 2');
  }

  @override
  bool shouldRepaint(_ChartPainter old) => old.line != line || old.accent != accent || old.label != label;
}

// ---------------------------------------------------------------------------
// Boarding-pass pieces
// ---------------------------------------------------------------------------

/// "From STUCK → To SURE" with a plane flying the arc once.
class RouteArc extends StatefulWidget {
  final String from;
  final String fromSub;
  final String to;
  final String toSub;
  const RouteArc({super.key, required this.from, required this.fromSub, required this.to, required this.toSub});

  @override
  State<RouteArc> createState() => _RouteArcState();
}

class _RouteArcState extends State<RouteArc> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduceMotion(context)) {
      _a.value = 1;
    } else if (!_a.isAnimating && _a.value == 0) {
      _a.forward();
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    Widget port(String small, String big, String sub, CrossAxisAlignment al) => Column(crossAxisAlignment: al, children: [
          Text(small.toUpperCase(), style: PPType.mono(context, size: 10.5, color: c.muted)),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: al == CrossAxisAlignment.end ? Alignment.centerRight : Alignment.centerLeft,
            child: Text(big, maxLines: 1, style: PPType.display(context, size: 30, weight: FontWeight.w700)),
          ),
          Text(sub, textAlign: al == CrossAxisAlignment.end ? TextAlign.right : TextAlign.left, style: PPType.body(context, size: 12, color: c.muted, height: 1.25)),
        ]);
    return Semantics(
      label: 'From ${widget.from}, ${widget.fromSub}, to ${widget.to}, ${widget.toSub}',
      excludeSemantics: true,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(flex: 4, child: port('From', widget.from, widget.fromSub, CrossAxisAlignment.start)),
        Expanded(
          flex: 3,
          child: Padding(
            padding: const EdgeInsets.only(top: 14),
            child: SizedBox(
              height: 40,
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _a,
                  builder: (_, __) => CustomPaint(painter: _ArcPainter(PPMotion.easeInOut.transform(_a.value), c.line2, c.accent, c.ink)),
                ),
              ),
            ),
          ),
        ),
        Expanded(flex: 4, child: port('To', widget.to, widget.toSub, CrossAxisAlignment.end)),
      ]),
    );
  }
}

class _ArcPainter extends CustomPainter {
  final double t;
  final Color line;
  final Color accent;
  final Color plane;
  _ArcPainter(this.t, this.line, this.accent, this.plane);

  Offset _at(Size s, double u) {
    final p0 = Offset(2, s.height - 4);
    final p1 = Offset(s.width / 2, -s.height * 0.6);
    final p2 = Offset(s.width - 2, s.height - 4);
    final a = 1 - u;
    return p0 * (a * a) + p1 * (2 * a * u) + p2 * (u * u);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dash = Paint()
      ..color = line
      ..strokeWidth = 1.6;
    for (var u = 0.0; u < 1; u += 0.06) {
      canvas.drawLine(_at(size, u), _at(size, math.min(1, u + 0.03)), dash);
    }
    final trail = Paint()
      ..color = accent
      ..strokeWidth = 2;
    for (var u = 0.0; u < t; u += 0.02) {
      canvas.drawLine(_at(size, u), _at(size, math.min(t, u + 0.02)), trail);
    }
    final p = _at(size, t);
    final ahead = _at(size, math.min(1, t + 0.01));
    final behind = _at(size, math.max(0, t - 0.01));
    final ang = math.atan2(ahead.dy - behind.dy, ahead.dx - behind.dx);
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(ang);
    final body = Path()
      ..moveTo(9, 0)
      ..lineTo(-7, -6)
      ..lineTo(-3, 0)
      ..close();
    final wing = Path()
      ..moveTo(9, 0)
      ..lineTo(-3, 0)
      ..lineTo(-7, 6)
      ..close();
    canvas.drawPath(body, Paint()..color = plane);
    canvas.drawPath(wing, Paint()..color = accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.t != t || old.line != line || old.accent != accent || old.plane != plane;
}

/// Decorative barcode, stable for a given seed.
class Barcode extends StatelessWidget {
  final String seed;
  final double height;
  const Barcode({super.key, this.seed = 'PAPERPILOT', this.height = 34});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ExcludeSemantics(
      child: SizedBox(height: height, width: double.infinity, child: CustomPaint(painter: _BarcodePainter(seed, c.ink))),
    );
  }
}

class _BarcodePainter extends CustomPainter {
  final String seed;
  final Color color;
  _BarcodePainter(this.seed, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    var h = 0;
    for (final u in seed.codeUnits) {
      h = (h * 31 + u) & 0x7fffffff;
    }
    final rnd = math.Random(h);
    final p = Paint()..color = color;
    var x = 0.0;
    while (x < size.width) {
      final w = 1.0 + rnd.nextInt(3);
      if (rnd.nextDouble() > 0.35) canvas.drawRect(Rect.fromLTWH(x, 0, w, size.height), p);
      x += w + 1 + rnd.nextInt(2);
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter old) => old.seed != seed || old.color != color;
}

/// Perforated tear line with notches cut into both edges.
class Perforation extends StatelessWidget {
  final Color notch;
  final bool vertical;
  const Perforation({super.key, required this.notch, this.vertical = false});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final paint = CustomPaint(painter: _PerfPainter(c.line2, notch, vertical));
    return ExcludeSemantics(
      child: vertical ? SizedBox(width: 22, height: double.infinity, child: paint) : SizedBox(height: 22, width: double.infinity, child: paint),
    );
  }
}

class _PerfPainter extends CustomPainter {
  final Color line;
  final Color notch;
  final bool vertical;
  _PerfPainter(this.line, this.notch, this.vertical);
  @override
  void paint(Canvas canvas, Size size) {
    if (vertical) {
      canvas.save();
      canvas.translate(size.width, 0);
      canvas.rotate(math.pi / 2);
      size = Size(size.height, size.width);
    }
    final y = size.height / 2;
    final p = Paint()
      ..color = line
      ..strokeWidth = 1.4;
    for (var x = 16.0; x < size.width - 16; x += 10) {
      canvas.drawLine(Offset(x, y), Offset(x + 5, y), p);
    }
    final n = Paint()..color = notch;
    canvas.drawCircle(Offset(0, y), 11, n);
    canvas.drawCircle(Offset(size.width, y), 11, n);
    if (vertical) canvas.restore();
  }

  @override
  bool shouldRepaint(_PerfPainter old) => old.line != line || old.notch != notch || old.vertical != vertical;
}

// ---------------------------------------------------------------------------
// Split-flap board (exam countdown)
// ---------------------------------------------------------------------------

class SplitFlap extends StatelessWidget {
  final String text;
  final double size;
  /// Colour of the split across each flap; defaults to the page background (right on a light page).
  final Color? line;
  const SplitFlap(this.text, {super.key, this.size = 15, this.line});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final tile = c.dark ? c.surface2 : const Color(0xFF1C1B19);
    final ink = c.dark ? c.ink : const Color(0xFFF3EDE1);
    final border = c.dark ? c.line2 : null;
    final reduce = _reduceMotion(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < text.length; i++) ...[
        if (i > 0) const SizedBox(width: 2),
        _Flap(char: text[i], size: size, tile: tile, ink: ink, line: line ?? c.bg, border: border, reduce: reduce, delay: i * 70),
      ],
    ]);
  }
}

class _Flap extends StatefulWidget {
  final String char;
  final double size;
  final Color tile;
  final Color ink;
  final Color line;
  final Color? border;
  final bool reduce;
  final int delay;
  const _Flap({required this.char, required this.size, required this.tile, required this.ink, required this.line, this.border, required this.reduce, required this.delay});
  @override
  State<_Flap> createState() => _FlapState();
}

class _FlapState extends State<_Flap> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: PPMotion.medium);
  String _shown = ' ';
  Timer? _delayTimer;

  @override
  void initState() {
    super.initState();
    if (widget.reduce) {
      _shown = widget.char;
      _a.value = 1;
    } else {
      _scheduleFlip(widget.char);
    }
  }

  @override
  void didUpdateWidget(_Flap old) {
    super.didUpdateWidget(old);
    if (old.char != widget.char || old.reduce != widget.reduce) {
      _delayTimer?.cancel();
      if (widget.reduce) {
        _shown = widget.char;
        _a.value = 1;
      } else {
        _scheduleFlip(widget.char);
      }
    }
  }

  void _scheduleFlip(String ch) {
    _delayTimer?.cancel();
    _delayTimer = Timer(Duration(milliseconds: widget.delay), () {
      if (!mounted) return;
      _a.value = 0;
      setState(() => _shown = ch);
      _a.forward();
    });
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
    final w = widget.size * 0.95 * scale;
    final h = widget.size * 1.45 * scale;
    return AnimatedBuilder(
      animation: _a,
      builder: (_, __) {
        final t = _a.value;
        return Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: widget.tile,
            borderRadius: BorderRadius.circular(3),
            border: widget.border != null ? Border.all(color: widget.border!) : null,
          ),
          child: Stack(alignment: Alignment.center, children: [
            Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.004)
                ..rotateX((1 - t) * math.pi / 2),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_shown, style: PPType.mono(context, size: widget.size, weight: FontWeight.w700, color: widget.ink).copyWith(height: 1)),
              ),
            ),
            Positioned(left: 0, right: 0, top: h / 2 - 0.5, child: Container(height: 1, color: widget.line.withValues(alpha: 0.7))),
          ]),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Runway progress (Getting started)
// ---------------------------------------------------------------------------

class RunwayProgress extends StatelessWidget {
  final int done;
  final int total;
  const RunwayProgress({super.key, required this.done, required this.total});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final t = total <= 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    return Semantics(
      label: '$done of $total done',
      excludeSemantics: true,
      child: SizedBox(
        height: 30,
        child: RepaintBoundary(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: t),
            duration: PPMotion.of(context, PPMotion.hero),
            curve: PPMotion.easeOut,
            builder: (_, v, __) => CustomPaint(painter: _RunwayPainter(v, total, c)),
          ),
        ),
      ),
    );
  }
}

class _RunwayPainter extends CustomPainter {
  final double t;
  final int stops;
  final PPColors c;
  _RunwayPainter(this.t, this.stops, this.c);
  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 28 || size.height <= 12) return;
    final strip = RRect.fromRectAndRadius(Rect.fromLTWH(0, 6, size.width, size.height - 12), const Radius.circular(4));
    canvas.drawRRect(strip, Paint()..color = c.surface2);
    final y = size.height / 2;
    const startX = 18.0;
    final endX = size.width - 18.0;
    final clampedT = t.clamp(0.0, 1.0);
    final px = startX + (endX - startX) * clampedT;
    // Remaining centreline dashes ONLY ahead of the plane nose (matching web .lp-top-track:
    // no grey track behind or underneath the orange line or plane).
    final cl = Paint()
      ..color = c.line2
      ..strokeWidth = 2;
    for (var x = math.max(startX, px + 12.0); x < endX; x += 16) {
      final segEnd = math.min(endX, x + 8);
      if (segEnd > x) canvas.drawLine(Offset(x, y), Offset(segEnd, y), cl);
    }
    // Threshold bars at both ends.
    final th = Paint()..color = c.line2;
    for (var i = 0; i < 3; i++) {
      canvas.drawRect(Rect.fromLTWH(4, 9 + i * 4.0, 7, 2), th);
      canvas.drawRect(Rect.fromLTWH(size.width - 11, 9 + i * 4.0, 7, 2), th);
    }
    // Lights at each task, inset inside [20, width - 20] clear of the threshold bars.
    final lightStart = math.min(20.0, size.width / 2);
    final lightSpan = math.max(0.0, size.width - 40.0);
    for (var i = 1; i <= stops; i++) {
      final x = lightStart + lightSpan * i / stops;
      final lit = t * stops >= i - 0.001;
      canvas.drawCircle(Offset(x, 6), 2.6, Paint()..color = lit ? c.ok : c.line2);
      canvas.drawCircle(Offset(x, size.height - 6), 2.6, Paint()..color = lit ? c.ok : c.line2);
    }
    // Rolled distance stops cleanly at the plane's tail notch so it never pokes through the plane.
    final trailEnd = px - 5.0;
    if (trailEnd > startX) {
      canvas.drawLine(
        Offset(startX, y),
        Offset(trailEnd, y),
        Paint()
          ..color = c.accent
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.save();
    canvas.translate(px, y);
    final body = Path()
      ..moveTo(10, 0)
      ..lineTo(-8, -7)
      ..lineTo(-3, 0)
      ..close();
    final wing = Path()
      ..moveTo(10, 0)
      ..lineTo(-3, 0)
      ..lineTo(-8, 7)
      ..close();
    canvas.drawPath(body, Paint()..color = c.ink);
    canvas.drawPath(wing, Paint()..color = c.accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RunwayPainter old) => old.t != t || old.stops != stops || old.c != c;
}

// ---------------------------------------------------------------------------
// DEP → ARR flight clock (timed papers)
// ---------------------------------------------------------------------------

class FlightClock extends StatelessWidget {
  final DateTime departed;
  final Duration length;
  final Duration elapsed;
  const FlightClock({super.key, required this.departed, required this.length, required this.elapsed});

  static String _hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final arr = departed.add(length);
    final t = length.inSeconds == 0 ? 0.0 : (elapsed.inSeconds / length.inSeconds).clamp(0.0, 1.0);
    final left = length - elapsed;
    final late = left.isNegative;
    final mins = left.abs().inMinutes;
    final secs = left.abs().inSeconds % 60;
    return Semantics(
      label: late ? 'Over time by $mins minutes' : '$mins minutes $secs seconds left, hand in at ${_hm(arr)}',
      excludeSemantics: true,
      child: Row(children: [
        Text('DEP ${_hm(departed)}', style: PPType.mono(context, size: 11, color: c.muted)),
        const SizedBox(width: 8),
        Expanded(
          child: RepaintBoundary(
            child: SizedBox(height: 18, child: CustomPaint(painter: _ClockLinePainter(t, c.line2, late ? c.bad : c.accent, c.ink))),
          ),
        ),
        const SizedBox(width: 8),
        Text('ARR ${_hm(arr)}', style: PPType.mono(context, size: 11, color: late ? c.bad : c.muted)),
      ]),
    );
  }
}

class _ClockLinePainter extends CustomPainter {
  final double t;
  final Color line;
  final Color fill;
  final Color plane;
  _ClockLinePainter(this.t, this.line, this.fill, this.plane);
  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 12 || size.height <= 0) return;
    final y = size.height / 2;
    final px = size.width * t.clamp(0.0, 1.0);
    final planeX = px.clamp(8.0, math.max(8.0, size.width - 8.0)).toDouble();
    // Draw remaining grey dashes ONLY ahead of the plane nose (never behind/under the orange track).
    final p = Paint()
      ..color = line
      ..strokeWidth = 1.4;
    for (var x = planeX + 10.0; x < size.width; x += 8) {
      final segEnd = math.min(size.width, x + 4);
      if (segEnd > x) canvas.drawLine(Offset(x, y), Offset(segEnd, y), p);
    }
    final trailEnd = planeX - 3.0;
    if (trailEnd > 0) {
      canvas.drawLine(
        Offset(0, y),
        Offset(trailEnd, y),
        Paint()
          ..color = fill
          ..strokeWidth = 2.4,
      );
    }
    canvas.save();
    canvas.translate(planeX, y);
    final body = Path()
      ..moveTo(8, 0)
      ..lineTo(-6, -5)
      ..lineTo(-2, 0)
      ..close();
    final wing = Path()
      ..moveTo(8, 0)
      ..lineTo(-2, 0)
      ..lineTo(-6, 5)
      ..close();
    canvas.drawPath(body, Paint()..color = plane);
    canvas.drawPath(wing, Paint()..color = fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ClockLinePainter old) => old.t != t || old.fill != fill || old.line != line || old.plane != plane;
}

// ---------------------------------------------------------------------------
// Holding pattern (nothing due)
// ---------------------------------------------------------------------------

class HoldingPattern extends StatefulWidget {
  final double height;
  const HoldingPattern({super.key, this.height = 110});
  @override
  State<HoldingPattern> createState() => _HoldingPatternState();
}

class _HoldingPatternState extends State<HoldingPattern> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(seconds: 7));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduceMotion(context)) {
      _a.stop();
      _a.value = 0.15;
    } else if (!_a.isAnimating) {
      _a.repeat();
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _a,
            builder: (_, __) => CustomPaint(painter: _HoldingPainter(_a.value, c.line2, c.accent, c.ink)),
          ),
        ),
      ),
    );
  }
}

class _HoldingPainter extends CustomPainter {
  final double t;
  final Color line;
  final Color accent;
  final Color plane;
  _HoldingPainter(this.t, this.line, this.accent, this.plane);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 20 || size.height < 20) return;
    // A racetrack (two straights, two half circles) centred in the box.
    final w = math.min(size.width * 0.7, 260.0);
    final r = math.min(math.min(size.height * 0.32, 34.0), w / 2 - 1);
    if (r <= 1) return;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final straight = math.max(0.0, w - 2 * r);
    final track = Path()
      ..moveTo(cx - straight / 2, cy - r)
      ..lineTo(cx + straight / 2, cy - r)
      ..arcToPoint(Offset(cx + straight / 2, cy + r), radius: Radius.circular(r))
      ..lineTo(cx - straight / 2, cy + r)
      ..arcToPoint(Offset(cx - straight / 2, cy - r), radius: Radius.circular(r));
    final dash = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final metrics = track.computeMetrics().toList();
    if (metrics.isEmpty || metrics.first.length <= 0) return;
    final metric = metrics.first;
    for (var d = 0.0; d < metric.length; d += 12) {
      canvas.drawPath(metric.extractPath(d, math.min(d + 6, metric.length)), dash);
    }
    // Holding fix.
    canvas.drawCircle(Offset(cx + straight / 2, cy + r), 4, Paint()..color = accent);
    final pos = metric.getTangentForOffset(metric.length * t.clamp(0.0, 1.0));
    if (pos == null) return;
    canvas.save();
    canvas.translate(pos.position.dx, pos.position.dy);
    canvas.rotate(-pos.angle);
    final body = Path()
      ..moveTo(10, 0)
      ..lineTo(-8, -7)
      ..lineTo(-3, 0)
      ..close();
    final wing = Path()
      ..moveTo(10, 0)
      ..lineTo(-3, 0)
      ..lineTo(-8, 7)
      ..close();
    canvas.drawPath(body, Paint()..color = plane);
    canvas.drawPath(wing, Paint()..color = accent);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HoldingPainter old) => old.t != t || old.line != line || old.accent != accent || old.plane != plane;
}

// ---------------------------------------------------------------------------
// Notebook → reader opening (Notes shelf)
// ---------------------------------------------------------------------------

/// Three beats, like the website: the cover swings open in place, the page grows
/// into the reader's page, then dissolves into the reader. Plain fade when there is
/// no starting rectangle or animations are turned off.
Route<T> notebookOpenRoute<T>({required WidgetBuilder builder, Rect? from, required Color cover, required Color page}) {
  return PageRouteBuilder<T>(
    transitionDuration: PPMotion.hero,
    reverseTransitionDuration: PPMotion.long,
    pageBuilder: (ctx, _, __) => builder(ctx),
    transitionsBuilder: (ctx, anim, _, child) {
      if (from == null || PPMotion.reduced(ctx)) return FadeTransition(opacity: anim, child: child);
      final readerOpacity = CurvedAnimation(parent: anim, curve: const Interval(0.72, 1.0, curve: PPMotion.easeOut));
      final pageOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
        CurvedAnimation(parent: anim, curve: const Interval(0.84, 1.0, curve: PPMotion.easeOut)),
      );
      final coverOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
        CurvedAnimation(parent: anim, curve: const Interval(0.40, 0.52, curve: PPMotion.easeOut)),
      );
      return Stack(children: [
        Positioned.fill(child: FadeTransition(opacity: readerOpacity, child: child)),
        AnimatedBuilder(
          animation: anim,
          builder: (context, _) {
            final t = anim.value;
            double seg(double a, double b, [Curve curve = PPMotion.easeInOut]) => curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));
            final full = Offset.zero & MediaQuery.sizeOf(context);
            final grow = seg(0.32, 0.82, PPMotion.easeInOut);
            final pageRect = Rect.lerp(from, full, grow)!;
            final open = seg(0.0, 0.42);
            final showPage = pageOpacity.value > 0;
            final showCover = coverOpacity.value > 0;
            return Stack(children: [
              if (showPage)
                Positioned.fromRect(
                  rect: pageRect,
                  child: FadeTransition(
                    opacity: pageOpacity,
                    child: Container(
                      decoration: BoxDecoration(
                        color: page,
                        borderRadius: BorderRadius.circular(10 * (1 - grow)),
                        boxShadow: [BoxShadow(color: const Color(0xFF000000).withValues(alpha: 0.18 * (1 - grow)), blurRadius: 14)],
                      ),
                    ),
                  ),
                ),
              if (showCover)
                Positioned.fromRect(
                  rect: from,
                  child: FadeTransition(
                    opacity: coverOpacity,
                    child: Transform(
                      alignment: Alignment.centerLeft,
                      transform: Matrix4.identity()
                        ..setEntry(3, 2, 0.0012)
                        ..rotateY(-open * math.pi * 0.55),
                      child: Container(decoration: BoxDecoration(color: cover, borderRadius: BorderRadius.circular(6))),
                    ),
                  ),
                ),
            ]);
          },
        ),
      ]);
    },
  );
}
