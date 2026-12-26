import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/web_ui.dart';
import 'settings_screen.dart';
import 'today_screen.dart';

typedef _Exam = ({DateTime date, String subject, String level, String source, bool estimate});

/// The website's study plan calendar: a month with exam dates, the days you studied and the study days left, then
/// the chosen day: today's blocks, an exam, what you did, or how far the next exam is.
class PlanCalendarScreen extends StatefulWidget {
  final Map<String, dynamic> plan;
  final List<Map<String, dynamic>> days;
  final ValueChanged<Map<String, dynamic>> onBlock;
  final ValueChanged<String> onSubject;
  const PlanCalendarScreen({super.key, required this.plan, required this.days, required this.onBlock, required this.onSubject});
  @override
  State<PlanCalendarScreen> createState() => _PlanCalendarScreenState();
}

class _PlanCalendarScreenState extends State<PlanCalendarScreen> {
  late Map<String, dynamic> _plan = widget.plan;
  late final DateTime _today = _day(TodayScreen.clock());
  late DateTime _month = DateTime(_today.year, _today.month);
  late DateTime _picked = _today;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  List<_Exam> get _exams {
    final out = <_Exam>[];
    for (final e in asList(_plan['exam_calendar']).map(asMap)) {
      final d = DateTime.tryParse(asStr(e['exam_date']));
      if (d != null) out.add((date: _day(d), subject: asStr(e['subject']), level: asStr(e['level']), source: asStr(e['source']), estimate: asBool(e['is_estimate'])));
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  Map<DateTime, int> get _studied {
    final out = <DateTime, int>{};
    for (final d in widget.days) {
      final k = DateTime.tryParse(asStr(d['date']));
      if (k != null) out[_day(k)] = asInt(d['count'], asInt(d['attempts']));
    }
    return out;
  }

  int get _minutes => asInt(_plan['effective_daily_minutes'], asInt(_plan['daily_minutes_target']));

  Future<void> _settings() async {
    await openStudyPlan(context);
    if (!mounted) return;
    try {
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      final p = asMap(await context.read<AppState>().api.get('/api/study-plan', query: {'tz_offset': '$tz'}));
      if (mounted && p.isNotEmpty) setState(() => _plan = p);
    } catch (_) {
      // Offline: the plan from before stays.
    }
  }

  @override
  Widget build(BuildContext context) {
    final exams = _exams;
    final studied = _studied;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final grid = _grid(context, exams, studied);
    final day = _dayCard(context, exams, studied);
    return Scaffold(
      body: SafeArea(
        child: ThemeBackdrop(
          child: PageBody(
            maxWidth: 1000,
            padding: EdgeInsets.fromLTRB(wide ? 32 : 16, 12, wide ? 32 : 16, 28),
            children: [
              BackBar('Today', trailing: [PPButton('Plan settings', height: 42, onPressed: _settings)]),
              const SizedBox(height: 14),
              _head(context, exams),
              const SizedBox(height: 14),
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: grid),
                  const SizedBox(width: 24),
                  SizedBox(width: 340, child: day),
                ])
              else ...[
                grid,
                const SizedBox(height: 16),
                day,
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Counts to a known date while there is one.
  String _firstIn(List<_Exam> next) {
    final e = next.where((x) => !x.estimate).firstOrNull ?? next.first;
    final n = daysBetween(_today, e.date);
    return 'first in ${e.estimate ? 'about ' : ''}$n day${n == 1 ? '' : 's'}';
  }

  Widget _head(BuildContext context, List<_Exam> exams) {
    final c = PPColors.of(context);
    final next = exams.where((e) => !e.date.isBefore(_today)).toList();
    final line = [
      next.isEmpty ? (exams.isEmpty ? 'No exam dates yet' : 'Your exam dates have passed') : '${next.length} exam${next.length == 1 ? '' : 's'}',
      if (next.isNotEmpty) _firstIn(next),
      if (_minutes > 0) '$_minutes min a day',
    ].join(' · ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const LargeTitle('Study plan'),
      const SizedBox(height: 4),
      Text(line, style: PPType.body(context, size: 14.5, color: c.muted, height: 1.35)),
    ]);
  }

  Widget _grid(BuildContext context, List<_Exam> exams, Map<DateTime, int> studied) {
    final c = PPColors.of(context);
    final last = exams.isEmpty ? null : exams.last.date;
    final maxDay = last == null || last.isBefore(_today) ? _today : last;
    final minDay = studied.keys.fold<DateTime>(_today, (a, b) => b.isBefore(a) ? b : a);
    final canBack = _month.isAfter(DateTime(minDay.year, minDay.month));
    final canNext = _month.isBefore(DateTime(maxDay.year, maxDay.month));
    final lead = _month.weekday - 1; // weeks start on Monday
    final n = DateTime(_month.year, _month.month + 1, 0).day;
    void move(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));
    Widget arrow(String icon, String tip, bool on, int by) => IconButton(
          tooltip: tip,
          onPressed: on ? () => move(by) : null,
          icon: PPIcon(icon, size: 20, color: on ? c.ink : c.line2),
        );
    Widget legend(Widget mark, String t) => Row(mainAxisSize: MainAxisSize.min, children: [mark, const SizedBox(width: 7), Text(t, style: PPType.body(context, size: 13, color: c.muted, height: 1.2))]);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        arrow('chev-left', 'Previous month', canBack, -1),
        Expanded(
          child: Text('${kMonths[_month.month - 1]} ${_month.year}',
              textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 18, weight: FontWeight.w600)),
        ),
        arrow('chev-right', 'Next month', canNext, 1),
        LinkText('Today',
            strong: false,
            onTap: () => setState(() {
                  _month = DateTime(_today.year, _today.month);
                  _picked = _today;
                })),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        for (final d in kWeekdays)
          Expanded(
            child: Text(d.substring(0, 3),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.clip,
                textScaler: TextScaler.noScaling,
                style: PPType.body(context, size: 12, weight: FontWeight.w600, color: c.muted, height: 1.2)),
          ),
      ]),
      const SizedBox(height: 6),
      for (var row = 0; row * 7 < lead + n; row++)
        Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: Row(children: [
            for (var i = 0; i < 7; i++) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(child: Builder(builder: (context) {
                final day = row * 7 + i - lead + 1;
                if (day < 1 || day > n) return const SizedBox(height: 52);
                return _cell(context, DateTime(_month.year, _month.month, day), exams, last, studied);
              })),
            ],
          ]),
        ),
      const SizedBox(height: 6),
      ExcludeSemantics(
        child: Wrap(spacing: 16, runSpacing: 6, children: [
          legend(Container(width: 13, height: 13, decoration: BoxDecoration(color: c.accentSoft, border: Border.all(color: c.accent), borderRadius: BorderRadius.circular(3))), 'Exam'),
          legend(Container(width: 14, height: 4, decoration: BoxDecoration(color: c.accent.withValues(alpha: .4), borderRadius: BorderRadius.circular(2))), 'Study day'),
          legend(Container(width: 8, height: 8, decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle)), 'Studied'),
          legend(Container(width: 11, height: 11, decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle)), 'Today'),
        ]),
      ),
    ]);
  }

  Widget _cell(BuildContext context, DateTime d, List<_Exam> all, DateTime? last, Map<DateTime, int> studied) {
    final c = PPColors.of(context);
    final exams = all.where((e) => e.date == d).toList();
    final isToday = d == _today;
    final past = d.isBefore(_today);
    final planned = !past && exams.isEmpty && last != null && !d.isAfter(last);
    final on = d == _picked;
    final n = studied[d] ?? 0;
    return Semantics(
      button: true,
      selected: on,
      label: [
        dayLine(d),
        if (exams.isNotEmpty) 'exam: ${exams.map((e) => shortSubject(e.subject)).join(', ')}',
        if (n > 0) '$n studied',
        if (isToday) 'today',
      ].join(', '),
      excludeSemantics: true,
      child: Material(
        color: exams.isEmpty ? c.paper.withValues(alpha: past ? .4 : 1) : c.accentSoft,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: on ? c.primary : (exams.isEmpty ? c.line : c.accent), width: on ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _picked = d),
          child: SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Column(children: [
                Container(
                  width: 25,
                  height: 25,
                  alignment: Alignment.center,
                  decoration: isToday ? BoxDecoration(color: c.primary, shape: BoxShape.circle) : null,
                  child: Text('${d.day}',
                      textScaler: TextScaler.noScaling,
                      style: PPType.body(context,
                          size: 14, weight: past ? FontWeight.w400 : FontWeight.w600, color: isToday ? c.onPrimary : (past ? c.muted : c.ink), height: 1.1)),
                ),
                const Spacer(),
                if (exams.isNotEmpty)
                  SubjectIcon(exams.first.subject, size: 15, color: subjectTone(exams.first.subject, dark: c.dark))
                else if (planned)
                  Container(height: 4, decoration: BoxDecoration(color: c.accent.withValues(alpha: .4), borderRadius: BorderRadius.circular(2)))
                else if (n > 0)
                  Container(width: 7, height: 7, decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle)),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// The chosen day.
  Widget _dayCard(BuildContext context, List<_Exam> exams, Map<DateTime, int> studied) {
    final c = PPColors.of(context);
    final onDay = exams.where((e) => e.date == _picked).toList();
    final upcoming = exams.where((e) => !e.date.isBefore(_today)).toList();
    Widget caption(String t) => Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: MonoLabel(t, size: 12));
    Widget note(String t) => Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4)));
    Widget strong(String t) => Text(t, style: PPType.body(context, size: 15.5, height: 1.4));
    String named(_Exam e) => '${shortSubject(e.subject)}${e.level.isEmpty ? '' : ' ${e.level}'}';

    final body = <Widget>[
      Row(children: [
        Flexible(child: Text(dayLine(_picked), maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.display(context, size: 19, weight: FontWeight.w600))),
        if (_picked == _today) ...[
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: ShapeDecoration(color: c.primary, shape: const StadiumBorder()),
            child: Text('Today', style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: c.onPrimary, height: 1.15)),
          ),
        ],
      ]),
      if (onDay.isNotEmpty) ...[
        caption(onDay.length == 1 ? 'Exam' : 'Exams'),
        for (final e in onDay)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              SubjectThumb(e.subject, size: 42),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(named(e), style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3)),
                  if (e.estimate || e.source.isNotEmpty) Text(e.estimate ? 'Estimated date' : e.source, style: PPType.body(context, size: 13, color: c.muted, height: 1.3)),
                ]),
              ),
              if (!_picked.isBefore(_today) && e.estimate) ...[PPButton('Set date', height: 42, onPressed: _settings), const SizedBox(width: 8)],
              if (!_picked.isBefore(_today))
                PPButton('Practise ${shortSubject(e.subject)}', height: 42, onPressed: () {
                  Navigator.of(context).pop();
                  widget.onSubject(e.subject);
                }),
            ]),
          ),
      ],
    ];
    if (_picked == _today) {
      final blocks = asList(_plan['today_schedule']).map(asMap).where((b) => asStr(b['topic']).isNotEmpty).toList();
      body.add(caption('Today\'s blocks'));
      if (blocks.isEmpty) body.add(note('Nothing planned for today.'));
      for (var i = 0; i < blocks.length; i++) {
        body.add(PlanBlockRow(
          block: blocks[i],
          done: asBool(blocks[i]['done']) || asBool(blocks[i]['completed']) || asStr(blocks[i]['status']) == 'done',
          last: i == blocks.length - 1,
          onTap: () {
            Navigator.of(context).pop();
            widget.onBlock(blocks[i]);
          },
        ));
      }
    } else if (_picked.isBefore(_today)) {
      final n = studied[_picked];
      if (n != null && n > 0) {
        body.addAll([caption('You studied'), strong('$n question${n == 1 ? '' : 's'}')]);
      } else {
        body.add(note(n == null ? 'Before your activity history starts.' : 'No practice that day.'));
      }
    } else if (onDay.isEmpty) {
      final next = exams.where((e) => !e.date.isBefore(_picked)).firstOrNull;
      if (next != null) {
        final left = daysBetween(_picked, next.date);
        body.addAll([
          caption('Study day'),
          strong('${_minutes > 0 ? 'About $_minutes min. ' : ''}$left day${left == 1 ? '' : 's'} before ${shortSubject(next.subject)}.'),
          note('Each day\'s blocks are picked that morning from how your practice is going.'),
        ]);
      } else {
        body.add(note(exams.isEmpty ? 'Add your exam dates in Plan settings to see the study days before them.' : 'After your last exam. Set new dates in Plan settings.'));
      }
    }
    if (upcoming.isNotEmpty) {
      body.add(caption('Your exams'));
      for (final e in upcoming) {
        body.add(InkWell(
          onTap: () => setState(() {
            _picked = e.date;
            _month = DateTime(e.date.year, e.date.month);
          }),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(children: [
              SubjectIcon(e.subject, size: 16, color: subjectTone(e.subject, dark: c.dark)),
              const SizedBox(width: 9),
              Expanded(child: Text(named(e), style: PPType.body(context, size: 15, weight: e.date == _picked ? FontWeight.w600 : FontWeight.w500, height: 1.3))),
              const SizedBox(width: 8),
              Text('${e.estimate ? 'about ' : ''}${shortDate(e.date)}', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
            ]),
          ),
        ));
      }
    }
    return PPCard(padding: const EdgeInsets.all(18), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: body));
  }
}
