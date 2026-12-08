import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';

/// Mastery bands shared by the Notes shelf, the topic map and the website.
String masteryBand(double? pct) {
  if (pct == null) return 'none';
  if (pct < 50) return 'weak';
  if (pct < 75) return 'building';
  return 'strong';
}

String masteryBandLabel(double? pct) {
  if (pct == null) return 'Not started';
  final p = pct.round();
  if (p < 50) return 'Weak $p%';
  if (p < 75) return 'Building $p%';
  return 'Strong $p%';
}

/// Fill and text colour for a band, readable in every theme.
(Color, Color) bandColors(PPColors c, String band) {
  switch (band) {
    case 'weak':
      return (Color.alphaBlend(c.accent.withValues(alpha: 0.2), c.paper), c.ink);
    case 'building':
      return (Color.alphaBlend(c.accent.withValues(alpha: 0.45), c.paper), c.ink);
    case 'strong':
      return (c.accent, c.onAccent);
    default:
      return (c.paper, c.ink2);
  }
}

final RegExp _themePrefix = RegExp(r'^\s*theme\s+[a-e]\s*[:\-–·]\s*', caseSensitive: false);
final RegExp _codeRe =
    RegExp(r'^((?:SL|AHL|HL)\s*\d+\.\d+|[A-E]\d?\.\d+|[SR]\d\.\d+|\d+\.\d+)(?=\s|$|[:\-–·])', caseSensitive: false);

/// "A.2 Forces and momentum" → "A.2".
String syllabusCode(String raw) {
  // "Structure 1.4 …" / "Reactivity 2.2 …" are written S1.4 / R2.2 on the syllabus.
  final t = raw
      .replaceFirst(_themePrefix, '')
      .trim()
      .replaceFirstMapped(RegExp(r'^(Structure|Reactivity)\s+(\d\.\d+)', caseSensitive: false), (m) => '${m[1]![0].toUpperCase()}${m[2]}');
  final m = _codeRe.firstMatch(t);
  return m == null ? '' : m.group(1)!.replaceAll(RegExp(r'\s+'), '').toUpperCase();
}

/// Theme / Structure / Topic group for a syllabus code, like the website.
(String, String) topicGroup(String topic) {
  final code = syllabusCode(topic);
  RegExpMatch? m;
  if ((m = RegExp(r'^([A-E])\d?\.').firstMatch(code)) != null) return (m!.group(1)!, 'Theme ${m.group(1)}');
  if ((m = RegExp(r'^([SR])(\d)\.').firstMatch(code)) != null) {
    return ('${m!.group(1)}${m.group(2)}', '${m.group(1) == 'S' ? 'Structure' : 'Reactivity'} ${m.group(2)}');
  }
  if ((m = RegExp(r'^(?:SL|AHL|HL)?(\d+)\.').firstMatch(code)) != null) return ('T${m!.group(1)}', 'Topic ${m.group(1)}');
  return ('zz', 'Other topics');
}

/// Topic name without its code: "A.2 Forces and momentum" → "Forces and momentum".
String topicTitle(String topic) {
  final code = syllabusCode(topic);
  if (code.isEmpty) return topic;
  final t = topic.replaceFirst(_themePrefix, '').trim();
  final long = RegExp(r'^(?:Structure|Reactivity)\s+\d\.\d+\s*[:\-–·]?\s*', caseSensitive: false);
  final out = (long.hasMatch(t) ? t.replaceFirst(long, '') : t.replaceFirst(RegExp(r'^\S+\s*[:\-–·]?\s*'), '')).trim();
  return out.isEmpty ? topic : out;
}

/// Every topic as a coloured cell, grouped by subject and theme.
class TopicMap extends StatelessWidget {
  final List<Map<String, dynamic>> topics;
  final ValueChanged<Map<String, dynamic>> onTap;
  const TopicMap({super.key, required this.topics, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final bySubject = <String, List<Map<String, dynamic>>>{};
    for (final t in topics) {
      bySubject.putIfAbsent(asStr(t['subject_name'], asStr(t['subject'], 'Other')), () => []).add(t);
    }
    final out = <Widget>[];
    for (final e in bySubject.entries) {
      final groups = <String, (String, List<Map<String, dynamic>>)>{};
      for (final t in e.value) {
        final g = topicGroup(asStr(t['topic']));
        groups.putIfAbsent(g.$1, () => (g.$2, []));
        groups[g.$1]!.$2.add(t);
      }
      final keys = groups.keys.toList()..sort();
      out.add(Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 8),
        child: Row(children: [
          SubjectIcon(e.key, size: 18, color: c.ink),
          const SizedBox(width: 8),
          Expanded(child: Text(shortSubject(e.key), style: PPType.body(context, size: 15, weight: FontWeight.w600))),
        ]),
      ));
      final phone = MediaQuery.sizeOf(context).width < 600;
      for (final k in keys) {
        final (label, items) = groups[k]!;
        items.sort((a, b) => syllabusCode(asStr(a['topic'])).compareTo(syllabusCode(asStr(b['topic']))));
        if (phone) {
          // One row per theme: label on the left, one-line code + % chips on the right.
          out.add(Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 82, child: Padding(padding: const EdgeInsets.only(top: 12), child: MonoLabel(label, maxLines: 2, overflow: TextOverflow.ellipsis))),
              Expanded(child: Wrap(spacing: 6, runSpacing: 6, children: [for (final t in items) _chip(context, c, t)])),
            ]),
          ));
        } else {
          out.add(MonoLabel(label));
          out.add(const SizedBox(height: 6));
          out.add(Wrap(spacing: 6, runSpacing: 6, children: [for (final t in items) _cell(context, c, t)]));
          out.add(const SizedBox(height: 12));
        }
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }

  Widget _chip(BuildContext context, PPColors c, Map<String, dynamic> t) {
    final topic = asStr(t['topic']);
    final pct = asInt(t['attempted']) > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
    final band = masteryBand(pct);
    final (fill, ink) = bandColors(c, band);
    final code = syllabusCode(topic);
    return Semantics(
      button: true,
      label: '$topic, ${masteryBandLabel(pct)}',
      excludeSemantics: true,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9), side: BorderSide(color: band == 'none' ? c.line2 : Colors.transparent)),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: () => onTap(t),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text(
                  code.isEmpty ? _shortLabel(topic) : code,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.mono(context, size: 12, weight: FontWeight.w700, color: ink),
                ),
              ),
              const SizedBox(width: 5),
              Text(pct == null ? '—' : '${pct.round()}%', style: PPType.body(context, size: 12, color: ink, height: 1.2)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _cell(BuildContext context, PPColors c, Map<String, dynamic> t) {
    final topic = asStr(t['topic']);
    final pct = asInt(t['attempted']) > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
    final band = masteryBand(pct);
    final (fill, ink) = bandColors(c, band);
    final code = syllabusCode(topic);
    return Semantics(
      button: true,
      label: '$topic, ${masteryBandLabel(pct)}',
      excludeSemantics: true,
      child: Material(
        color: fill,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: band == 'none' ? c.line2 : Colors.transparent)),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => onTap(t),
          child: Container(
            constraints: const BoxConstraints(minWidth: 56, minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(code.isEmpty ? _shortLabel(topic) : code,
                  style: PPType.mono(context, size: 12, weight: FontWeight.w700, color: ink)),
              Text(pct == null ? '—' : '${pct.round()}%', style: PPType.body(context, size: 11, color: ink, height: 1.2)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Cell label for a topic with no syllabus code: its first word, at most 12 letters.
String _shortLabel(String topic) {
  final w = topic.split(RegExp(r'[\s:,·–-]+')).firstWhere((e) => e.isNotEmpty, orElse: () => topic);
  return w.length > 12 ? '${w.substring(0, 11)}…' : w;
}

/// Bottom sheet for one topic: mastery ring, attempts, marks lost, and Practise / Revise.
Future<void> showTopicSheet(BuildContext context, Map<String, dynamic> t, NavController nav, {String? notebookLine, VoidCallback? onContinue}) {
  final c = PPColors.of(context);
  final topic = asStr(t['topic']);
  final subject = asStr(t['subject_name'], asStr(t['subject']));
  final attempted = asInt(t['attempted']);
  final total = asInt(t['total'], asInt(t['total_questions']));
  final correct = asInt(t['correct']);
  final partial = asInt(t['partial']);
  final wrong = asInt(t['wrong']);
  final pct = attempted > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.bg,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SheetHandle(),
          const SizedBox(height: 8),
          Row(children: [
            SizedBox(width: 64, height: 64, child: CustomPaint(painter: MasteryRingPainter(pct == null ? null : pct / 100, c.accent, c.line))),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                MonoLabel('${shortSubject(subject)} · ${topicGroup(topic).$2}'),
                const SizedBox(height: 2),
                Text(topic, style: PPType.display(ctx, size: 20, weight: FontWeight.w600)),
                Text(masteryBandLabel(pct), style: PPType.body(ctx, size: 13, color: c.muted)),
              ]),
            ),
          ]),
          const SizedBox(height: 18),
          Row(children: [
            _kv(ctx, c, 'Tried', total > 0 ? '$attempted of $total' : '$attempted'),
            _kv(ctx, c, 'Got it', '$correct'),
            _kv(ctx, c, 'Partly', '$partial'),
            _kv(ctx, c, 'Missed', '$wrong'),
          ]),
          if (attempted > 0) ...[
            const SizedBox(height: 12),
            Semantics(
              label: 'Marks: $correct got it, $partial partly, $wrong missed',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  height: 8,
                  child: Row(children: [
                    if (correct > 0) Expanded(flex: correct, child: Container(color: c.ok)),
                    if (partial > 0) Expanded(flex: partial, child: Container(color: c.warn)),
                    if (wrong > 0) Expanded(flex: wrong, child: Container(color: c.bad)),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              wrong + partial == 0
                  ? 'No marks lost so far.'
                  : 'Marks lost on ${wrong + partial} of $attempted questions. Redo those first.',
              style: PPType.body(ctx, size: 13, color: c.muted),
            ),
          ],
          if (notebookLine != null) ...[
            const SizedBox(height: 14),
            PPCard(
              radius: 14,
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              onTap: onContinue == null
                  ? null
                  : () {
                      Navigator.pop(ctx);
                      onContinue();
                    },
              child: Row(children: [
                const MonoLabel('Notebook'),
                const SizedBox(width: 10),
                Expanded(child: Text(notebookLine, style: PPType.body(ctx, size: 14))),
                if (onContinue != null) Text('Continue', style: PPType.body(ctx, size: 14, weight: FontWeight.w600)),
              ]),
            ),
          ],
          const SizedBox(height: 18),
          Row(children: [
            Expanded(
              child: PPButton('Revise', expand: true, height: 48, onPressed: () {
                Navigator.pop(ctx);
                nav.openNote(subject: subject, topic: topic);
              }),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: PPButton('Practise', kind: BtnKind.primary, expand: true, height: 48, onPressed: () {
                Navigator.pop(ctx);
                nav.openBank(BankRequest(subject: subject, topic: topic, sort: 'weakest'));
              }),
            ),
          ]),
        ]),
      ),
    ),
  );
}

Widget _kv(BuildContext context, PPColors c, String k, String v) => Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(v, style: PPType.display(context, size: 18, weight: FontWeight.w600)),
        Text(k, style: PPType.body(context, size: 12, color: c.muted, height: 1.2)),
      ]),
    );

/// Ring for a mastery value in 0..1; null means not started (shown as "—"),
/// which is different from 0% (tried, nothing right yet).
class MasteryRingPainter extends CustomPainter {
  final double? value;
  final Color color;
  final Color track;
  final bool label;
  MasteryRingPainter(this.value, this.color, this.track, {this.label = true});
  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide < 50 ? 3.5 : 6.0;
    final r = math.min(size.width, size.height) / 2 - stroke / 2 - 1;
    final center = size.center(Offset.zero);
    final base = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawCircle(center, r, base);
    final v = value;
    if (v != null && v > 0) {
      canvas.drawArc(Rect.fromCircle(center: center, radius: r), -math.pi / 2, 2 * math.pi * v.clamp(0, 1), false,
          base
            ..color = color
            ..strokeCap = StrokeCap.round);
    }
    if (!label) return;
    final tp = TextPainter(
      text: TextSpan(text: v == null ? '—' : '${(v * 100).round()}%', style: TextStyle(fontFamily: 'InterTight', fontSize: 14, fontWeight: FontWeight.w700, color: color)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(MasteryRingPainter old) => old.value != value || old.color != color || old.track != track;
}
