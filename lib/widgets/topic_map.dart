import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/api.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';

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

/// Every topic as a readable, mastery-coloured row grouped by subject and collapsible theme.
/// Keeps a glanceable heatmap strip on every theme header while showing real topic titles.
class TopicMap extends StatefulWidget {
  final List<Map<String, dynamic>> topics;
  final ValueChanged<Map<String, dynamic>> onTap;
  const TopicMap({super.key, required this.topics, required this.onTap});

  @override
  State<TopicMap> createState() => _TopicMapState();
}

class _TopicMapState extends State<TopicMap> {
  String _selectedSubject = '';
  bool _weakestFirst = false;
  final Set<String> _expandedThemes = <String>{};
  bool _initializedExpansion = false;

  Map<String, List<Map<String, dynamic>>> _groupBySubject(List<Map<String, dynamic>> list) {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final t in list) {
      map.putIfAbsent(asStr(t['subject_name'], asStr(t['subject'], 'Other')), () => []).add(t);
    }
    return map;
  }

  void _syncSelection(Map<String, List<Map<String, dynamic>>> bySubject) {
    if (bySubject.isEmpty) {
      _selectedSubject = '';
      _expandedThemes.clear();
      _initializedExpansion = false;
      return;
    }
    if (_selectedSubject.isEmpty || !bySubject.containsKey(_selectedSubject)) {
      // Pick the subject with attempted topics & lowest average mastery first, else the first subject.
      String pick = bySubject.keys.first;
      double bestScore = double.infinity;
      for (final e in bySubject.entries) {
        final attempted = e.value.where((t) => asInt(t['attempted']) > 0).toList();
        if (attempted.isEmpty) continue;
        final avg = attempted.fold<double>(0, (sum, t) => sum + (asDoubleOrNull(t['mastery_pct']) ?? 0)) / attempted.length;
        if (avg < bestScore) {
          bestScore = avg;
          pick = e.key;
        }
      }
      _selectedSubject = pick;
      _initializedExpansion = false;
    }
    if (!_initializedExpansion) {
      _seedExpandedForSubject(bySubject[_selectedSubject] ?? const []);
      _initializedExpansion = true;
    }
  }

  void _seedExpandedForSubject(List<Map<String, dynamic>> items) {
    _expandedThemes.clear();
    final groups = _groupThemes(items);
    if (groups.isEmpty) return;
    final keys = groups.keys.toList()..sort();
    // If there are only 1-2 themes, open them all; otherwise open the weakest theme (or first).
    if (keys.length <= 2) {
      _expandedThemes.addAll(keys);
      return;
    }
    String weakestKey = keys.first;
    double lowestAvg = double.infinity;
    for (final k in keys) {
      final list = groups[k]!.$2;
      final tried = list.where((t) => asInt(t['attempted']) > 0).toList();
      if (tried.isEmpty) continue;
      final avg = tried.fold<double>(0, (s, t) => s + (asDoubleOrNull(t['mastery_pct']) ?? 0)) / tried.length;
      if (avg < lowestAvg) {
        lowestAvg = avg;
        weakestKey = k;
      }
    }
    _expandedThemes.add(weakestKey);
  }

  Map<String, (String, List<Map<String, dynamic>>)> _groupThemes(List<Map<String, dynamic>> list) {
    final groups = <String, (String, List<Map<String, dynamic>>)>{};
    for (final t in list) {
      final g = topicGroup(asStr(t['topic']));
      groups.putIfAbsent(g.$1, () => (g.$2, []));
      groups[g.$1]!.$2.add(t);
    }
    return groups;
  }

  @override
  void didUpdateWidget(covariant TopicMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.topics != widget.topics) {
      final bySubject = _groupBySubject(widget.topics);
      if (_selectedSubject.isNotEmpty && !bySubject.containsKey(_selectedSubject)) {
        _selectedSubject = '';
        _initializedExpansion = false;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bySubject = _groupBySubject(widget.topics);
    _syncSelection(bySubject);
    if (bySubject.isEmpty) return const SizedBox.shrink();

    final subjects = bySubject.keys.toList();
    final activeItems = bySubject[_selectedSubject] ?? const <Map<String, dynamic>>[];
    final groups = _groupThemes(activeItems);
    final keys = groups.keys.toList()..sort();
    final allExpanded = keys.isNotEmpty && keys.every(_expandedThemes.contains);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (subjects.length > 1) ...[
        SizedBox(
          height: 40 + (scale - 1) * 28,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: subjects.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final sj = subjects[i];
              return PPChip(
                shortSubject(sj),
                icon: subjectIconKey(sj),
                selected: sj == _selectedSubject,
                onTap: () => setState(() {
                  _selectedSubject = sj;
                  _seedExpandedForSubject(bySubject[sj] ?? const []);
                }),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
      ],
      // Compact 4-band mastery legend + quick sort & expand/collapse controls.
      Wrap(
        spacing: 10,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _legendDot(context, c, 'none', 'New'),
            _legendDot(context, c, 'weak', '<50%'),
            _legendDot(context, c, 'building', '<75%'),
            _legendDot(context, c, 'strong', '75%+'),
          ]),
          Wrap(spacing: 4, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _weakestFirst = !_weakestFirst),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  _weakestFirst ? 'Syllabus' : 'Weakest',
                  style: PPType.mono(context, size: 10.5, color: _weakestFirst ? c.accent : c.muted),
                ),
              ),
            ),
            if (keys.length > 1)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() {
                  if (allExpanded) {
                    _expandedThemes.clear();
                  } else {
                    _expandedThemes.addAll(keys);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    allExpanded ? 'Collapse' : 'Expand all',
                    style: PPType.mono(context, size: 10.5, color: c.accent),
                  ),
                ),
              ),
          ]),
        ],
      ),
      const SizedBox(height: 10),
      for (final k in keys) ...[
        _themeCard(context, c, k, groups[k]!.$1, groups[k]!.$2, reduce),
        const SizedBox(height: 8),
      ],
    ]);
  }

  Widget _legendDot(BuildContext context, PPColors c, String band, String label) {
    final (fill, _) = bandColors(c, band);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(2.5),
          border: band == 'none' ? Border.all(color: c.line2) : null,
        ),
      ),
      const SizedBox(width: 4),
      Text(label, style: PPType.body(context, size: 11, color: c.muted, height: 1.1)),
    ]);
  }

  Widget _themeCard(BuildContext context, PPColors c, String key, String label, List<Map<String, dynamic>> rawItems, bool reduce) {
    final items = List<Map<String, dynamic>>.of(rawItems);
    if (_weakestFirst) {
      items.sort((a, b) {
        final pa = asInt(a['attempted']) > 0 ? (asDoubleOrNull(a['mastery_pct']) ?? 101.0) : 101.0;
        final pb = asInt(b['attempted']) > 0 ? (asDoubleOrNull(b['mastery_pct']) ?? 101.0) : 101.0;
        final cmp = pa.compareTo(pb);
        return cmp != 0 ? cmp : syllabusCode(asStr(a['topic'])).compareTo(syllabusCode(asStr(b['topic'])));
      });
    } else {
      items.sort((a, b) => syllabusCode(asStr(a['topic'])).compareTo(syllabusCode(asStr(b['topic']))));
    }

    final tried = items.where((t) => asInt(t['attempted']) > 0).toList();
    final avgPct = tried.isEmpty
        ? null
        : (tried.fold<double>(0, (s, t) => s + (asDoubleOrNull(t['mastery_pct']) ?? 0)) / tried.length).round();
    final open = _expandedThemes.contains(key);

    return Material(
      color: c.paper,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          onTap: () => setState(() {
            if (open) {
              _expandedThemes.remove(key);
            } else {
              _expandedThemes.add(key);
            }
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PPType.body(context, size: 13.5, weight: FontWeight.w600, height: 1.2),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${tried.length}/${items.length}${avgPct == null ? '' : ' · $avgPct%'}',
                      style: PPType.mono(context, size: 10.5, color: c.muted),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  // Inline mini heat-strip: instant macro scan even when collapsed.
                  Wrap(spacing: 3, runSpacing: 3, children: [
                    for (final t in items)
                      Builder(builder: (_) {
                        final pct = asInt(t['attempted']) > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
                        final band = masteryBand(pct);
                        final (fill, _) = bandColors(c, band);
                        return Container(
                          width: 14,
                          height: 6,
                          decoration: BoxDecoration(
                            color: band == 'none' ? c.surface2 : fill,
                            borderRadius: BorderRadius.circular(2),
                            border: band == 'none' ? Border.all(color: c.line2, width: 0.7) : null,
                          ),
                        );
                      }),
                  ]),
                ]),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: open ? 0.5 : 0.0,
                duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: PPIcon('chev-down', size: 16, color: c.muted),
              ),
            ]),
          ),
        ),
        if (reduce)
          if (open)
            Column(children: [
              for (var i = 0; i < items.length; i++) _topicRow(context, c, items[i]),
            ])
          else
            const SizedBox.shrink()
        else
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open
                ? Column(children: [
                    for (var i = 0; i < items.length; i++) _topicRow(context, c, items[i]),
                  ])
                : const SizedBox.shrink(),
          ),
      ]),
    );
  }

  Widget _topicRow(BuildContext context, PPColors c, Map<String, dynamic> t) {
    final topic = asStr(t['topic']);
    final pct = asInt(t['attempted']) > 0 ? asDoubleOrNull(t['mastery_pct']) : null;
    final band = masteryBand(pct);
    final (fill, ink) = bandColors(c, band);
    final code = syllabusCode(topic);
    final title = topicTitle(topic);
    final rowBg = band == 'none'
        ? Colors.transparent
        : (band == 'strong' ? c.accent.withValues(alpha: 0.14) : fill.withValues(alpha: 0.55));
    final barColor = band == 'none' ? c.line2 : (band == 'strong' ? c.accent : fill);

    return Semantics(
      button: true,
      label: '$topic, ${masteryBandLabel(pct)}',
      excludeSemantics: true,
      child: Material(
        color: rowBg,
        child: InkWell(
          onTap: () => widget.onTap(t),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            padding: const EdgeInsets.fromLTRB(0, 8, 10, 8),
            child: Row(children: [
              Container(
                width: 4,
                height: 24,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: barColor,
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
                ),
              ),
              if (code.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: band == 'strong' ? c.accent : c.surface2,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    code,
                    style: PPType.mono(context, size: 10.5, weight: FontWeight.w700, color: band == 'strong' ? c.onAccent : c.ink),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: PPType.body(context, size: 13, weight: FontWeight.w500, color: c.ink, height: 1.25),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: band == 'none' ? Colors.transparent : fill,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  pct == null ? '—' : '${pct.round()}%',
                  style: PPType.mono(context, size: 11.5, weight: FontWeight.w700, color: band == 'none' ? c.muted : ink),
                ),
              ),
              const SizedBox(width: 2),
              PPIcon('chev-right', size: 14, color: c.muted),
            ]),
          ),
        ),
      ),
    );
  }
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
