import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/coursework.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/web_ui.dart';

/// One step of a checklist; [crit] is the criterion it earns marks for, or null.
class CWStep {
  final String id;
  final String title;
  final String sub;
  final int? crit;
  final List<String> items;
  const CWStep(this.id, this.title, this.sub, this.crit, this.items);
}

/// A piece of work with its steps.
class CWDoc {
  final String key;
  final String name;
  final String short;
  final String subject;
  final String facts;
  final String note;
  final List<String> crit;
  final List<CWStep> steps;
  /// Which exams the criteria are for, where the last exams of the course are known.
  final String exams;
  const CWDoc(this.key, this.name, this.short, this.subject, this.facts, this.note, this.exams, this.crit, this.steps);
  int get count => steps.fold(0, (a, s) => a + s.items.length);
}

/// Coursework checklists, the website's own (13-coursework-steps.js, exported to assets/coursework_steps.json).
class CWSteps {
  static Map<String, dynamic>? _raw;
  static bool get ready => _raw != null;
  static Future<void> load() async => _raw ??= asMap(jsonDecode(await rootBundle.loadString('assets/coursework_steps.json')));

  static const _subjects = [
    ('physics', 'physics', 'sci'),
    ('chemistry', 'chem', 'sci'),
    ('biology', 'biolog', 'sci'),
    ('maths', 'math', 'math'),
    ('economics', 'econom', 'econ'),
    ('business', 'business', 'bus'),
    ('history', 'history', 'hist'),
  ];

  static CWDoc _doc(String key, String scheme, String name, String short, [String subject = '']) {
    final d = asMap(_raw?[scheme]);
    return CWDoc(key, name, short, subject, asStr(d['facts']), asStr(d['note']), asStr(d['exams']), [for (final x in asList(d['crit'])) '${x[0]}'],
        [for (final p in asList(d['steps'])) CWStep('${p[0]}', '${p[1]}', '${p[2]}', p[3] == null ? null : asInt(p[3]), [for (final i in asList(p[4])) '$i'])]);
  }

  static List<CWDoc> docs(String kind, List<String> mine) {
    if (!ready) return const [];
    if (kind == 'EE') return [_doc('ee', 'ee', 'Extended essay', 'Extended essay')];
    if (kind == 'TOK') return [_doc('tok_essay', 'tok_essay', 'TOK essay', 'Essay'), _doc('tok_exh', 'tok_exh', 'TOK exhibition', 'Exhibition')];
    final pool = mine.isEmpty ? const ['IB Physics', 'IB Chemistry', 'IB Biology', 'IB Mathematics: Analysis and Approaches', 'IB Economics'] : mine;
    final out = <CWDoc>[];
    for (final s in pool) {
      final hit = _subjects.where((x) => s.toLowerCase().contains(x.$2)).firstOrNull;
      if (hit == null || out.any((d) => d.key == 'ia_${hit.$1}')) continue;
      // The next course ("First Assessment 2029"): these criteria are not its own.
      final starts = int.tryParse(RegExp(r'\(First Assessment (\d{4})\)', caseSensitive: false).firstMatch(s)?.group(1) ?? '') ?? 0;
      final until = asInt(asMap(_raw?[hit.$3])['until']);
      if (until > 0 && starts > until) continue;
      final short = shortSubject(s);
      out.add(_doc('ia_${hit.$1}', hit.$3, hit.$1 == 'maths' ? 'Maths exploration' : '$short IA', short, s));
    }
    return out;
  }
}

/// The checklist for one piece of work, picked from your subjects.
class CourseworkChecklist extends StatefulWidget {
  final String kind;
  const CourseworkChecklist({super.key, required this.kind});
  @override
  State<CourseworkChecklist> createState() => _CourseworkChecklistState();
}

class _CourseworkChecklistState extends State<CourseworkChecklist> {
  String _piece = '';

  @override
  void initState() {
    super.initState();
    if (!CWSteps.ready) {
      CWSteps.load().then((_) {
        if (mounted) setState(() {});
      }).ignore();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!CWSteps.ready) return const SizedBox(height: 120);
    final c = PPColors.of(context);
    final mine = context.select<AppState, String>((s) => (s.user?.subjects ?? []).map((p) => p.subject).join('\n'));
    final docs = CWSteps.docs(widget.kind, mine.isEmpty ? const [] : mine.split('\n'));
    final doc = docs.where((d) => d.key == _piece).firstOrNull ?? docs.firstOrNull;
    if (doc == null) {
      return PPCard(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('No checklist for your subjects yet', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 6),
          Text('There are checklists for the sciences, maths, economics, business management and history.', style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (docs.length > 1) ...[
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(children: [
            for (final (i, d) in docs.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              SubjectChip(d.short, subject: d.subject, selected: d.key == doc.key, onTap: () => setState(() => _piece = d.key)),
            ],
          ]),
        ),
        const SizedBox(height: 12),
      ],
      CourseworkStepCard(doc, key: ValueKey(doc.key)),
    ]);
  }
}

/// One piece of work: its banner, the draft date, how far you are, and the numbered steps to tick off.
class CourseworkStepCard extends StatefulWidget {
  final CWDoc doc;
  const CourseworkStepCard(this.doc, {super.key});
  @override
  State<CourseworkStepCard> createState() => _CourseworkStepCardState();
}

class _CourseworkStepCardState extends State<CourseworkStepCard> {
  String? _openStep; // null: the first unfinished step

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final app = context.watch<AppState>();
    final doc = widget.doc;
    final saved = asMap(app.coursework[doc.key]);
    final ticks = {for (final t in asList(saved['done'])) '$t'};
    int done(CWStep s) => [for (var i = 0; i < s.items.length; i++) if (ticks.contains('${s.id}$i')) i].length;
    final total = doc.steps.fold<int>(0, (a, s) => a + done(s));
    final open = _openStep ?? doc.steps.where((s) => done(s) < s.items.length).firstOrNull?.id ?? '';
    return PPCard(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (doc.subject.isNotEmpty) SubjectBanner(subject: doc.subject, height: 92),
        Padding(
          padding: EdgeInsets.fromLTRB(18, doc.subject.isEmpty ? 20 : 10, 18, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: Text(doc.name, style: PPType.display(context, size: 22, weight: FontWeight.w600))),
            const SizedBox(height: 5),
            Text(doc.facts, style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
            if (doc.exams.isNotEmpty) ...[const SizedBox(height: 4), Text(doc.exams, style: PPType.body(context, size: 14, color: c.muted, height: 1.4))],
            if (doc.note.isNotEmpty) ...[const SizedBox(height: 4), Text(doc.note, style: PPType.body(context, size: 13, color: c.muted, height: 1.4))],
            const SizedBox(height: 12),
            _due(context, c, app, DateTime.tryParse(asStr(saved['due']))),
            const SizedBox(height: 14),
            Semantics(
              label: 'Steps done: $total of ${doc.count}',
              excludeSemantics: true,
              child: Row(children: [
                Expanded(child: SoftBar(doc.count == 0 ? 0 : total / doc.count, tint: c.ok, height: 6)),
                const SizedBox(width: 12),
                Text('$total of ${doc.count}', style: PPType.body(context, size: 14, height: 1.2)),
              ]),
            ),
            const SizedBox(height: 14),
            for (final (i, s) in doc.steps.indexed) _step(context, c, app, i, s, ticks, done(s), s.id == open),
            const SizedBox(height: 4),
            Text('A guide to the task, not the official text. Your teacher\'s deadlines and advice come first.',
                style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
          ]),
        ),
      ]),
    );
  }

  Widget _due(BuildContext context, PPColors c, AppState app, DateTime? due) {
    final key = widget.doc.key;
    Future<void> pick() async {
      final today = DateUtils.dateOnly(DateTime.now());
      final init = due ?? today.add(const Duration(days: 30));
      final d = await showDatePicker(
        context: context,
        initialDate: init,
        firstDate: init.isBefore(today) ? init : today,
        lastDate: DateTime(today.year + 3, 12, 31),
        helpText: 'Draft due',
      );
      if (d != null) app.saveCoursework(key, due: '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}');
    }

    final n = due == null ? 0 : daysBetween(DateTime.now(), due);
    final left = n == 0 ? 'due today' : (n > 0 ? '$n day${n == 1 ? '' : 's'} left' : '${-n} day${n == -1 ? '' : 's'} ago');
    return Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('Draft due', style: PPType.body(context, size: 14.5, height: 1.2)),
      PPButton(due == null ? 'Set a date' : shortDate(due), icon: 'calendar', height: 42, onPressed: pick),
      if (due != null) ...[
        Text(left, style: PPType.body(context, size: 13, color: c.muted, height: 1.2)),
        IconButton(tooltip: 'Remove the draft date', onPressed: () => app.saveCoursework(key, due: ''), icon: PPIcon('close', size: 15, color: c.muted)),
      ],
    ]);
  }

  Widget _step(BuildContext context, PPColors c, AppState app, int i, CWStep s, Set<String> ticks, int n, bool open) {
    final doc = widget.doc;
    final full = n == s.items.length;
    final tint = s.crit == null ? c.muted : CWLook.criterion(s.crit! % 5 + 1, dark: c.dark);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: () => setState(() => _openStep = open ? '' : s.id),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 30,
                height: 30,
                margin: const EdgeInsets.only(top: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: full ? c.ok : Colors.transparent,
                  border: full ? null : Border.all(color: s.crit == null ? c.line2 : tint, width: 1.5),
                ),
                child: full
                    ? PPIcon('check', size: 15, color: c.dark ? c.bg : Colors.white, stroke: 2.8)
                    : Text('${i + 1}', textScaler: TextScaler.noScaling, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: s.crit == null ? c.ink : tint, height: 1)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.title, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
                  const SizedBox(height: 2),
                  Text(s.sub, style: PPType.body(context, size: 14, color: c.muted, height: 1.35)),
                  if (s.crit != null && doc.crit.length > 1 && s.crit! < doc.crit.length)
                    Text(doc.crit[s.crit!], style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: tint, height: 1.4)),
                ]),
              ),
              const SizedBox(width: 8),
              Text('$n of ${s.items.length}', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
            ]),
          ),
        ),
        AnimatedSize(
          duration: PPMotion.of(context, PPMotion.medium),
          curve: PPMotion.easeOut,
          alignment: Alignment.topCenter,
          child: !open
              ? const SizedBox(width: double.infinity)
              : Container(
                  margin: const EdgeInsets.only(top: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: s.crit == null ? c.surface2 : Color.alphaBlend(tint.withValues(alpha: .08), c.paper),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(children: [
                    for (final (j, text) in s.items.indexed)
                      Builder(builder: (context) {
                        final id = '${s.id}$j';
                        final on = ticks.contains(id);
                        return Semantics(
                          checked: on,
                          label: text,
                          excludeSemantics: true,
                          child: InkWell(
                            onTap: () {
                              // The step stays open after its last tick.
                              setState(() => _openStep = s.id);
                              app.saveCoursework(doc.key, tick: id, on: !on);
                            },
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Container(
                                    width: 22,
                                    height: 22,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: on ? tint : c.paper,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: on ? tint : c.line2, width: 1.5),
                                    ),
                                    child: on ? PPIcon('check', size: 14, color: c.dark ? c.bg : Colors.white, stroke: 2.8) : null,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(child: Text(text, style: PPType.body(context, size: 15, color: on ? c.muted : c.ink, height: 1.4))),
                                ]),
                              ),
                            ),
                          ),
                        );
                      }),
                  ]),
                ),
        ),
      ]),
    );
  }
}
