// ignore: deprecated_member_use
import 'package:flutter/cupertino.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Shared PaperPilot motion system (aligned with web `studio.css` tokens and iOS `PPMotion`).
///
/// Durations mirror web's 5-step scale:
/// - [instant] (80ms)  — micro press / active feedback
/// - [short]   (150ms) — chip/toggle highlights, small icon nudges, quick reveals
/// - [medium]  (240ms) — card transitions, drawers, tab cross-fades, standard UI motion
/// - [long]    (360ms) — modals, bottom sheets, card flips, stepper transitions
/// - [hero]    (550ms) — landing reveals, celebratory flight/progress accents
///
/// Curves mirror web's 3-curve scale:
/// - [easeOut]   — `cubic-bezier(0.22, 1, 0.36, 1)` default UI entrances & exits
/// - [easeInOut] — `cubic-bezier(0.45, 0, 0.2, 1)` symmetric progress / flips / flight paths
/// - [spring]    — `cubic-bezier(0.34, 1.32, 0.64, 1)` tactile micro-bounce (scale/transform only)
abstract final class PPMotion {
  static const Duration instant = Duration(milliseconds: 80);
  static const Duration short = Duration(milliseconds: 150);
  static const Duration medium = Duration(milliseconds: 240);
  static const Duration long = Duration(milliseconds: 360);
  static const Duration hero = Duration(milliseconds: 550);

  static const Curve easeOut = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve easeInOut = Cubic(0.45, 0.0, 0.2, 1.0);
  static const Curve spring = Cubic(0.34, 1.32, 0.64, 1.0);

  /// Subtle active press scale matching web's `:active { transform: scale(0.98) }`.
  static const double pressScale = 0.98;

  /// The same press on something small: 0.98 of a button is one pixel, which no one sees.
  static const double pressScaleSmall = 0.95;

  /// True when the OS requests reduced motion ("Remove animations").
  static bool reduced(BuildContext context) => MediaQuery.disableAnimationsOf(context);

  /// Returns [Duration.zero] when reduced motion is enabled, otherwise [duration].
  static Duration of(BuildContext context, Duration duration) => reduced(context) ? Duration.zero : duration;

  /// Consistent bottom-sheet enter/exit motion that honours reduced motion.
  static AnimationStyle sheetStyle(BuildContext context) {
    if (reduced(context)) return AnimationStyle.noAnimation;
    return const AnimationStyle(
      duration: long,
      reverseDuration: medium,
      curve: easeOut,
      reverseCurve: easeOut,
    );
  }

  /// Consistent platform page transitions shared across the app theme.
  static const PageTransitionsTheme pageTransitionsTheme = PageTransitionsTheme(
    builders: <TargetPlatform, PageTransitionsBuilder>{
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
      TargetPlatform.fuchsia: FadeForwardsPageTransitionsBuilder(),
    },
  );
}

/// Subtle tactile press-scale feedback (0.98) matching web's `:active` card feel.
///
/// Uses a passive [Listener] so it never competes in the gesture arena with inner
/// [InkWell] / [GestureDetector] / [Scrollable] handlers, has zero layout effect at rest,
/// and disables scaling automatically under reduced motion.
class PPPressable extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double pressedScale;

  const PPPressable({
    super.key,
    required this.child,
    this.enabled = true,
    this.pressedScale = PPMotion.pressScale,
  });

  @override
  State<PPPressable> createState() => _PPPressableState();
}

class _PPPressableState extends State<PPPressable> {
  bool _pressed = false;
  Offset? _downPos;

  void _setPressed(bool next) {
    if (_pressed != next && mounted) {
      setState(() => _pressed = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final reduced = PPMotion.reduced(context);
    if (reduced) return widget.child;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _downPos = e.position;
        _setPressed(true);
      },
      onPointerMove: (e) {
        if (_pressed && _downPos != null && (e.position - _downPos!).distance > 12) {
          _setPressed(false);
        }
      },
      onPointerUp: (_) {
        _downPos = null;
        _setPressed(false);
      },
      onPointerCancel: (_) {
        _downPos = null;
        _setPressed(false);
      },
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        // Down at once, back up with a small bounce, as on the website.
        duration: _pressed ? PPMotion.instant : PPMotion.medium,
        curve: _pressed ? PPMotion.easeOut : PPMotion.spring,
        child: _PressScope(pressed: _pressed, child: widget.child),
      ),
    );
  }
}

class _PressScope extends InheritedWidget {
  final bool pressed;
  const _PressScope({required this.pressed, required super.child});
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_PressScope>()?.pressed ?? false;
  @override
  bool updateShouldNotify(_PressScope old) => old.pressed != pressed;
}

/// A part of a [PPPressable] that moves while it is held: an arrow steps forward, a picture grows a little.
/// The website does this when the mouse points at a button.
class PressMove extends StatelessWidget {
  final double dx;
  final double scale;
  final Widget child;
  const PressMove({super.key, this.dx = 0, this.scale = 1, required this.child});

  @override
  Widget build(BuildContext context) {
    final on = _PressScope.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: on ? 1 : 0),
      duration: PPMotion.of(context, PPMotion.medium),
      curve: PPMotion.spring,
      builder: (context, t, child) => Transform(
        alignment: Alignment.center,
        transform: Matrix4.translationValues(dx * t, 0, 0)..scaleByDouble(1 + (scale - 1) * t, 1 + (scale - 1) * t, 1, 1),
        child: child,
      ),
      child: child,
    );
  }
}
