import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../theme/tokens.dart';

/// Interactive boarding-pass ticket card with pixel-by-pixel horizontal perforation tearing,
/// realistic damped gravity pendulum swing when released midway, continuation from the exact
/// stopped pixel, clean regeneration on refresh/tab-change, and detach navigation on full tear.
class TearableBoardingPass extends StatefulWidget {
  final Widget topContent;
  final Widget stubContent;
  final VoidCallback onTearComplete;
  final int resetGeneration;

  const TearableBoardingPass({
    super.key,
    required this.topContent,
    required this.stubContent,
    required this.onTearComplete,
    this.resetGeneration = 0,
  });

  @override
  State<TearableBoardingPass> createState() => _TearableBoardingPassState();
}

class _TearableBoardingPassState extends State<TearableBoardingPass> with TickerProviderStateMixin {
  double _cardW = 320.0;
  double _tearPx = 0.0;
  double _tearProgress = 0.0; // 0.0 (intact) .. 1.0 (fully torn)
  bool _tearFromLeft = true;
  bool _directionLocked = false;
  bool _dragging = false;
  int _lastHapticStep = 0;

  // Damped gravity pendulum physics around the remaining untorn hinge
  double _angle = 0.0;
  double _angVel = 0.0;
  Duration? _lastTick;
  late final Ticker _pendulumTicker;

  // Subtle ambient mica glow behind the ticket (matches web #ppNextUp)
  late final AnimationController _micaCtl;

  // Full tear detach-and-fall animation
  bool _detaching = false;
  bool _detached = false;
  late final AnimationController _detachCtl;
  double _detachStartAngle = 0.0;

  @override
  void initState() {
    super.initState();
    _pendulumTicker = createTicker(_onPhysicsTick);
    _micaCtl = AnimationController(vsync: this, duration: const Duration(seconds: 24))..repeat();
    _detachCtl = AnimationController(vsync: this, duration: const Duration(milliseconds: 280))
      ..addListener(() {
        if (mounted) setState(() {});
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() {
            _detaching = false;
            _detached = true;
          });
          widget.onTearComplete();
        }
      });
  }

  @override
  void didUpdateWidget(covariant TearableBoardingPass oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetGeneration != widget.resetGeneration) {
      _resetTicket();
    }
  }

  @override
  void dispose() {
    _pendulumTicker.dispose();
    _micaCtl.dispose();
    _detachCtl.dispose();
    super.dispose();
  }

  void _resetTicket() {
    _pendulumTicker.stop();
    _detachCtl.stop();
    _detachCtl.value = 0.0;
    _lastTick = null;
    if (!mounted) return;
    setState(() {
      _tearPx = 0.0;
      _tearProgress = 0.0;
      _directionLocked = false;
      _dragging = false;
      _lastHapticStep = 0;
      _angle = 0.0;
      _angVel = 0.0;
      _detaching = false;
      _detached = false;
    });
  }

  /// Physical equilibrium droop angle (radians) under downward gravity for the torn fraction.
  /// Left-to-right tear -> hinge on right -> left end drops -> negative (CCW) rotation.
  /// Right-to-left tear -> hinge on left -> right end drops -> positive (CW) rotation.
  double get _eqAngle {
    if (_tearProgress <= 0.005) return 0.0;
    final dir = _tearFromLeft ? -1.0 : 1.0;
    return dir * (0.045 + 0.68 * math.pow(_tearProgress.clamp(0.0, 1.0), 1.52));
  }

  void _startPendulum() {
    _lastTick = null;
    if (!_pendulumTicker.isActive) {
      _pendulumTicker.start();
    }
  }

  void _onPhysicsTick(Duration elapsed) {
    if (!mounted || _dragging || _detaching || _detached) {
      _pendulumTicker.stop();
      _lastTick = null;
      return;
    }
    if (_lastTick == null) {
      _lastTick = elapsed;
      return;
    }
    final dt = ((elapsed - _lastTick!).inMicroseconds / 1e6).clamp(0.001, 0.032);
    _lastTick = elapsed;

    final eq = _eqAngle;
    // Shorter remaining untorn seam = lower stiffness / deeper heavier gravity sway
    final omega0 = 6.2 + (1.0 - _tearProgress) * 4.4;
    const damping = 2.4;
    final accel = -(omega0 * omega0) * math.sin(_angle - eq) - damping * _angVel;
    _angVel += accel * dt;
    _angle = (_angle + _angVel * dt).clamp(-1.05, 1.05);

    if (_angVel.abs() < 0.003 && (_angle - eq).abs() < 0.0025) {
      _angle = eq;
      _angVel = 0.0;
      _pendulumTicker.stop();
      _lastTick = null;
    }
    setState(() {});
  }

  void _onDragStart(DragStartDetails d) {
    if (_detaching || _detached) return;
    _pendulumTicker.stop();
    _lastTick = null;
    setState(() => _dragging = true);
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_detaching || _detached || _cardW < 40) return;
    final dx = d.delta.dx;
    if (!_directionLocked && dx.abs() > 1.2) {
      _directionLocked = true;
      _tearFromLeft = dx >= 0;
    }
    if (!_directionLocked) return;

    // Monotonic pixel-by-pixel tear along the chosen seam direction
    final deltaAlong = _tearFromLeft ? dx : -dx;
    final nextPx = (_tearPx + math.max(0.0, deltaAlong)).clamp(0.0, _cardW);
    final nextProgress = (nextPx / _cardW).clamp(0.0, 1.0);

    // Subtle tactile paper-tooth haptic ticks every ~10% ripped
    final step = (nextProgress * 10).floor();
    if (step > _lastHapticStep && step < 10) {
      _lastHapticStep = step;
      HapticFeedback.selectionClick();
    }

    // While dragging, stub angles naturally along the tear pull + slight vertical hand pull
    final dir = _tearFromLeft ? -1.0 : 1.0;
    final pullAngle = _eqAngle * 0.85 + dir * (d.delta.dy * 0.0035);
    setState(() {
      _tearPx = nextPx;
      _tearProgress = nextProgress;
      _angle = (_angle * 0.55 + pullAngle * 0.45).clamp(-0.95, 0.95);
    });

    if (_tearProgress >= 0.94) {
      _triggerDetach();
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (_detaching || _detached) return;
    _dragging = false;
    final vx = d.velocity.pixelsPerSecond.dx;
    final velAlong = _tearFromLeft ? vx : -vx;

    if (_tearProgress >= 0.86 || (_tearProgress >= 0.62 && velAlong > 420)) {
      _triggerDetach();
      return;
    }

    if (_tearProgress <= 0.025) {
      // Tiny accidental brush — keep intact
      setState(() {
        _tearPx = 0.0;
        _tearProgress = 0.0;
        _directionLocked = false;
        _angle = 0.0;
        _angVel = 0.0;
      });
      return;
    }

    // Released midway: preserve exact torn pixel & release into damped gravity pendulum swing!
    final dir = _tearFromLeft ? -1.0 : 1.0;
    final kick = dir * (0.85 + (velAlong.abs() / 900.0).clamp(0.0, 2.2));
    _angVel = kick;
    _startPendulum();
  }

  void _triggerDetach() {
    if (_detaching || _detached) return;
    _pendulumTicker.stop();
    HapticFeedback.mediumImpact();
    setState(() {
      _dragging = false;
      _tearProgress = 1.0;
      _tearPx = _cardW;
      _detaching = true;
      _detachStartAngle = _angle;
    });
    _detachCtl.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return RepaintBoundary(
      child: LayoutBuilder(builder: (context, cons) {
        final w = cons.maxWidth.isFinite ? cons.maxWidth : 340.0;
        if ((w - _cardW).abs() > 0.5) {
          _cardW = w;
          _tearPx = _tearProgress * _cardW;
        }

        const notchR = 11.0;
        final ripX = _tearFromLeft ? (_tearProgress * w) : ((1.0 - _tearProgress) * w);
        final hingeX = _tearFromLeft
            ? (ripX + (w - ripX) * 0.22).clamp(w * 0.14, w - notchR - 2)
            : (ripX - ripX * 0.22).clamp(notchR + 2, w * 0.86);

        final detachT = _detaching ? Curves.easeInCubic.transform(_detachCtl.value) : 0.0;
        final dir = _tearFromLeft ? -1.0 : 1.0;

        final reducedMotion = MediaQuery.disableAnimationsOf(context);
        if (reducedMotion && _micaCtl.isAnimating) {
          _micaCtl.stop();
        } else if (!reducedMotion && !_micaCtl.isAnimating) {
          _micaCtl.repeat();
        }

        // Top ticket body (always stays anchored; bottom seam rips pixel-by-pixel; subtle mica glow behind text)
        final topPiece = CustomPaint(
          foregroundPainter: _TicketEdgePainter(
            isTop: true,
            borderColor: c.line,
            dashColor: c.line2,
            accentColor: c.accent,
            tearProgress: _tearProgress,
            tearFromLeft: _tearFromLeft,
            notchR: notchR,
          ),
          child: ClipPath(
            clipper: _TicketHalfClipper(
              isTop: true,
              tearProgress: _tearProgress,
              tearFromLeft: _tearFromLeft,
              notchR: notchR,
            ),
            child: ColoredBox(
              color: c.paper,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _micaCtl,
                        builder: (context, _) => CustomPaint(
                          painter: _TicketMicaPainter(
                            phase: reducedMotion ? 0.0 : _micaCtl.value * math.pi * 2,
                            accent: c.accent,
                            paper: c.paper,
                            dark: c.dark,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: notchR),
                    child: widget.topContent,
                  ),
                ],
              ),
            ),
          ),
        );

        // Lower detachable stub (pivots around remaining untorn hinge under gravity)
        Widget stubPiece;
        if (_detached) {
          stubPiece = const SizedBox(height: 8);
        } else {
          final isTorn = _tearProgress > 0.005;
          final activeAngle = _detaching ? (_detachStartAngle + dir * 0.45 * detachT) : _angle;
          final fallDx = _detaching ? (-dir * 18.0 * detachT) : 0.0;
          final fallDy = _detaching ? (105.0 * detachT * detachT) : (isTorn ? 1.5 * _tearProgress : 0.0);
          final stubOpacity = _detaching ? (1.0 - detachT).clamp(0.0, 1.0) : 1.0;

          final m = Matrix4.identity()
            ..translateByDouble(hingeX + fallDx, fallDy, 0.0, 1.0)
            ..rotateZ(activeAngle)
            ..translateByDouble(-hingeX, 0.0, 0.0, 1.0);

          stubPiece = Opacity(
            opacity: stubOpacity,
            child: Transform(
              transform: m,
              alignment: Alignment.topLeft,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: _onDragUpdate,
                onHorizontalDragEnd: _onDragEnd,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    boxShadow: isTorn
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: c.dark ? 0.34 : 0.11),
                              blurRadius: 12 * _tearProgress + 4,
                              offset: Offset(0, 6 * _tearProgress + 2),
                            ),
                          ]
                        : const [],
                  ),
                  child: CustomPaint(
                    foregroundPainter: _TicketEdgePainter(
                      isTop: false,
                      borderColor: c.line,
                      dashColor: c.line2,
                      accentColor: c.accent,
                      tearProgress: _tearProgress,
                      tearFromLeft: _tearFromLeft,
                      notchR: notchR,
                    ),
                    child: ClipPath(
                      clipper: _TicketHalfClipper(
                        isTop: false,
                        tearProgress: _tearProgress,
                        tearFromLeft: _tearFromLeft,
                        notchR: notchR,
                      ),
                      child: Container(
                        color: c.paper,
                        padding: const EdgeInsets.only(top: notchR),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Subtle tactile tear cue right beneath the perforation
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                              child: Row(children: [
                                Icon(
                                  Icons.content_cut_rounded,
                                  size: 11,
                                  color: isTorn ? c.accent : c.muted.withValues(alpha: 0.7),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  isTorn
                                      ? '${(_tearProgress * 100).round()}% torn · keep sliding'
                                      : 'Slide to tear',
                                  style: PPType.mono(
                                    context,
                                    size: 9.5,
                                    color: isTorn ? c.accent : c.muted.withValues(alpha: 0.8),
                                  ),
                                ),
                              ]),
                            ),
                            widget.stubContent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        // Extra bottom breathing room when stub is hanging at an angle so it never clips siblings
        final swingPad = (!_detached && _tearProgress > 0.05) ? (28.0 * _tearProgress) : 0.0;

        return Padding(
          padding: EdgeInsets.only(bottom: swingPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: _onDragUpdate,
                onHorizontalDragEnd: _onDragEnd,
                child: topPiece,
              ),
              stubPiece,
            ],
          ),
        );
      }),
    );
  }
}

/// Builds exact ticket-half silhouette with rounded outer corners, side semicircle cutouts,
/// and pixel-accurate serrated sawtooth tear edge along the ripped portion of the seam.
Path _buildTicketHalfPath(
  Size size, {
  required bool isTop,
  required double tearProgress,
  required bool tearFromLeft,
  required double notchR,
}) {
  final w = size.width;
  final h = size.height;
  const r = 20.0;
  final p = Path();
  final seamLeft = notchR;
  final seamRight = math.max(seamLeft, w - notchR);
  final seamLen = math.max(1.0, seamRight - seamLeft);
  final ripX = tearFromLeft ? (seamLeft + tearProgress * seamLen) : (seamRight - tearProgress * seamLen);

  void addSeamLeftToRight(double yBase, bool zigDown) {
    const toothW = 6.0;
    const toothAmp = 2.3;
    var x = seamLeft;
    var up = false;
    while (x < seamRight) {
      final nx = math.min(seamRight, x + toothW);
      final midX = (x + nx) * 0.5;
      final isTornSegment = tearProgress > 0.005 && (tearFromLeft ? (midX <= ripX) : (midX >= ripX));
      if (isTornSegment) {
        final peakY = yBase + (zigDown ? (up ? toothAmp : -toothAmp * 0.35) : (up ? -toothAmp : toothAmp * 0.35));
        p.lineTo(midX, peakY);
        p.lineTo(nx, yBase);
        up = !up;
      } else {
        p.lineTo(nx, yBase);
      }
      x = nx;
    }
  }

  void addSeamRightToLeft(double yBase, bool zigUp) {
    const toothW = 6.0;
    const toothAmp = 2.3;
    var x = seamRight;
    var up = false;
    while (x > seamLeft) {
      final nx = math.max(seamLeft, x - toothW);
      final midX = (x + nx) * 0.5;
      final isTornSegment = tearProgress > 0.005 && (tearFromLeft ? (midX <= ripX) : (midX >= ripX));
      if (isTornSegment) {
        final peakY = yBase + (zigUp ? (up ? -toothAmp : toothAmp * 0.35) : (up ? toothAmp : -toothAmp * 0.35));
        p.lineTo(midX, peakY);
        p.lineTo(nx, yBase);
        up = !up;
      } else {
        p.lineTo(nx, yBase);
      }
      x = nx;
    }
  }

  if (isTop) {
    p.moveTo(0, r);
    p.quadraticBezierTo(0, 0, r, 0);
    p.lineTo(w - r, 0);
    p.quadraticBezierTo(w, 0, w, r);
    p.lineTo(w, math.max(r, h - notchR));
    // Right semicircle cutout (upper half)
    p.arcToPoint(
      Offset(seamRight, h),
      radius: Radius.circular(notchR),
      clockwise: false,
    );
    addSeamRightToLeft(h, true);
    // Left semicircle cutout (upper half)
    p.arcToPoint(
      Offset(0, math.max(r, h - notchR)),
      radius: Radius.circular(notchR),
      clockwise: false,
    );
    p.close();
  } else {
    p.moveTo(0, notchR);
    // Left semicircle cutout (lower half)
    p.arcToPoint(
      Offset(seamLeft, 0),
      radius: Radius.circular(notchR),
      clockwise: false,
    );
    addSeamLeftToRight(0, true);
    // Right semicircle cutout (lower half)
    p.arcToPoint(
      Offset(w, notchR),
      radius: Radius.circular(notchR),
      clockwise: false,
    );
    p.lineTo(w, math.max(notchR, h - r));
    p.quadraticBezierTo(w, h, w - r, h);
    p.lineTo(r, h);
    p.quadraticBezierTo(0, h, 0, math.max(notchR, h - r));
    p.close();
  }
  return p;
}

class _TicketHalfClipper extends CustomClipper<Path> {
  final bool isTop;
  final double tearProgress;
  final bool tearFromLeft;
  final double notchR;

  const _TicketHalfClipper({
    required this.isTop,
    required this.tearProgress,
    required this.tearFromLeft,
    required this.notchR,
  });

  @override
  Path getClip(Size size) => _buildTicketHalfPath(
        size,
        isTop: isTop,
        tearProgress: tearProgress,
        tearFromLeft: tearFromLeft,
        notchR: notchR,
      );

  @override
  bool shouldReclip(covariant _TicketHalfClipper old) =>
      old.isTop != isTop ||
      (old.tearProgress - tearProgress).abs() > 0.0005 ||
      old.tearFromLeft != tearFromLeft;
}

class _TicketEdgePainter extends CustomPainter {
  final bool isTop;
  final Color borderColor;
  final Color dashColor;
  final Color accentColor;
  final double tearProgress;
  final bool tearFromLeft;
  final double notchR;

  const _TicketEdgePainter({
    required this.isTop,
    required this.borderColor,
    required this.dashColor,
    required this.accentColor,
    required this.tearProgress,
    required this.tearFromLeft,
    required this.notchR,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const r = 20.0;
    final seamLeft = notchR;
    final seamRight = math.max(seamLeft, w - notchR);
    final seamLen = math.max(1.0, seamRight - seamLeft);
    final ripX = tearFromLeft ? (seamLeft + tearProgress * seamLen) : (seamRight - tearProgress * seamLen);

    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Outer perimeter border (skip the intact horizontal seam so the perforation dashes shine cleanly)
    final outer = Path();
    if (isTop) {
      outer.moveTo(seamLeft, h);
      outer.arcToPoint(Offset(0, math.max(r, h - notchR)), radius: Radius.circular(notchR), clockwise: false);
      outer.lineTo(0, r);
      outer.quadraticBezierTo(0, 0, r, 0);
      outer.lineTo(w - r, 0);
      outer.quadraticBezierTo(w, 0, w, r);
      outer.lineTo(w, math.max(r, h - notchR));
      outer.arcToPoint(Offset(seamRight, h), radius: Radius.circular(notchR), clockwise: false);
    } else {
      outer.moveTo(seamRight, 0);
      outer.arcToPoint(Offset(w, notchR), radius: Radius.circular(notchR), clockwise: false);
      outer.lineTo(w, math.max(notchR, h - r));
      outer.quadraticBezierTo(w, h, w - r, h);
      outer.lineTo(r, h);
      outer.quadraticBezierTo(0, h, 0, math.max(notchR, h - r));
      outer.lineTo(0, notchR);
      outer.arcToPoint(Offset(seamLeft, 0), radius: Radius.circular(notchR), clockwise: false);
    }
    canvas.drawPath(outer, borderPaint);

    // Draw perforation dashes on the INTACT portion (only from top piece so dashes don't double-draw)
    if (isTop && tearProgress < 0.995) {
      final dashPaint = Paint()
        ..color = dashColor
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      final startX = tearFromLeft ? math.max(seamLeft + 4, ripX + 2) : (seamLeft + 4);
      final endX = tearFromLeft ? (seamRight - 4) : math.min(seamRight - 4, ripX - 2);
      for (double x = startX; x < endX; x += 9.0) {
        canvas.drawLine(Offset(x, h - 0.5), Offset(math.min(x + 4.8, endX), h - 0.5), dashPaint);
      }
      // Tiny glowing tear-front stress marker right at the active rip pixel
      if (tearProgress > 0.01 && tearProgress < 0.98) {
        canvas.drawCircle(
          Offset(ripX.clamp(seamLeft, seamRight), h - 0.5),
          2.6,
          Paint()..color = accentColor,
        );
      }
    }

    // Highlight the freshly torn sawtooth edge subtly so the physical rip reads crisp
    if (tearProgress > 0.005) {
      final tearPaint = Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05;
      final yBase = isTop ? h : 0.0;
      const toothW = 6.0;
      const toothAmp = 2.3;
      final tPath = Path();
      final fromX = tearFromLeft ? seamLeft : ripX.clamp(seamLeft, seamRight);
      final toX = tearFromLeft ? ripX.clamp(seamLeft, seamRight) : seamRight;
      if (toX > fromX + 1.0) {
        tPath.moveTo(fromX, yBase);
        var x = fromX;
        var up = false;
        while (x < toX) {
          final nx = math.min(toX, x + toothW);
          final midX = (x + nx) * 0.5;
          final peakY = isTop
              ? yBase + (up ? -toothAmp : toothAmp * 0.35)
              : yBase + (up ? toothAmp : -toothAmp * 0.35);
          tPath.lineTo(midX, peakY);
          tPath.lineTo(nx, yBase);
          up = !up;
          x = nx;
        }
        canvas.drawPath(tPath, tearPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TicketEdgePainter old) =>
      old.isTop != isTop ||
      old.borderColor != borderColor ||
      old.dashColor != dashColor ||
      old.accentColor != accentColor ||
      (old.tearProgress - tearProgress).abs() > 0.0005 ||
      old.tearFromLeft != tearFromLeft;
}

/// Subtle drifting translucent mica blobs behind the top boarding-pass card,
/// keeping text contrast >= 5:1 across Light, Ivory, Midnight, and Plum.
class _TicketMicaPainter extends CustomPainter {
  final double phase;
  final Color accent;
  final Color paper;
  final bool dark;

  const _TicketMicaPainter({
    required this.phase,
    required this.accent,
    required this.paper,
    required this.dark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    final alphaMain = dark ? 0.14 : 0.10;
    final alphaAlt = dark ? 0.10 : 0.07;
    final alt1 = Color.lerp(accent, const Color(0xFF7FA8FF), 0.55)!;
    final alt2 = Color.lerp(accent, const Color(0xFFD7A6FF), 0.6)!;

    void blob(Offset center, double radius, Color col, double alpha) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [col.withValues(alpha: alpha), col.withValues(alpha: 0.0)],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }

    blob(
      Offset(w * (0.82 + 0.07 * math.sin(phase)), h * (0.24 + 0.12 * math.cos(phase))),
      w * 0.44,
      accent,
      alphaMain,
    );
    blob(
      Offset(w * (0.64 + 0.09 * math.cos(phase * 0.8 + 1.2)), h * (0.82 + 0.10 * math.sin(phase * 0.8))),
      w * 0.36,
      alt1,
      alphaAlt,
    );
    blob(
      Offset(w * (0.18 + 0.06 * math.sin(phase * 0.7 + 2.4)), h * (0.16 + 0.08 * math.cos(phase * 0.7))),
      w * 0.30,
      alt2,
      alphaAlt * 0.75,
    );

    // Subtle veil heavier on the left text side so typography stays razor sharp
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            paper.withValues(alpha: dark ? 0.46 : 0.52),
            paper.withValues(alpha: dark ? 0.14 : 0.18),
          ],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _TicketMicaPainter old) =>
      old.phase != phase || old.accent != accent || old.paper != paper || old.dark != dark;
}
