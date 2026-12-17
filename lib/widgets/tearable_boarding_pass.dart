import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';

/// Authentic airplane boarding-pass ticket card with mathematically glitch-free
/// outer-corner perforation tearing (ZERO upward overlap into the upper pass),
/// gliding aircraft tear-head, deterministic vector boarding barcode, subtle
/// damped settle on mid-tear release, and clean detach navigation on full tear.
class TearableBoardingPass extends StatefulWidget {
  final Widget topContent;
  final Widget stubContent;
  final VoidCallback onTearComplete;
  final int resetGeneration;
  final String flightCode;
  final String cabinClass;
  final String gateLabel;

  const TearableBoardingPass({
    super.key,
    required this.topContent,
    required this.stubContent,
    required this.onTearComplete,
    this.resetGeneration = 0,
    this.flightCode = 'PP-101',
    this.cabinClass = 'IB',
    this.gateLabel = 'BOARDING',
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

  // Restrained damped gravity hinge strictly pinned to the FAR untorn corner
  // so every pixel of the stub always stays at y' >= 0 (never overlaps the upper pass!)
  double _angle = 0.0;
  double _angVel = 0.0;
  Duration? _lastTick;
  late final Ticker _pendulumTicker;

  // Subtle ambient mica glow behind the boarding pass
  late final AnimationController _micaCtl;
  bool _reducedMotion = false;

  // Full tear detach-and-drop animation
  bool _detaching = false;
  bool _detached = false;
  late final AnimationController _detachCtl;
  late final Animation<double> _detachOpacity;
  double _detachStartAngle = 0.0;

  @override
  void initState() {
    super.initState();
    _pendulumTicker = createTicker(_onPhysicsTick);
    _micaCtl = AnimationController(vsync: this, duration: const Duration(seconds: 26));
    _detachCtl = AnimationController(vsync: this, duration: PPMotion.medium)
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
    _detachOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _detachCtl, curve: PPMotion.easeOut),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = PPMotion.reduced(context);
    if (_reducedMotion) {
      if (_micaCtl.isAnimating) _micaCtl.stop();
    } else if (!_micaCtl.isAnimating) {
      _micaCtl.repeat();
    }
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

  /// Restrained downward peel angle (max ~8.5 deg = 0.148 rad).
  /// Left-to-right tear -> pinned at top-right (w, 0) -> CCW angle <= 0 -> left drops cleanly DOWN.
  /// Right-to-left tear -> pinned at top-left (0, 0) -> CW angle >= 0 -> right drops cleanly DOWN.
  double get _eqAngle {
    if (_tearProgress <= 0.005) return 0.0;
    final dir = _tearFromLeft ? -1.0 : 1.0;
    return dir * (0.014 + 0.132 * math.pow(_tearProgress.clamp(0.0, 1.0), 1.35));
  }

  double _clampSafeAngle(double a) {
    // Strictly single-sign so the stub NEVER rotates upward past the perforation seam!
    return _tearFromLeft ? a.clamp(-0.20, 0.0) : a.clamp(0.0, 0.20);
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
    final omega0 = 7.8 + (1.0 - _tearProgress) * 3.5;
    const damping = 5.2; // crisp paper card settle, no floppy wild oscillation
    final accel = -(omega0 * omega0) * (_angle - eq) - damping * _angVel;
    _angVel += accel * dt;
    _angle = _clampSafeAngle(_angle + _angVel * dt);

    if (_angVel.abs() < 0.002 && (_angle - eq).abs() < 0.0015) {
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

    final deltaAlong = _tearFromLeft ? dx : -dx;
    final nextPx = (_tearPx + math.max(0.0, deltaAlong)).clamp(0.0, _cardW);
    final nextProgress = (nextPx / _cardW).clamp(0.0, 1.0);

    final step = (nextProgress * 10).floor();
    if (step > _lastHapticStep && step < 10) {
      _lastHapticStep = step;
      HapticFeedback.selectionClick();
    }

    final dir = _tearFromLeft ? -1.0 : 1.0;
    final pullAngle = _clampSafeAngle(_eqAngle + dir * (math.max(0.0, d.delta.dy) * 0.0016));
    setState(() {
      _tearPx = nextPx;
      _tearProgress = nextProgress;
      _angle = _clampSafeAngle(_angle * 0.45 + pullAngle * 0.55);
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

    if (_tearProgress >= 0.85 || (_tearProgress >= 0.60 && velAlong > 400)) {
      _triggerDetach();
      return;
    }

    if (_tearProgress <= 0.025) {
      setState(() {
        _tearPx = 0.0;
        _tearProgress = 0.0;
        _directionLocked = false;
        _angle = 0.0;
        _angVel = 0.0;
      });
      return;
    }

    final dir = _tearFromLeft ? -1.0 : 1.0;
    final kick = dir * (0.18 + (velAlong.abs() / 2200.0).clamp(0.0, 0.35));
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
        final isTorn = _tearProgress > 0.005;
        final detachT = _detaching ? PPMotion.easeOut.transform(_detachCtl.value) : 0.0;
        final dir = _tearFromLeft ? -1.0 : 1.0;

        // STRICT OUTER-CORNER PIVOT:
        // Left-to-right tear pivots at far right seam edge (w, 0) -> dx <= 0 everywhere -> y' >= 0 ALWAYS!
        // Right-to-left tear pivots at far left seam edge (0, 0) -> dx >= 0 everywhere -> y' >= 0 ALWAYS!
        final hingeX = _tearFromLeft ? w : 0.0;
        final reducedMotion = _reducedMotion;

        // Top boarding pass body (airline header strip + route + flight info)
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
                      child: RepaintBoundary(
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
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Authentic Airline Boarding Pass Header Band
                      Container(
                        padding: const EdgeInsets.fromLTRB(18, 10, 16, 9),
                        decoration: BoxDecoration(
                          color: c.accent.withValues(alpha: c.dark ? 0.13 : 0.09),
                          border: Border(
                            bottom: BorderSide(color: c.line.withValues(alpha: 0.75), width: 0.8),
                          ),
                        ),
                        child: Row(
                          children: [
                            Transform.rotate(
                              angle: math.pi / 2,
                              child: Icon(Icons.flight_rounded, size: 13, color: c.accent),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  w >= 355 ? 'PAPER PILOT AIR · BOARDING PASS' : 'PAPER PILOT · BOARDING',
                                  maxLines: 1,
                                  style: PPType.mono(context, size: 9.5, color: c.accent),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: c.paper.withValues(alpha: c.dark ? 0.72 : 0.85),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(color: c.line),
                              ),
                              child: Text(
                                '${widget.flightCode} · ${widget.cabinClass}',
                                style: PPType.mono(context, size: 9.5, color: c.ink),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: notchR),
                        child: widget.topContent,
                      ),
                    ],
                  ),
                  if (_detached || _detaching)
                    Positioned(
                      right: 16,
                      bottom: notchR + 8,
                      child: Transform.rotate(
                        angle: -0.10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: c.ok.withValues(alpha: 0.85), width: 1.4),
                            color: c.paper.withValues(alpha: 0.88),
                          ),
                          child: Text(
                            'BOARDED ✈',
                            style: PPType.mono(context, size: 9.5, color: c.ok),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );

        // Detachable lower boarding pass stub (barcode + tear cue + boarding CTA)
        Widget stubPiece;
        if (_detached) {
          stubPiece = const SizedBox(height: 8);
        } else {
          final activeAngle = _detaching ? (_detachStartAngle + dir * 0.16 * detachT) : _angle;
          final fallDx = _detaching ? (-dir * 12.0 * detachT) : 0.0;
          final fallDy = _detaching ? (76.0 * detachT * detachT) : (isTorn ? 3.2 * _tearProgress : 0.0);

          final m = Matrix4.identity()
            ..translateByDouble(hingeX + fallDx, fallDy, 0.0, 1.0)
            ..rotateZ(activeAngle)
            ..translateByDouble(-hingeX, 0.0, 0.0, 1.0);

          stubPiece = FadeTransition(
            opacity: _detaching ? _detachOpacity : kAlwaysCompleteAnimation,
            child: Transform(
              transform: m,
              alignment: Alignment.topLeft,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: _onDragUpdate,
                onHorizontalDragEnd: _onDragEnd,
                onHorizontalDragCancel: () => _onDragEnd(DragEndDetails()),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    boxShadow: isTorn
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: c.dark ? 0.36 : 0.12),
                              blurRadius: 10 * _tearProgress + 3,
                              offset: Offset(0, 5 * _tearProgress + 2),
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
                        color: c.dark
                            ? Color.lerp(c.paper, c.surface2, 0.42)
                            : Color.lerp(c.paper, c.surface2, 0.35),
                        padding: const EdgeInsets.only(top: notchR),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Perforation cue & boarding gate status strip
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 1, 18, 7),
                              child: Row(children: [
                                Icon(
                                  Icons.content_cut_rounded,
                                  size: 11,
                                  color: isTorn ? c.accent : c.muted.withValues(alpha: 0.75),
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    isTorn
                                        ? '${(_tearProgress * 100).round()}% torn · keep sliding'
                                        : 'Slide to tear',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: PPType.mono(
                                      context,
                                      size: 9.5,
                                      color: isTorn ? c.accent : c.muted.withValues(alpha: 0.85),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  widget.gateLabel,
                                  style: PPType.mono(
                                    context,
                                    size: 9.0,
                                    color: isTorn ? c.accent : c.muted.withValues(alpha: 0.72),
                                  ),
                                ),
                              ]),
                            ),
                            widget.stubContent,
                            // Authentic vector boarding-pass barcode strip along bottom of stub
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 0, 18, 13),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: SizedBox(
                                      height: 18,
                                      child: CustomPaint(
                                        painter: _BoardingBarcodePainter(
                                          seed: '${widget.flightCode}:${widget.cabinClass}',
                                          color: c.ink.withValues(alpha: c.dark ? 0.34 : 0.28),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    widget.flightCode,
                                    style: PPType.mono(
                                      context,
                                      size: 9.0,
                                      color: c.muted.withValues(alpha: 0.78),
                                    ),
                                  ),
                                ],
                              ),
                            ),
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

        // Smooth bottom clearance proportional to outer-corner downward droop (w * sin(angle))
        final droopPx = (!_detached && isTorn) ? (w * math.sin(_angle.abs()) + 6.0 * _tearProgress) : 0.0;

        return Padding(
          padding: EdgeInsets.only(bottom: droopPx.clamp(0.0, 56.0)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: _onDragStart,
                onHorizontalDragUpdate: _onDragUpdate,
                onHorizontalDragEnd: _onDragEnd,
                onHorizontalDragCancel: () => _onDragEnd(DragEndDetails()),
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

/// Deterministic vector aviation barcode strip for the detachable boarding-pass stub.
class _BoardingBarcodePainter extends CustomPainter {
  final String seed;
  final Color color;

  const _BoardingBarcodePainter({required this.seed, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 12 || size.height <= 4) return;
    final paint = Paint()..color = color;
    var hash = 2166136261;
    for (final unit in seed.codeUnits) {
      hash ^= unit;
      hash = (hash * 16777619) & 0x7FFFFFFF;
    }
    var x = 0.0;
    var i = 0;
    while (x < size.width - 2) {
      final bits = ((hash >> (i % 19)) ^ (i * 2654435761)) & 0x7;
      final barW = (bits == 0 || bits == 7) ? 2.6 : (bits.isEven ? 1.5 : 0.9);
      final gapW = (bits >= 5) ? 2.4 : 1.4;
      if (x + barW > size.width) break;
      final isTall = (i % 9 == 0) || (x < 6) || (x > size.width - 8);
      final top = isTall ? 0.0 : 1.5;
      canvas.drawRect(Rect.fromLTWH(x, top, barW, size.height - top), paint);
      x += barW + gapW;
      i++;
    }
  }

  @override
  bool shouldRepaint(covariant _BoardingBarcodePainter old) =>
      old.seed != seed || old.color != color;
}

/// Builds exact boarding-pass silhouette with rounded outer corners, side semicircle notches,
/// and crisp serrated tear edge strictly along the ripped portion of the perforation seam.
Path _buildTicketHalfPath(
  Size size, {
  required bool isTop,
  required double tearProgress,
  required bool tearFromLeft,
  required double notchR,
}) {
  final w = size.width;
  final h = size.height;
  const r = 18.0;
  final p = Path();
  final seamLeft = notchR;
  final seamRight = math.max(seamLeft, w - notchR);
  final seamLen = math.max(1.0, seamRight - seamLeft);
  final ripX = tearFromLeft ? (seamLeft + tearProgress * seamLen) : (seamRight - tearProgress * seamLen);

  void addSeamLeftToRight(double yBase, bool zigDown) {
    const toothW = 6.0;
    const toothAmp = 2.0;
    var x = seamLeft;
    var up = false;
    while (x < seamRight) {
      final nx = math.min(seamRight, x + toothW);
      final midX = (x + nx) * 0.5;
      final isTornSegment = tearProgress > 0.005 && (tearFromLeft ? (midX <= ripX) : (midX >= ripX));
      if (isTornSegment) {
        final peakY = yBase + (zigDown ? (up ? toothAmp : -toothAmp * 0.3) : (up ? -toothAmp : toothAmp * 0.3));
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
    const toothAmp = 2.0;
    var x = seamRight;
    var up = false;
    while (x > seamLeft) {
      final nx = math.max(seamLeft, x - toothW);
      final midX = (x + nx) * 0.5;
      final isTornSegment = tearProgress > 0.005 && (tearFromLeft ? (midX <= ripX) : (midX >= ripX));
      if (isTornSegment) {
        final peakY = yBase + (zigUp ? (up ? -toothAmp : toothAmp * 0.3) : (up ? toothAmp : -toothAmp * 0.3));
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
    p.arcToPoint(Offset(seamRight, h), radius: Radius.circular(notchR), clockwise: false);
    addSeamRightToLeft(h, true);
    p.arcToPoint(Offset(0, math.max(r, h - notchR)), radius: Radius.circular(notchR), clockwise: false);
    p.close();
  } else {
    p.moveTo(0, notchR);
    p.arcToPoint(Offset(seamLeft, 0), radius: Radius.circular(notchR), clockwise: false);
    addSeamLeftToRight(0, true);
    p.arcToPoint(Offset(w, notchR), radius: Radius.circular(notchR), clockwise: false);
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
    const r = 18.0;
    final seamLeft = notchR;
    final seamRight = math.max(seamLeft, w - notchR);
    final seamLen = math.max(1.0, seamRight - seamLeft);
    final ripX = tearFromLeft ? (seamLeft + tearProgress * seamLen) : (seamRight - tearProgress * seamLen);

    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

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

    // Intact perforation dashes + gliding miniature plane tear-head at ripX
    if (isTop && tearProgress < 0.995) {
      final dashPaint = Paint()
        ..color = dashColor
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      final startX = tearFromLeft ? math.max(seamLeft + 4, ripX + 5) : (seamLeft + 4);
      final endX = tearFromLeft ? (seamRight - 4) : math.min(seamRight - 4, ripX - 5);
      for (double x = startX; x < endX; x += 8.5) {
        canvas.drawLine(Offset(x, h - 0.5), Offset(math.min(x + 4.4, endX), h - 0.5), dashPaint);
      }

      // Gliding directional arrow/plane chevron right at the live tear point
      if (tearProgress > 0.01 && tearProgress < 0.98) {
        final px = ripX.clamp(seamLeft + 4, seamRight - 4);
        final dir = tearFromLeft ? 1.0 : -1.0;
        final planePath = Path()
          ..moveTo(px + dir * 5.0, h - 0.5)
          ..lineTo(px - dir * 3.2, h - 4.4)
          ..lineTo(px - dir * 1.4, h - 0.5)
          ..lineTo(px - dir * 3.2, h + 3.4)
          ..close();
        canvas.drawPath(planePath, Paint()..color = accentColor);
      }
    }

    // Crisp torn sawtooth edge highlight
    if (tearProgress > 0.005) {
      final tearPaint = Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05;
      final yBase = isTop ? h : 0.0;
      const toothW = 6.0;
      const toothAmp = 2.0;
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
              ? yBase + (up ? -toothAmp : toothAmp * 0.3)
              : yBase + (up ? toothAmp : -toothAmp * 0.3);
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

    final alphaMain = dark ? 0.12 : 0.08;
    final alphaAlt = dark ? 0.08 : 0.055;
    final alt1 = Color.lerp(accent, const Color(0xFF7FA8FF), 0.55)!;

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
      Offset(w * (0.84 + 0.06 * math.sin(phase)), h * (0.28 + 0.10 * math.cos(phase))),
      w * 0.42,
      accent,
      alphaMain,
    );
    blob(
      Offset(w * (0.58 + 0.08 * math.cos(phase * 0.8 + 1.2)), h * (0.84 + 0.08 * math.sin(phase * 0.8))),
      w * 0.34,
      alt1,
      alphaAlt,
    );

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            paper.withValues(alpha: dark ? 0.42 : 0.48),
            paper.withValues(alpha: dark ? 0.10 : 0.14),
          ],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _TicketMicaPainter old) =>
      old.phase != phase || old.accent != accent || old.paper != paper || old.dark != dark;
}
