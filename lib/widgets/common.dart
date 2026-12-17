import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import 'icons.dart';

enum BtnKind { primary, outline, soft, ghost, danger }

/// Buttons in the notebook style: ink primary, outlined secondary, soft fill, text-only ghost.
class PPButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final BtnKind kind;
  final String? icon;
  final String? trailingIcon;
  final bool expand;
  final double height;
  final bool busy;
  final Color? color;

  const PPButton(this.label,
      {super.key,
      this.onPressed,
      this.kind = BtnKind.outline,
      this.icon,
      this.trailingIcon,
      this.expand = false,
      this.height = 44,
      this.busy = false,
      this.color});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    // Touch targets: never shorter than 40 (Material asks for 48 including spacing).
    final height = this.height < 40 ? 40.0 : this.height;
    Color bg, fg, border;
    switch (kind) {
      case BtnKind.primary:
        bg = color ?? c.primary;
        fg = color != null ? (c.dark ? c.bg : Colors.white) : c.onPrimary;
        border = bg;
        break;
      case BtnKind.soft:
        bg = c.surface2;
        fg = c.ink;
        border = c.surface2;
        break;
      case BtnKind.ghost:
        bg = Colors.transparent;
        fg = color ?? c.sl;
        border = Colors.transparent;
        break;
      case BtnKind.danger:
        bg = Colors.transparent;
        fg = c.bad;
        border = c.bad;
        break;
      case BtnKind.outline:
        bg = Colors.transparent;
        fg = color ?? c.ink;
        border = color ?? c.line2;
        break;
    }
    final disabled = onPressed == null || busy;
    final child = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: fg)),
          )
        else if (icon != null)
          Padding(padding: const EdgeInsets.only(right: 6), child: PPIcon(icon!, size: height <= 36 ? 14.5 : 15.5, color: fg)),
        Flexible(
          child: Text(label,
              overflow: TextOverflow.ellipsis,
              style: PPType.body(context, size: height <= 36 ? 13 : 13.5, weight: FontWeight.w600, color: fg, height: 1.1)),
        ),
        if (trailingIcon != null)
          Padding(padding: const EdgeInsets.only(left: 6), child: PPIcon(trailingIcon!, size: height <= 36 ? 14 : 15, color: fg)),
      ],
    );
    // Pill shaped, like the iOS app and the website.
    final radius = height / 2 + 4;
    return Opacity(
      opacity: disabled && !busy ? 0.45 : 1,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius), side: BorderSide(color: border, width: kind == BtnKind.ghost ? 0 : (kind == BtnKind.outline ? 1.15 : 1))),
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: disabled ? null : onPressed,
          child: Container(
            constraints: BoxConstraints(minHeight: height),
            padding: EdgeInsets.symmetric(horizontal: kind == BtnKind.ghost ? 8 : 16, vertical: 4),
            alignment: Alignment.center,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Square icon button with an outline.
class PPIconButton extends StatelessWidget {
  final String icon;
  final VoidCallback? onPressed;
  final String tooltip;
  final bool active;
  final double size;
  final Widget? badge;
  const PPIconButton(this.icon,
      {super.key, required this.tooltip, this.onPressed, this.active = false, this.size = 44, this.badge});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final size = this.size < 40 ? 40.0 : this.size;
    final radius = size / 2;
    final btn = Tooltip(
      message: tooltip,
      child: Material(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius), side: BorderSide(color: active ? c.primary : c.line)),
        color: active ? c.primary : c.paper,
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Center(child: PPIcon(icon, size: size >= 46 ? 19 : (size <= 34 ? 16 : 17.5), color: active ? c.onPrimary : (onPressed == null ? c.line2 : c.ink))),
          ),
        ),
      ),
    );
    if (badge == null) return Semantics(button: true, label: tooltip, child: btn);
    return Semantics(
      button: true,
      label: tooltip,
      child: Stack(clipBehavior: Clip.none, children: [btn, Positioned(top: -6, right: -6, child: badge!)]),
    );
  }
}

/// Small orange count badge.
class CountBadge extends StatelessWidget {
  final String text;
  const CountBadge(this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 18),
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        color: c.accent,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: c.bg, width: 2),
      ),
      alignment: Alignment.center,
      child: Text(text, style: PPType.body(context, size: 10.5, weight: FontWeight.w700, color: c.onAccent, height: 1)),
    );
  }
}

/// A segmented switch like "One | Scroll | List".
class Segmented<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool dense;
  const Segmented({super.key, required this.options, required this.value, required this.onChanged, this.dense = false});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(10)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in options)
            Semantics(
              selected: o.$1 == value,
              button: true,
              child: GestureDetector(
                onTap: () => onChanged(o.$1),
                child: AnimatedContainer(
                  duration: PPMotion.of(context, PPMotion.short),
                  curve: PPMotion.easeOut,
                  height: dense ? 36 : 40,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: o.$1 == value ? c.paper : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: o.$1 == value
                        ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 2, offset: const Offset(0, 1))]
                        : null,
                  ),
                  child: Text(o.$2,
                      style: PPType.body(context,
                          size: 13, weight: o.$1 == value ? FontWeight.w600 : FontWeight.w500, color: o.$1 == value ? c.ink : c.sl)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Rounded chip that can be toggled.
class PPChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  final String? icon;
  const PPChip(this.label, {super.key, this.selected = false, this.onTap, this.icon});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? c.primary : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: selected ? c.primary : c.line2)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null)
                Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: PPIcon(icon!, size: 16, color: selected ? c.onPrimary : c.sl)),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(context,
                        size: 13.5, weight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? c.onPrimary : c.ink, height: 1.1)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Heading with an ink rule above it, like the site's ruled sections.
class RuledHeader extends StatelessWidget {
  final String title;
  final Widget? trailing;
  final String? subtitle;
  const RuledHeader(this.title, {super.key, this.trailing, this.subtitle});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.only(top: 14, bottom: 10),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.ink, width: 1))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: PPType.display(context, size: 21)),
            if (subtitle != null) Text(subtitle!, style: PPType.body(context, size: 13, color: c.muted)),
          ]),
        ),
        if (trailing != null) trailing!,
      ]),
    );
  }
}

class Kicker extends StatelessWidget {
  final String text;
  const Kicker(this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Text(text.toUpperCase(), style: PPType.mono(context, size: 11.5, color: c.accent).copyWith(letterSpacing: 0.6));
  }
}

class ThinBar extends StatelessWidget {
  final double value; // 0..1
  final Color? color;
  const ThinBar(this.value, {super.key, this.color});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 4,
        child: Stack(children: [
          Container(color: c.line),
          FractionallySizedBox(widthFactor: value.clamp(0, 1).toDouble(), child: Container(color: color ?? c.ink)),
        ]),
      ),
    );
  }
}

class SubjectIcon extends StatelessWidget {
  final String subject;
  final double size;
  final Color? color;
  const SubjectIcon(this.subject, {super.key, this.size = 20, this.color});
  @override
  Widget build(BuildContext context) => PPIcon(subjectIconKey(subject), size: size, color: color ?? PPColors.of(context).sl);
}

/// Level badge (HL / SL) as a small ink box.
class LevelBadge extends StatelessWidget {
  final String level;
  const LevelBadge(this.level, {super.key});
  @override
  Widget build(BuildContext context) {
    if (level.isEmpty) return const SizedBox.shrink();
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(border: Border.all(color: c.ink), borderRadius: BorderRadius.circular(4)),
      child: Text(level, style: PPType.mono(context, size: 10.5, color: c.ink, weight: FontWeight.w600)),
    );
  }
}

/// Profile icons (same set as the website).
class AvatarOption {
  final String id;
  final String label;
  final Color bg;
  final String svg;
  const AvatarOption(this.id, this.label, this.bg, this.svg);
}

const List<AvatarOption> kAvatars = [
  AvatarOption('plane', 'Paper plane', Color(0xFF141414), '<path d="M3 11l18-7-6 17-3-7z"/><path d="M12 14l9-10"/>'),
  AvatarOption('atom', 'Atom', Color(0xFF2B5BA8),
      '<circle cx="12" cy="12" r="1.4"/><ellipse cx="12" cy="12" rx="9" ry="3.6"/><ellipse cx="12" cy="12" rx="9" ry="3.6" transform="rotate(60 12 12)"/><ellipse cx="12" cy="12" rx="9" ry="3.6" transform="rotate(120 12 12)"/>'),
  AvatarOption('flask', 'Flask', Color(0xFF1F6F78),
      '<path d="M9 3h6"/><path d="M10 3v6.5L4.6 18.2A1.9 1.9 0 0 0 6.2 21h11.6a1.9 1.9 0 0 0 1.6-2.8L14 9.5V3"/><path d="M7.2 15h9.6"/>'),
  AvatarOption('leaf', 'Leaf', Color(0xFF2E7A4B), '<path d="M5 19c0-8.5 6-14 15-14 0 9-5.5 14.5-14 14.5z"/><path d="M5 19l8.5-8.5"/>'),
  AvatarOption('planet', 'Planet', Color(0xFF6B3FA0),
      '<circle cx="12" cy="12" r="5"/><ellipse cx="12" cy="12" rx="10" ry="3.2" transform="rotate(-20 12 12)"/>'),
  AvatarOption('mountain', 'Mountain', Color(0xFF57534C), '<path d="M3 20l6-10 4 6 3-4 5 8z"/><circle cx="17" cy="6" r="2"/>'),
  AvatarOption('wave', 'Wave', Color(0xFF2563EB), '<path d="M3 10c2-3 4-3 6 0s4 3 6 0 4-3 6 0"/><path d="M3 16c2-3 4-3 6 0s4 3 6 0 4-3 6 0"/>'),
  AvatarOption('star', 'Star', Color(0xFFC4410C), '<path d="M12 3l2.8 5.8 6.2.9-4.5 4.4 1 6.3L12 17.5 6.5 20.4l1-6.3L3 9.7l6.2-.9z"/>'),
  AvatarOption('moon', 'Moon', Color(0xFF1E2A44), '<path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/>'),
  AvatarOption('compass', 'Compass', Color(0xFF9A5B0A), '<circle cx="12" cy="12" r="9"/><path d="M15.5 8.5l-2 5-5 2 2-5z"/>'),
  AvatarOption('pencil', 'Pencil', Color(0xFFA8325E), '<path d="M4 20l1-4L16 5l3 3L8 19z"/><path d="M14 7l3 3"/>'),
  AvatarOption('bulb', 'Light bulb', Color(0xFF7A6A12),
      '<path d="M9 18h6M10 21h4"/><path d="M12 3a6 6 0 0 0-3.5 10.9c.6.5 1 1.2 1 2.1h5c0-.9.4-1.6 1-2.1A6 6 0 0 0 12 3z"/>'),
];

AvatarOption? avatarById(String? id) {
  if (id == null) return null;
  for (final a in kAvatars) {
    if (a.id == id) return a;
  }
  return null;
}

class AvatarCircle extends StatelessWidget {
  final String? avatarId;
  final String initial;
  final double size;
  final Color? dot;
  const AvatarCircle({super.key, required this.avatarId, required this.initial, this.size = 40, this.dot});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final a = avatarById(avatarId);
    final circle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: a?.bg ?? c.ink, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: a != null
          ? SvgPicture.string(
              '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#FFFFFF" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">${a.svg}</svg>',
              width: size * 0.52,
              height: size * 0.52)
          : Text(initial, style: PPType.display(context, size: size * 0.4, weight: FontWeight.w600, color: c.bg)),
    );
    if (dot == null) return circle;
    return Stack(clipBehavior: Clip.none, children: [
      circle,
      Positioned(
        right: -1,
        bottom: -1,
        child: Container(
          width: 11,
          height: 11,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle, border: Border.all(color: c.bg, width: 2)),
        ),
      ),
    ]);
  }
}

class LoadingView extends StatelessWidget {
  final String? label;
  const LoadingView({super.key, this.label});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
          if (label != null) ...[
            const SizedBox(height: 12),
            Text(label!, style: PPType.body(context, size: 13.5, color: c.muted)),
          ],
        ]),
      ),
    );
  }
}

/// Unified empty/message state used across all PaperPilot screens.
/// Scrollable so it never overflows vertically under banners or 2.0x text scale.
class PPEmptyState extends StatelessWidget {
  final String title;
  final String? body;
  final String? icon;
  final Widget? illustration;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry padding;

  const PPEmptyState({
    super.key,
    required this.title,
    this.body,
    this.icon,
    this.illustration,
    this.actionLabel,
    this.onAction,
    this.padding = const EdgeInsets.all(32),
  });

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: padding,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (illustration != null) ...[
            illustration!,
            const SizedBox(height: 12),
          ] else if (icon != null) ...[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: c.line),
              ),
              alignment: Alignment.center,
              child: PPIcon(icon!, size: 22, color: c.muted),
            ),
            const SizedBox(height: 12),
          ],
          Text(title, textAlign: TextAlign.center, style: PPType.display(context, size: PPType.sizeTitle)),
          if (body != null) ...[
            const SizedBox(height: 6),
            Text(body!, textAlign: TextAlign.center, style: PPType.body(context, size: 14, color: c.muted)),
          ],
          if (actionLabel != null) ...[
            const SizedBox(height: 16),
            PPButton(actionLabel!, onPressed: onAction),
          ],
        ]),
      ),
    );
  }
}

class MessageView extends StatelessWidget {
  final String title;
  final String? body;
  final String? actionLabel;
  final VoidCallback? onAction;
  const MessageView({super.key, required this.title, this.body, this.actionLabel, this.onAction});
  @override
  Widget build(BuildContext context) => PPEmptyState(
        title: title,
        body: body,
        actionLabel: actionLabel,
        onAction: onAction,
      );
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 3)));
}

/// Page container with the standard reading width and padding.
class PageBody extends StatelessWidget {
  final List<Widget> children;
  final double maxWidth;
  final Future<void> Function()? onRefresh;
  final EdgeInsets? padding;
  const PageBody({super.key, required this.children, this.maxWidth = 860, this.onRefresh, this.padding});
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 700;
    final list = ListView(
      padding: (padding ?? EdgeInsets.fromLTRB(wide ? 40 : 18, wide ? 40 : 20, wide ? 40 : 18, 40))
          .add(EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom)),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      ],
    );
    if (onRefresh == null) return list;
    return RefreshIndicator(onRefresh: onRefresh!, color: PPColors.of(context).accent, child: list);
  }
}

Color difficultyColor(BuildContext context, String d) {
  final c = PPColors.of(context);
  switch (d.toLowerCase()) {
    case 'easy':
      return c.ok;
    case 'hard':
      return c.bad;
    default:
      return c.warn;
  }
}

String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);


// ---------------------------------------------------------------------------
// Mobile layout pieces (match the mobile design canvas)
// ---------------------------------------------------------------------------

/// White sheet with a hairline border and rounded corners.
class PPCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final double radius;
  final VoidCallback? onTap;
  final Color? color;
  const PPCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.radius = 18, this.onTap, this.color});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: BorderSide(color: c.line));
    final card = Material(
      color: color ?? c.paper,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? Padding(padding: padding, child: child) : InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );
    return onTap == null ? card : PPPressable(child: card);
  }
}

/// Big page title used at the top of each tab.
class PageTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const PageTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(child: Text(text, style: PPType.display(context, size: 28, weight: FontWeight.w600))),
      if (trailing != null) trailing!,
    ]);
  }
}

/// Small uppercase mono label ("NEXT UP", "PROFILE").
class MonoLabel extends StatelessWidget {
  final String text;
  final Color? color;
  final double size;
  final int? maxLines;
  final TextOverflow? overflow;
  const MonoLabel(this.text, {super.key, this.color, this.size = 11, this.maxLines, this.overflow});
  @override
  Widget build(BuildContext context) {
    return Text(text.toUpperCase(),
        maxLines: maxLines,
        overflow: overflow,
        // 11 is the smallest size that stays readable on a phone.
        style: PPType.mono(context, size: size < 11 ? 11 : size, color: color ?? PPColors.of(context).muted).copyWith(letterSpacing: 0.66));
  }
}

/// Section heading with an optional action on the right ("Your subjects   Edit").
class SectionHead extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;
  const SectionHead(this.title, {super.key, this.action, this.onAction});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(child: Text(title, style: PPType.display(context, size: 17, weight: FontWeight.w600))),
      if (action != null)
        InkWell(
          onTap: onAction,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Text(action!, style: PPType.body(context, size: 14, color: c.muted)),
          ),
        ),
    ]);
  }
}

/// Underlined text tabs ("Questions  Flashcards  Packs").
class UnderlineTabs extends StatelessWidget {
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;
  final Set<int> dots;
  const UnderlineTabs({super.key, required this.labels, required this.index, required this.onChanged, this.dots = const {}});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < labels.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 22),
              child: Semantics(
                selected: i == index,
                button: true,
                child: InkWell(
                  onTap: () => onChanged(i),
                  child: Container(
                    padding: const EdgeInsets.only(top: 10, bottom: 11),
                    decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: i == index ? c.ink : Colors.transparent, width: 2))),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(labels[i],
                          style: PPType.body(context,
                              size: 15, weight: i == index ? FontWeight.w600 : FontWeight.w400, color: i == index ? c.ink : c.muted, height: 1.2)),
                      if (dots.contains(i)) ...[
                        const SizedBox(width: 6),
                        Container(width: 7, height: 7, decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle)),
                      ],
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Full-width segmented control (two or three equal options).
class WideSegmented<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;
  const WideSegmented({super.key, required this.options, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        for (final o in options)
          Expanded(
            child: Semantics(
              selected: o.$1 == value,
              button: true,
              child: GestureDetector(
                onTap: () => onChanged(o.$1),
                child: AnimatedContainer(
                  duration: PPMotion.of(context, PPMotion.short),
                  curve: PPMotion.easeOut,
                  constraints: const BoxConstraints(minHeight: 38),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: o.$1 == value ? c.paper : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(o.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.body(context,
                            size: 14, weight: o.$1 == value ? FontWeight.w600 : FontWeight.w400, color: o.$1 == value ? c.ink : c.muted, height: 1.1)),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// The grey drag handle at the top of bottom sheets.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        margin: const EdgeInsets.only(top: 10, bottom: 12),
        decoration: BoxDecoration(color: PPColors.of(context).line2, borderRadius: BorderRadius.circular(2)),
      ),
    );
  }
}

/// Bottom bar that holds a screen's main action, above the tab bar.
class ActionBar extends StatelessWidget {
  final List<Widget> children;
  final bool border;
  final double? maxWidth;
  const ActionBar({super.key, required this.children, this.border = false, this.maxWidth = 860});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final row = Row(children: children);
    return Container(
      decoration: BoxDecoration(color: c.bg, border: border ? Border(top: BorderSide(color: c.line)) : null),
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
      child: SafeArea(
        top: false,
        child: maxWidth == null
            ? row
            : Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth!),
                  child: row,
                ),
              ),
      ),
    );
  }
}

/// A group of settings rows on a white card.
class SettingsGroup extends StatelessWidget {
  final String title;
  final List<Widget> rows;
  final Widget? above;
  const SettingsGroup({super.key, required this.title, required this.rows, this.above});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final items = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      items.add(rows[i]);
      if (i < rows.length - 1) items.add(Divider(height: 1, thickness: 1, color: c.line));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MonoLabel(title),
      const SizedBox(height: 12),
      if (above != null) ...[above!, const SizedBox(height: 12)],
      if (rows.isNotEmpty)
        Material(
          color: c.paper,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.line)),
          clipBehavior: Clip.antiAlias,
          child: Column(children: items),
        ),
    ]);
  }
}

class SettingsRow extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback? onTap;
  final Color? labelColor;
  final bool chevron;
  const SettingsRow(this.label, {super.key, this.value = '', this.onTap, this.labelColor, this.chevron = true});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(children: [
          Expanded(child: Text(label, style: PPType.body(context, size: 15, color: labelColor ?? c.ink, height: 1.2))),
          if (value.isNotEmpty)
            Flexible(
              child: Text(value,
                  maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: PPType.body(context, size: 15, color: c.muted, height: 1.2)),
            ),
          if (chevron && onTap != null) ...[
            const SizedBox(width: 6),
            PPIcon('chev-right', size: 16, color: c.muted),
          ],
        ]),
      ),
    );
  }
}

/// Toggle row (label + switch) for sheets.
class SwitchRow extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  const SwitchRow(this.label, {super.key, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Row(children: [
        Expanded(child: Text(label, style: PPType.body(context, size: 15))),
        Switch(value: value, onChanged: onChanged),
      ]),
    );
  }
}

/// Mastery or progress shown as a thin bar with the accent colour.
class AccentBar extends StatelessWidget {
  final double value;
  const AccentBar(this.value, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: SizedBox(
        height: 4,
        child: Stack(children: [
          Container(color: c.surface2),
          FractionallySizedBox(widthFactor: value.clamp(0, 1).toDouble(), child: Container(color: c.accent)),
        ]),
      ),
    );
  }
}

/// Collapses legacy / "(First Assessment 2025)" / trailing HL/SL variants into the
/// exact canonical IB subject name that the backend's `expand_subject_aliases()` queries.
String canonicalSubjectName(String raw) {
  var s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (s.isEmpty) return '';
  s = s.replaceAll(RegExp(r'\bAnalysis\s+and\s+Approaches\b', caseSensitive: false), 'Analysis & Approaches');
  s = s.replaceAll(RegExp(r'\bApplications\s+and\s+Interpretation\b', caseSensitive: false), 'Applications & Interpretation');
  s = s.replaceFirst(RegExp(r'\s*\(First Assessment \d{4}\)\s*$', caseSensitive: false), '').trim();
  s = s.replaceFirst(RegExp(r'\s+(?:HL|SL|SL/HL)\s*$', caseSensitive: false), '').trim();
  final low = s.toLowerCase();
  if (low == 'ib mathematics' || low == 'mathematics' || low == 'ib mathematics aa' || low == 'ib math aa' || low == 'math aa') {
    return 'IB Mathematics: Analysis & Approaches';
  }
  if (low == 'ib mathematics ai' || low == 'ib math ai' || low == 'math ai') {
    return 'IB Mathematics: Applications & Interpretation';
  }
  const bare = {
    'physics': 'IB Physics',
    'chemistry': 'IB Chemistry',
    'biology': 'IB Biology',
    'economics': 'IB Economics',
    'psychology': 'IB Psychology',
    'global politics': 'IB Global Politics',
    'philosophy': 'IB Philosophy',
    'world religions': 'IB World Religions',
    'further mathematics': 'IB Further Mathematics',
    'mathematical studies': 'IB Mathematical Studies',
  };
  return bare[low] ?? s;
}

/// Maps any IB subject name to its Revision Notes shelf family (e.g. Math AA/AI -> IB Mathematics).
String canonicalNoteSubjectName(String raw) {
  final c = canonicalSubjectName(raw);
  final low = c.toLowerCase();
  if (low.contains('physics')) return 'IB Physics';
  if (low.contains('chemistry')) return 'IB Chemistry';
  if (low.contains('biology')) return 'IB Biology';
  if (low.contains('math')) return 'IB Mathematics';
  if (low.contains('psycholog')) return 'IB Psychology';
  if (low.contains('econom')) return 'IB Economics';
  if (low.contains('global politic')) return 'IB Global Politics';
  if (low.contains('philosoph')) return 'IB Philosophy';
  if (low.contains('world religion')) return 'IB World Religions';
  return c;
}

/// Deduplicates raw subject names into canonical IB subjects (preserving `preferred` order first).
List<String> dedupeCanonicalSubjects(Iterable<String> raw, {Iterable<String> preferred = const []}) {
  final out = <String>[];
  final seen = <String>{};
  void addOne(String s) {
    final c = canonicalSubjectName(s);
    if (c.isEmpty) return;
    final k = c.toLowerCase();
    if (seen.add(k)) out.add(c);
  }

  for (final p in preferred) {
    addOne(p);
  }
  for (final r in raw) {
    addOne(r);
  }
  return out;
}

String shortSubject(String s) {
  final clean = s
      .replaceFirst(RegExp(r'^IB\s+', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s*\(First Assessment \d{4}\)\s*$', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s+(?:HL|SL|SL/HL)\s*$', caseSensitive: false), '')
      .trim();
  final low = clean.toLowerCase();
  if (low.startsWith('mathematics: analysis')) return 'Math AA';
  if (low.startsWith('mathematics: applications')) return 'Math AI';
  return clean;
}

/// Item displayed inside [showSearchablePickerSheet].
class PPPickerOption {
  final String id;
  final String label;
  final String? subtitle;
  final int? count;
  final String? icon;
  const PPPickerOption({
    required this.id,
    required this.label,
    this.subtitle,
    this.count,
    this.icon,
  });
}

/// Compact 1-row selector field that opens a searchable bottom sheet instead of bombing
/// the screen with dozens of inline filter chips.
class PPPickerField extends StatelessWidget {
  final String label;
  final String placeholder;
  final int selectedCount;
  final VoidCallback onTap;
  final VoidCallback? onClear;
  const PPPickerField({
    super.key,
    required this.label,
    required this.placeholder,
    required this.selectedCount,
    required this.onTap,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final active = selectedCount > 0;
    return Material(
      color: active ? c.surface2 : c.paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: active ? c.ink : c.line, width: active ? 1.2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
          child: Row(children: [
            Expanded(
              child: Text(
                active ? label : placeholder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PPType.body(
                  context,
                  size: 13.5,
                  weight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? c.ink : c.muted,
                  height: 1.2,
                ),
              ),
            ),
            if (active && onClear != null) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: onClear,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: PPIcon('close', size: 15, color: c.muted),
                ),
              ),
            ],
            const SizedBox(width: 6),
            PPIcon('chev-right', size: 16, color: c.muted),
          ]),
        ),
      ),
    );
  }
}

/// Searchable bottom-sheet picker (single- or multi-select) for subjects and syllabus topics.
Future<Set<String>?> showSearchablePickerSheet({
  required BuildContext context,
  required String title,
  required List<PPPickerOption> options,
  required Set<String> initialSelected,
  bool multiSelect = true,
  String searchHint = 'Search…',
  String emptyMessage = 'No matching options.',
  String? allOptionLabel,
}) async {
  final selected = Set<String>.from(initialSelected);
  final searchCtl = TextEditingController();
  var query = '';
  try {
    final confirmed = await PPSheet.show<bool>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
        final c = PPColors.of(ctx);
        final qLow = query.trim().toLowerCase();
        final filtered = qLow.isEmpty
            ? options
            : options.where((o) {
                return o.label.toLowerCase().contains(qLow) ||
                    (o.subtitle?.toLowerCase().contains(qLow) ?? false);
              }).toList();
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          builder: (ctx, scroll) => Column(children: [
            const SheetHandle(),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 16, 10),
              child: Row(children: [
                Expanded(
                  child: Text(
                    multiSelect && selected.isNotEmpty ? '$title (${selected.length})' : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.display(ctx, size: 20, weight: FontWeight.w600),
                  ),
                ),
                if (selected.isNotEmpty)
                  PPButton('Clear', kind: BtnKind.ghost, onPressed: () => setSt(selected.clear)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: TextField(
                controller: searchCtl,
                textInputAction: TextInputAction.search,
                decoration: ppInput(
                  ctx,
                  hint: searchHint,
                  prefix: Padding(
                    padding: const EdgeInsets.all(11),
                    child: PPIcon('search', size: 17, color: c.muted),
                  ),
                ).copyWith(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.line)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.line)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c.ink, width: 1.3)),
                ),
                onChanged: (v) => setSt(() => query = v),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(emptyMessage, style: PPType.body(ctx, size: 14, color: c.muted)),
                      ),
                    )
                  : ListView.separated(
                      controller: scroll,
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: filtered.length + (allOptionLabel != null && qLow.isEmpty ? 1 : 0),
                      separatorBuilder: (_, __) => Divider(height: 1, thickness: 0.7, color: c.line),
                      itemBuilder: (ctx, idx) {
                        if (allOptionLabel != null && qLow.isEmpty && idx == 0) {
                          final isSel = selected.isEmpty;
                          return InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () {
                              selected.clear();
                              if (!multiSelect) {
                                Navigator.pop(ctx, true);
                              } else {
                                setSt(() {});
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                              child: Row(children: [
                                Expanded(
                                  child: Text(
                                    allOptionLabel,
                                    style: PPType.body(ctx, size: 14.5, weight: isSel ? FontWeight.w600 : FontWeight.w400),
                                  ),
                                ),
                                if (isSel) PPIcon('check', size: 17, color: c.accent),
                              ]),
                            ),
                          );
                        }
                        final opt = filtered[allOptionLabel != null && qLow.isEmpty ? idx - 1 : idx];
                        final isSel = selected.contains(opt.id);
                        return InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            if (!multiSelect) {
                              selected
                                ..clear()
                                ..add(opt.id);
                              Navigator.pop(ctx, true);
                            } else {
                              setSt(() {
                                if (!selected.remove(opt.id)) selected.add(opt.id);
                              });
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
                            child: Row(children: [
                              if (opt.icon != null) ...[
                                PPIcon(opt.icon!, size: 16, color: isSel ? c.accent : c.muted),
                                const SizedBox(width: 10),
                              ],
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(
                                    opt.label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: PPType.body(
                                      ctx,
                                      size: 14,
                                      weight: isSel ? FontWeight.w600 : FontWeight.w400,
                                      color: isSel ? c.ink : c.ink2,
                                      height: 1.25,
                                    ),
                                  ),
                                  if (opt.subtitle != null && opt.subtitle!.isNotEmpty)
                                    Text(
                                      opt.subtitle!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: PPType.body(ctx, size: 11.5, color: c.muted, height: 1.2),
                                    ),
                                ]),
                              ),
                              if (opt.count != null) ...[
                                const SizedBox(width: 8),
                                Text('${opt.count}', style: PPType.mono(ctx, size: 11.5, color: c.muted)),
                              ],
                              const SizedBox(width: 10),
                              Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: isSel ? c.accent : Colors.transparent,
                                  borderRadius: BorderRadius.circular(multiSelect ? 6 : 99),
                                  border: Border.all(color: isSel ? c.accent : c.line2, width: 1.4),
                                ),
                                child: isSel ? Center(child: PPIcon('check', size: 13, color: c.onAccent)) : null,
                              ),
                            ]),
                          ),
                        );
                      },
                    ),
            ),
            if (multiSelect)
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
                child: SafeArea(
                  top: false,
                  child: PPButton(
                    selected.isEmpty ? 'Done (All)' : 'Apply (${selected.length})',
                    kind: BtnKind.primary,
                    expand: true,
                    height: 44,
                    onPressed: () => Navigator.pop(ctx, true),
                  ),
                ),
              ),
          ]),
        );
      }),
    );
    return confirmed == true ? selected : null;
  } finally {
    searchCtl.dispose();
  }
}

/// dd/mm/yyyy from an ISO date string.
String dmy(String iso) {
  if (iso.length < 10) return '';
  return '${iso.substring(8, 10)}/${iso.substring(5, 7)}/${iso.substring(0, 4)}';
}

Color syncColor(PPColors c, int state) {
  // 0 synced, 1 syncing, 2 offline, 3 retry
  switch (state) {
    case 1:
      return c.warn;
    case 2:
      return c.muted;
    case 3:
      return c.bad;
    default:
      return c.ok;
  }
}
