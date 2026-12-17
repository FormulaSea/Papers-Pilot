import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/motion.dart';
import '../theme/tokens.dart';

/// Lightweight, GPU-friendly atmospheric editorial backdrop for PaperPilot's hero pages.
/// Renders a calm time-of-day + active-accent radial mesh and delicate orbital flight arcs
/// inside an isolated `RepaintBoundary` + `IgnorePointer` so foreground text & cards stay
/// 100% crisp, high-contrast, and jank-free across Light, Ivory, and Midnight themes.
class AtmosphericBackdrop extends StatefulWidget {
  final Widget child;
  final bool animate;
  const AtmosphericBackdrop({super.key, required this.child, this.animate = true});

  @override
  State<AtmosphericBackdrop> createState() => _AtmosphericBackdropState();
}

class _AtmosphericBackdropState extends State<AtmosphericBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = PPMotion.reduced(context);
    if (!widget.animate || reduce) {
      if (_ctrl.isAnimating) _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final hour = DateTime.now().hour;
    return Stack(
      fit: StackFit.expand,
      children: [
        IgnorePointer(
          child: RepaintBoundary(
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (_, __) => CustomPaint(
                painter: _AtmospherePainter(
                  c: c,
                  phase: _ctrl.value * math.pi * 2,
                  hour: hour,
                ),
                size: Size.infinite,
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _AtmospherePainter extends CustomPainter {
  final PPColors c;
  final double phase;
  final int hour;

  _AtmospherePainter({required this.c, required this.phase, required this.hour});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    // Choose subtle time-of-day secondary tint that harmonizes with active theme & accent.
    final Color secondaryTint;
    if (hour >= 5 && hour < 12) {
      secondaryTint = c.dark ? const Color(0xFFF59E0B) : const Color(0xFFF97316); // Warm morning glow
    } else if (hour >= 12 && hour < 18) {
      secondaryTint = c.dark ? const Color(0xFF38BDF8) : const Color(0xFF0EA5E9); // Crisp afternoon sky
    } else {
      secondaryTint = c.dark ? const Color(0xFF818CF8) : const Color(0xFF6366F1); // Calm evening indigo
    }

    final dx1 = math.sin(phase) * 18.0;
    final dy1 = math.cos(phase) * 12.0;
    final dx2 = math.cos(phase * 0.7) * 14.0;

    // 1. Primary ambient accent orb (top-right)
    final r1 = math.min(size.width * 0.85, 420.0);
    final center1 = Offset(size.width * 0.84 + dx1, -r1 * 0.18 + dy1);
    final alpha1 = c.dark ? 0.14 : 0.085;
    final p1 = Paint()
      ..shader = RadialGradient(
        colors: [
          c.accent.withValues(alpha: alpha1),
          c.accent.withValues(alpha: alpha1 * 0.35),
          c.accent.withValues(alpha: 0.0),
        ],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(Rect.fromCircle(center: center1, radius: r1));
    canvas.drawCircle(center1, r1, p1);

    // 2. Secondary time-of-day orb (top-left, softer)
    final r2 = math.min(size.width * 0.72, 340.0);
    final center2 = Offset(size.width * 0.10 + dx2, r2 * 0.12 - dy1 * 0.6);
    final alpha2 = c.dark ? 0.09 : 0.055;
    final p2 = Paint()
      ..shader = RadialGradient(
        colors: [
          secondaryTint.withValues(alpha: alpha2),
          secondaryTint.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: center2, radius: r2));
    canvas.drawCircle(center2, r2, p2);

    // 3. Delicate flight-path contour arcs across the upper sky (editorial notebook feel)
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = c.line.withValues(alpha: c.dark ? 0.38 : 0.55);

    final arcOrigin = Offset(size.width * 0.92, -30);
    for (final radius in [140.0, 220.0, 310.0]) {
      canvas.drawArc(
        Rect.fromCircle(center: arcOrigin, radius: radius),
        math.pi * 0.52,
        math.pi * 0.44,
        false,
        arcPaint,
      );
    }

    // 4. Fine subtle dot matrix in top band (notebook paper tactility)
    final dotPaint = Paint()
      ..color = c.muted.withValues(alpha: c.dark ? 0.11 : 0.10)
      ..style = PaintingStyle.fill;
    final topLimit = math.min(size.height * 0.34, 240.0);
    const step = 28.0;
    for (double y = 18; y < topLimit; y += step) {
      final fade = 1.0 - (y / topLimit);
      dotPaint.color = c.muted.withValues(alpha: (c.dark ? 0.11 : 0.10) * fade);
      for (double x = 20; x < size.width - 12; x += step) {
        canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AtmospherePainter old) =>
      old.phase != phase || old.c != c || old.hour != hour;
}

/// Subtle live status pill for Today's hero header (time-of-day flight mood + sync dot).
class FlightMoodPill extends StatelessWidget {
  final String label;
  final Color dotColor;
  const FlightMoodPill({super.key, required this.label, required this.dotColor});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.paper.withValues(alpha: c.dark ? 0.72 : 0.86),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.line),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 6.5,
          height: 6.5,
          decoration: BoxDecoration(
            color: dotColor,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(color: dotColor.withValues(alpha: 0.45), blurRadius: 5)],
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              color: c.ink2,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ]),
    );
  }
}
