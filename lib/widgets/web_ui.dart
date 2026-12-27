import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';
import 'subject_art.dart';
import 'topic_map.dart';

/// Pieces of the website's own look, shared by every screen (the iPhone app has the same set).

const List<String> kMonths = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const List<String> kWeekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// "4 May 2027".
String longDate(DateTime d) => '${d.day} ${kMonths[d.month - 1]} ${d.year}';

/// "4 May 2027" with the short month.
String shortDate(DateTime d) => '${d.day} ${kMonths[d.month - 1].substring(0, 3)} ${d.year}';

/// "Tuesday 22 December".
String dayLine(DateTime d) => '${kWeekdays[d.weekday - 1]} ${d.day} ${kMonths[d.month - 1]}';

/// Whole days from [a] to [b], counted on the calendar (a clock change never loses one).
int daysBetween(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// An experimental theme's page drawing behind [child]; nothing for the ordinary themes.
class ThemeBackdrop extends StatelessWidget {
  final Widget child;
  const ThemeBackdrop({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    if (c.backdrop.isEmpty) return child;
    return LayoutBuilder(builder: (context, box) {
      return Stack(fit: StackFit.expand, children: [
        ColoredBox(color: c.bg),
        ExcludeSemantics(
          child: Image.asset(
            c.backdrop,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
        // Pages start below the strip of ornament some themes have along the top.
        Padding(padding: EdgeInsets.only(top: c.topStrip * box.maxWidth / 430), child: child),
      ]);
    });
  }
}

/// One of the website's small drawings, in its light or dark version.
class WebPicture extends StatelessWidget {
  final String name;
  final double? width;
  final double? height;
  final BoxFit fit;

  /// Whether the drawing has an _l and a _d version.
  final bool themed;
  const WebPicture(this.name, {super.key, this.width, this.height, this.fit = BoxFit.contain, this.themed = true});
  @override
  Widget build(BuildContext context) {
    final dark = PPColors.of(context).dark;
    return ExcludeSemantics(
      child: Image.asset(
        'assets/art/$name${themed ? (dark ? '_d' : '_l') : ''}.webp',
        width: width,
        height: height,
        fit: fit,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => SizedBox(width: width, height: height),
      ),
    );
  }
}

/// The website's text link: underlined ink, with room for a thumb around it.
class LinkText extends StatelessWidget {
  final String text;
  final VoidCallback? onTap;
  final bool strong;
  final double size;
  final Color? color;
  const LinkText(this.text, {super.key, this.onTap, this.strong = true, this.size = 14, this.color});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.only(bottom: 2),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line2))),
              child: Text(text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.body(context, size: size, weight: strong ? FontWeight.w600 : FontWeight.w500, color: color ?? c.ink2, height: 1.2)),
            ),
          ),
        ),
      ),
    );
  }
}

/// The one green scale for how well something is known: dashed, pale, middle, full.
Color mapFill(PPColors c, String band) => switch (band) {
      'weak' => Color.alphaBlend(c.ok.withValues(alpha: .24), c.paper),
      'building' => Color.alphaBlend(c.ok.withValues(alpha: .6), c.paper),
      'strong' => c.ok,
      _ => Colors.transparent,
    };

/// One mark of the scale: a small rounded square, dashed when nothing has been tried.
class MapMark extends StatelessWidget {
  final String band;
  final double size;
  final double radius;
  const MapMark(this.band, {super.key, this.size = 14, this.radius = 4});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return SizedBox(
      width: size,
      height: size,
      child: band == 'none'
          ? CustomPaint(painter: DashedBox(c.line2, radius))
          : DecoratedBox(decoration: BoxDecoration(color: mapFill(c, band), borderRadius: BorderRadius.circular(radius))),
    );
  }
}

/// A dashed rounded outline (topics not started yet).
class DashedBox extends CustomPainter {
  final Color color;
  final double radius;
  DashedBox(this.color, this.radius);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.5), Radius.circular(radius)));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 5) {
        canvas.drawPath(m.extractPath(d, math.min(d + 3, m.length)), p);
      }
    }
  }

  @override
  bool shouldRepaint(DashedBox old) => old.color != color || old.radius != radius;
}

/// "Not started  Weak  Building  Strong".
class MapLegend extends StatelessWidget {
  final bool ranges;
  const MapLegend({super.key, this.ranges = false});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ExcludeSemantics(
      child: Wrap(spacing: 14, runSpacing: 6, children: [
        for (final (band, name, range) in const [('none', 'Not started', ''), ('weak', 'Weak', ', under 50%'), ('building', 'Building', ', 50–74%'), ('strong', 'Strong', ', 75%+')])
          Row(mainAxisSize: MainAxisSize.min, children: [
            MapMark(band),
            const SizedBox(width: 7),
            Flexible(child: Text(name + (ranges ? range : ''), style: PPType.body(context, size: 13, color: c.muted, height: 1.2))),
          ]),
      ]),
    );
  }
}

/// Ten small parts, filled by mastery (0–100) in the green scale.
class ScaleTicks extends StatelessWidget {
  final double? pct;
  final double width;
  const ScaleTicks(this.pct, {super.key, this.width = 76});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final on = pct == null ? 0 : math.max(1, (pct! / 10).round());
    final fill = mapFill(c, masteryBand(pct));
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          width: width,
          height: 6,
          child: Row(children: [
            for (var i = 0; i < 10; i++) ...[
              if (i > 0) const SizedBox(width: 1.5),
              Expanded(child: ColoredBox(color: i < on ? fill : c.surface2, child: const SizedBox.expand())),
            ],
          ]),
        ),
      ),
    );
  }
}

/// Red under 35%, amber under 65%, green above; grey when never practised.
Color masteryTint(PPColors c, double? pct) => pct == null ? c.line2 : (pct < 35 ? c.bad : (pct < 65 ? c.warn : c.ok));

/// A ring with the percentage (0–100) in the middle.
class PctRing extends StatelessWidget {
  final double? pct;
  final double size;
  final double line;
  final Color? tint;

  /// Other words in the ring than the percentage, and what a screen reader says for them.
  final String? text;
  final String? says;
  const PctRing(this.pct, {super.key, this.size = 46, this.line = 4, this.tint, this.text, this.says});

  /// How many topics of the course were practised: "2/21".
  PctRing.topics(int seen, int total, {super.key, this.size = 46, this.line = 4, this.tint})
      : pct = total == 0 ? null : 100 * seen / total,
        text = total == 0 ? null : '$seen/$total',
        says = total == 0 ? null : '$seen of $total topics practised';
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      label: says ?? (pct == null ? 'Not practised yet' : '${pct!.round()} percent'),
      excludeSemantics: true,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(alignment: Alignment.center, children: [
          Padding(
            padding: EdgeInsets.all(line / 2),
            child: SizedBox.expand(
              child: CircularProgressIndicator(
                value: ((pct ?? 0) / 100).clamp(0.0, 1.0).toDouble(),
                strokeWidth: line,
                strokeCap: StrokeCap.round,
                color: tint ?? masteryTint(c, pct),
                backgroundColor: c.surface2,
              ),
            ),
          ),
          Text(text ?? (pct == null ? '—' : '${pct!.round()}%'),
              textScaler: TextScaler.noScaling, style: PPType.body(context, size: math.max(11, size * ((text?.length ?? 0) > 5 ? .2 : .26)), weight: FontWeight.w700, height: 1)),
        ]),
      ),
    );
  }
}

/// A thin rounded progress bar, 0..1.
class SoftBar extends StatelessWidget {
  final double value;
  final Color? tint;
  final double height;
  const SoftBar(this.value, {super.key, this.tint, this.height = 5});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: SizedBox(
          height: height,
          child: Stack(children: [
            Positioned.fill(child: ColoredBox(color: c.surface2)),
            if (value > 0)
              FractionallySizedBox(
                widthFactor: value.clamp(0.02, 1.0).toDouble(),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: tint ?? c.accent, borderRadius: BorderRadius.circular(height)),
                  child: const SizedBox.expand(),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Page title with buttons on the right.
class LargeTitle extends StatelessWidget {
  final String title;
  final List<Widget> trailing;
  const LargeTitle(this.title, {super.key, this.trailing = const []});
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: wide ? 32 : 28, weight: FontWeight.w600)),
        ),
      ),
      for (final w in trailing) ...[const SizedBox(width: 8), w],
    ]);
  }
}

/// A back arrow on its own page.
class BackBar extends StatelessWidget {
  final String label;
  final VoidCallback? onBack;
  final List<Widget> trailing;
  const BackBar(this.label, {super.key, this.onBack, this.trailing = const []});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Row(children: [
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Tooltip(
        message: 'Back',
        child: Material(
          color: c.paper,
          shape: StadiumBorder(side: BorderSide(color: c.line2)),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onBack ?? () => Navigator.of(context).maybePop(),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 16, 0),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  PPIcon('chev-left', size: 18, color: c.ink),
                  const SizedBox(width: 4),
                  Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.2))),
                ]),
              ),
            ),
          ),
        ),
      ),
        ),
      ),
      for (final w in trailing) ...[const SizedBox(width: 8), w],
    ]);
  }
}

/// A card's heading with something on its right, which moves under it when the text is large.
class HeadRow extends StatelessWidget {
  final Widget title;
  final List<Widget> trailing;
  const HeadRow(this.title, this.trailing, {super.key});
  @override
  Widget build(BuildContext context) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 4,
        children: [title, Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: trailing)],
      );
}

/// The frame every page of Settings shares: the theme's page, a back arrow and a column that stays readable on tablets.
class SettingsFrame extends StatelessWidget {
  final Widget child;
  final String back;
  final List<Widget> trailing;
  const SettingsFrame({super.key, required this.child, this.back = 'Back', this.trailing = const []});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: ThemeBackdrop(
          child: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: Column(children: [
                  Padding(padding: const EdgeInsets.fromLTRB(18, 10, 18, 4), child: BackBar(back, onBack: () => Navigator.of(context).maybePop(), trailing: trailing)),
                  Expanded(child: child),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// A Settings page's title with one line about it.
class SettingsTitle extends StatelessWidget {
  final String title;
  final String note;
  const SettingsTitle(this.title, {super.key, this.note = ''});
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(title, style: PPType.display(context, size: 28, weight: FontWeight.w600))),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(note, style: PPType.body(context, size: 15, color: PPColors.of(context).muted, height: 1.4)),
        ],
      ]);
}

/// Rows in one white card with hairlines between them.
class RowCard extends StatelessWidget {
  final List<Widget> rows;
  const RowCard(this.rows, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Material(
      color: c.paper,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 1, color: c.line),
          rows[i],
        ],
      ]),
    );
  }
}

/// One settings-style row: icon, title, value and a chevron.
class NavRow extends StatelessWidget {
  final String title;
  final String icon;
  final String value;
  final VoidCallback? onTap;
  const NavRow(this.title, {super.key, required this.icon, this.value = '', this.onTap});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: LayoutBuilder(
            builder: (context, box) => Row(children: [
            PPIcon(icon, size: 19, color: c.ink2),
            const SizedBox(width: 14),
            Expanded(child: Text(title, style: PPType.body(context, size: 16, weight: FontWeight.w500, height: 1.25))),
            if (value.isNotEmpty) ...[
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth * .45),
                child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14, color: c.muted, height: 1.25)),
              ),
            ],
            if (onTap != null) ...[const SizedBox(width: 6), PPIcon('chev-right', size: 16, color: c.muted)],
          ])),
        ),
      ),
    );
  }
}

/// A pill with a coloured edge ("Done today", "Weak").
class EdgePill extends StatelessWidget {
  final String text;
  final Color color;
  const EdgePill(this.text, this.color, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: color, width: 1.2))),
        child: Text(text, maxLines: 1, style: PPType.body(context, size: 12.5, weight: FontWeight.w700, color: color, height: 1.15)),
      );
}

/// Days to the exam in nixie tubes. Under 100 days the leading tube stays dark.
class NixieDays extends StatelessWidget {
  final int days;
  final double height;
  const NixieDays(this.days, {super.key, this.height = 62});
  @override
  Widget build(BuildContext context) {
    final s = '${math.max(0, days)}';
    final digits = [for (var i = s.length; i < 3; i++) 'off', ...s.split('')];
    return Semantics(
      label: '$days day${days == 1 ? '' : 's'}',
      excludeSemantics: true,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (final d in digits) WebPicture('nixie_$d', width: height * .52, height: height, themed: false),
        ]),
        const SizedBox(height: 4),
        Text(days == 1 ? 'DAY' : 'DAYS',
            textScaler: TextScaler.noScaling,
            style: PPType.body(context, size: 11, weight: FontWeight.w600, color: PPColors.of(context).muted, height: 1.1).copyWith(letterSpacing: 2.2)),
      ]),
    );
  }
}

/// What today still needs for the streak, by the website's rule: 3 different questions worth 5 points,
/// where a multiple-choice Paper 1 question is 1 point and a written question is 3.
class StreakRule {
  final int questions;
  final double value; // 0..1 of today's goal
  final String need;
  const StreakRule._(this.questions, this.value, this.need);

  factory StreakRule(Map<String, dynamic> st) {
    final minQ = math.max(1, asInt(st['streak_min_distinct'], 3));
    final minP = math.max(1, asInt(st['streak_min_weighted'], 5));
    final q = asInt(st['today_distinct_questions'], asInt(st['today_attempts']));
    final points = asInt(st['today_weighted_points'], q);
    if (asBool(st['today_done'])) return StreakRule._(q, 1, 'Today counts. Nice work.');
    final value = math.min(q / minQ, points / minP).clamp(0.0, 1.0).toDouble();
    final needQ = math.max(0, minQ - q);
    final needP = math.max(0, minP - points);
    final p2 = math.max(needQ, (needP + 2) ~/ 3);
    final p1 = math.max(needQ, needP);
    return StreakRule._(q, value, p2 == p1 ? '$p2 more question${p2 == 1 ? '' : 's'} today' : '$p2 more written question${p2 == 1 ? '' : 's'} or $p1 Paper 1 MCQs');
  }
}

/// The last seven days as dots, darker for busier days, with today ringed.
class WeekDots extends StatelessWidget {
  final List<Map<String, dynamic>> days;
  const WeekDots(this.days, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      label: 'Last seven days of practice',
      excludeSemantics: true,
      child: Row(children: [
        for (var i = 0; i < days.length; i++)
          Expanded(child: Builder(builder: (context) {
            final d = days[i];
            final count = asInt(d['attempts'], asInt(d['count']));
            final wp = asInt(d['weighted_points'], count);
            final raw = d['level'] != null ? asInt(d['level']) : (wp <= 0 ? 0 : (wp < 5 ? 1 : (wp < 12 ? 2 : (wp < 24 ? 3 : 4))));
            final lvl = raw.clamp(count > 0 ? 1 : 0, 4);
            final today = i == days.length - 1;
            final date = DateTime.tryParse(asStr(d['date']));
            return Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: lvl == 0 ? c.paper : c.accent.withValues(alpha: const [0.0, .3, .55, .8, 1.0][lvl]),
                  border: today ? Border.all(color: c.ink, width: 2) : (lvl == 0 ? Border.all(color: c.line2, width: 1.4) : null),
                ),
              ),
              const SizedBox(height: 5),
              Text(date == null ? '' : kWeekdays[date.weekday - 1][0],
                  style: PPType.body(context, size: 11, weight: today ? FontWeight.w600 : FontWeight.w400, color: today ? c.ink : c.muted, height: 1.2)),
            ]);
          })),
      ]),
    );
  }
}

/// A search or text box in the website's look.
class SearchBox extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  const SearchBox({super.key, required this.controller, required this.hint, required this.onChanged});
  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        decoration: ppInput(context,
            hint: hint,
            prefix: Padding(padding: const EdgeInsets.all(12), child: PPIcon('search', size: 18, color: PPColors.of(context).muted))),
      );
}

/// A tappable card with a picture at the left: quick starts, study sets.
class PictureCard extends StatelessWidget {
  final Widget picture;
  final Widget child;
  final VoidCallback? onTap;
  final String? label;
  const PictureCard({super.key, required this.picture, required this.child, this.onTap, this.label});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      excludeSemantics: label != null,
      child: PPPressable(
        enabled: onTap != null,
        child: Material(
          color: c.paper,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: c.line)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 84),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(children: [PressMove(scale: 1.07, child: picture), const SizedBox(width: 14), Expanded(child: child)]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "A · Space, Time & Motion" → ('A', 'Space, Time & Motion'); "Structure 1 · Particulate Nature" → ('S1', …).
(String, String) splitUnit(String label) {
  final m = RegExp(r'^(?:(Theme|Topic|Unit|Option|Structure|Reactivity)\s+)?([A-Z]?\d{0,2})\s*[:.·–-]\s*(.+)$', caseSensitive: false).firstMatch(label.trim());
  if (m == null) return ('', label.trim());
  var code = m.group(2) ?? '';
  final w = (m.group(1) ?? '').toLowerCase();
  if (code.isNotEmpty && (w == 'structure' || w == 'reactivity')) code = '${w[0].toUpperCase()}$code';
  return (code, m.group(3)!);
}

/// "Not started", "Weak 40%" as a small grey pill.
class BandPill extends StatelessWidget {
  final double? pct;
  const BandPill(this.pct, {super.key});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final color = switch (masteryBand(pct)) { 'weak' => c.bad, 'building' => c.warn, 'strong' => c.ok, _ => c.ink };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: ShapeDecoration(color: c.surface2, shape: const StadiumBorder()),
      child: Text(masteryBandLabel(pct), style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: color, height: 1.2)),
    );
  }
}

/// The website's subject chip: a small picture, the name, its level and how many. The chosen one has a dark edge.
class SubjectChip extends StatelessWidget {
  final String title;
  final String subject;
  final String level;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  const SubjectChip(this.title, {super.key, this.subject = '', this.level = '', this.count = 0, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: c.paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: selected ? c.primary : c.line2, width: selected ? 2 : 1)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: EdgeInsets.fromLTRB(subject.isEmpty ? 14 : 6, 4, 14, 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (subject.isNotEmpty) ...[SubjectThumb(subject, size: 34, radius: 8), const SizedBox(width: 8)],
                Flexible(child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14.5, weight: FontWeight.w500, height: 1.2))),
                if (level.isNotEmpty) ...[const SizedBox(width: 8), LevelBadge(level)],
                if (count > 0) ...[const SizedBox(width: 8), Text('$count', style: PPType.body(context, size: 12.5, color: c.muted, height: 1.2))],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Days as small squares, darker for busier days.
class ActivityGrid extends StatelessWidget {
  final List<int> counts;
  final int columns;
  const ActivityGrid(this.counts, {super.key, required this.columns});
  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return ExcludeSemantics(
      child: LayoutBuilder(builder: (context, box) {
        final w = (box.maxWidth - 5 * (columns - 1)) / columns;
        return Wrap(spacing: 5, runSpacing: 5, children: [
          for (final n in counts)
            Container(
              width: w.floorToDouble(),
              height: w.floorToDouble(),
              decoration: BoxDecoration(color: n == 0 ? c.surface2 : c.accent.withValues(alpha: n >= 6 ? 1 : (n >= 3 ? .7 : .4)), borderRadius: BorderRadius.circular(4)),
            ),
        ]);
      }),
    );
  }
}

/// Smooth 3D card turn (collapses to instant swap under reduced motion).
class FlipPanel extends StatelessWidget {
  final bool flipped;
  final Widget front;
  final Widget back;

  const FlipPanel({super.key, required this.flipped, required this.front, required this.back});

  @override
  Widget build(BuildContext context) {
    final dur = PPMotion.of(context, PPMotion.long);
    if (dur == Duration.zero) {
      return flipped ? back : front;
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: flipped ? 1.0 : 0.0, end: flipped ? 1.0 : 0.0),
      duration: dur,
      curve: PPMotion.easeInOut,
      builder: (context, value, _) {
        final showBack = value >= 0.5;
        final angle = value * math.pi;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.001)
            ..rotateY(showBack ? angle - math.pi : angle),
          child: showBack ? back : front,
        );
      },
    );
  }
}
