import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../theme/motion.dart';
import '../theme/tokens.dart';

/// Imitation Liquid Glass, as on iOS 26: whatever is behind is blurred, then a
/// translucent tint, a bright top edge and a thin light border go on top.
/// Android has no lens bending, so this is the frosted part only. Keep it to
/// bars, menus and small buttons: the blur costs time on older phones.
class PPGlass extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blur;
  final bool shadow;

  /// Stronger tint, for menus that sit over busy content.
  final bool solid;
  const PPGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.padding,
    this.blur = 18,
    this.shadow = true,
    this.solid = false,
  });

  /// Round glass button.
  static Widget circle({
    required BuildContext context,
    required Widget icon,
    required String label,
    required VoidCallback? onTap,
    double size = 44,
    Key? key,
  }) {
    return Semantics(
      key: key,
      button: true,
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        width: size,
        height: size,
        child: PPGlass(
          borderRadius: BorderRadius.circular(size),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: Center(child: icon)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final mq = MediaQuery.maybeOf(context);
    // "Increase contrast" in Android accessibility settings: no see-through.
    final opaque = mq?.highContrast ?? false;
    final dark = c.dark;
    final tint = opaque
        ? c.paper
        : dark
            ? Color.lerp(c.paper, Colors.white, .06)!.withValues(alpha: solid ? .88 : .70)
            : Colors.white.withValues(alpha: solid ? .84 : .60);
    final edge = dark ? Colors.white.withValues(alpha: .14) : Colors.white.withValues(alpha: .9);
    final content = padding == null ? child : Padding(padding: padding!, child: child);
    Widget inner = DecoratedBox(
      decoration: BoxDecoration(color: tint, borderRadius: borderRadius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          gradient: opaque
              ? null
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white.withValues(alpha: dark ? .08 : .30), Colors.white.withValues(alpha: 0)],
                  stops: const [0, .45],
                ),
        ),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(borderRadius: borderRadius, border: Border.all(color: opaque ? c.line : edge, width: 1)),
          child: content,
        ),
      ),
    );
    if (!opaque) {
      inner = ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: inner),
      );
    }
    if (!shadow) return inner;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: dark ? .35 : .10), blurRadius: 30, offset: const Offset(0, 10)),
        ],
      ),
      child: inner,
    );
  }
}

/// Space the floating tab bar takes at the bottom of each tab, so the last
/// item in a list can scroll clear of it.
double ppBottomClearance(BuildContext context) => MediaQuery.paddingOf(context).bottom;

/// Glass segmented control: equal options in a capsule, the chosen one in ink.
class GlassSegmented extends StatelessWidget {
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  final Set<int> dots;
  const GlassSegmented({super.key, required this.labels, required this.index, required this.onChanged, this.dots = const {}});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return PPGlass(
      shadow: false,
      padding: const EdgeInsets.all(4),
      child: Row(children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Semantics(
              selected: i == index,
              button: true,
              child: PPPressable(pressedScale: PPMotion.pressScaleSmall, child: Material(
                color: i == index ? c.primary : Colors.transparent,
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => onChanged(i),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 40),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Flexible(
                        child: Text(
                          labels[i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 14,
                            fontWeight: i == index ? FontWeight.w600 : FontWeight.w500,
                            color: i == index ? c.onPrimary : c.muted,
                          ),
                        ),
                      ),
                      if (dots.contains(i)) ...[
                        const SizedBox(width: 6),
                        Container(width: 7, height: 7, decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle)),
                      ],
                    ]),
                  ),
                ),
              )),
            ),
          ),
      ]),
    );
  }
}
