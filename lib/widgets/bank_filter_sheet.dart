import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/bank_filters.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import 'common.dart';
import 'icons.dart';

/// Multi-select Season chips: Any, May, November.
class SeasonChips extends StatelessWidget {
  final Set<String> selected;
  final ValueChanged<String> onToggle;
  const SeasonChips({super.key, required this.selected, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      PPChip('Any', selected: selected.isEmpty, onTap: () => onToggle('')),
      for (final s in BankFilters.knownSeasons)
        PPChip(BankFilters.seasonLabel(s), selected: selected.contains(s), onTap: () => onToggle(s)),
    ]);
  }
}

/// Multi-select Time zone chips: Any, TZ1, TZ2, TZ3, No zone.
class ZoneChips extends StatelessWidget {
  final Set<String> selected;
  final ValueChanged<String> onToggle;
  const ZoneChips({super.key, required this.selected, required this.onToggle});

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      PPChip('Any', selected: selected.isEmpty, onTap: () => onToggle('')),
      for (final z in BankFilters.knownZones)
        PPChip(BankFilters.zoneLabel(z), selected: selected.contains(z), onTap: () => onToggle(z)),
    ]);
  }
}

/// Tappable single-year chips paired with the Exam years range slider.
class YearPickerChips extends StatefulWidget {
  final int minYear;
  final int maxYear;
  final Set<int> selected;
  final ValueChanged<int> onToggle;
  const YearPickerChips({
    super.key,
    required this.minYear,
    required this.maxYear,
    required this.selected,
    required this.onToggle,
  });

  @override
  State<YearPickerChips> createState() => _YearPickerChipsState();
}

class _YearPickerChipsState extends State<YearPickerChips> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final all = [for (var y = widget.maxYear; y >= widget.minYear; y--) y];
    final recentCutoff = widget.maxYear - 7;
    final visible = _expanded
        ? all
        : [
            for (final y in all)
              if (y >= recentCutoff || widget.selected.contains(y)) y,
          ];
    final hasEarlier = all.length > visible.length;
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final y in visible)
        PPChip('$y', selected: widget.selected.contains(y), onTap: () => widget.onToggle(y)),
      if (hasEarlier)
        PPChip('Earlier…', onTap: () => setState(() => _expanded = true))
      else if (_expanded && all.length > 8)
        PPChip('Fewer', onTap: () => setState(() => _expanded = false)),
    ]);
  }
}

/// Sort chips shared by the filter sheet and Packs "More options".
class SortChips extends StatelessWidget {
  final String selected;
  final ValueChanged<String> onSelect;
  const SortChips({super.key, required this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final so in BankFilters.sortChoices)
        PPChip(so.$2, selected: selected == so.$1, onTap: () => onSelect(so.$1)),
    ]);
  }
}

/// Shared filter sheet used by Questions and Today ("Choose your own").
Future<bool?> showBankFiltersSheet({
  required BuildContext context,
  required BankFilters filters,
  required Map<String, dynamic> facets,
  Future<Map<String, dynamic>?>? loadFacets,
  String confirmLabel = 'Show questions',
  bool showViewToggle = true,
  VoidCallback? onReset,
}) {
  var liveFacets = facets;
  var facetsHooked = false;
  final s = context.read<AppState>();
  final myCanon = (s.user?.subjects ?? []).map((e) => canonicalSubjectName(e.subject)).where((e) => e.isNotEmpty).toList();
  final currentYear = DateTime.now().year;

  return PPSheet.show<bool>(
    context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setSt) {
      if (!facetsHooked && loadFacets != null) {
        facetsHooked = true;
        loadFacets.then((next) {
          if (next != null && next.isNotEmpty && ctx.mounted) {
            setSt(() => liveFacets = next);
          }
        }).catchError((_) {});
      }

      final c = PPColors.of(ctx);
      final view = ctx.watch<AppState>().bankView;
      Widget label(String t) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 8), child: MonoLabel(t));

      final rawSubjects = asList(liveFacets['subjects']).map(asMap).toList();
      final rawTopics = asList(liveFacets['topics']).map(asMap).toList();
      final papers = asList(liveFacets['papers']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();

      final subjTopicsByCanon = <String, Map<String, int>>{};
      final subjCountByCanon = <String, int>{};
      final allSubjNames = <String>[];
      for (final sj in rawSubjects) {
        final rawName = asStr(sj['name']);
        final canon = canonicalSubjectName(rawName);
        if (canon.isEmpty) continue;
        allSubjNames.add(canon);
        subjCountByCanon[canon] = (subjCountByCanon[canon] ?? 0) + asInt(sj['count']);
        final tMap = subjTopicsByCanon.putIfAbsent(canon, () => <String, int>{});
        for (final t in asList(sj['topics']).map(asMap)) {
          final tn = asStr(t['name']);
          if (tn.isNotEmpty) tMap[tn] = (tMap[tn] ?? 0) + asInt(t['count']);
        }
      }
      final dedupedSubjects = dedupeCanonicalSubjects(allSubjNames, preferred: myCanon);

      List<PPPickerOption> topicOptionsFor(String selectedSubj) {
        final canonSel = canonicalSubjectName(selectedSubj);
        if (canonSel.isNotEmpty && (subjTopicsByCanon[canonSel]?.isNotEmpty ?? false)) {
          final entries = subjTopicsByCanon[canonSel]!.entries.toList()
            ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
          return [
            for (final e in entries) PPPickerOption(id: e.key, label: e.key, count: e.value > 0 ? e.value : null),
          ];
        }
        final merged = <String, int>{};
        for (final t in rawTopics) {
          final tn = asStr(t['name']);
          if (tn.isNotEmpty) merged[tn] = (merged[tn] ?? 0) + asInt(t['count']);
        }
        final entries = merged.entries.toList()..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
        return [
          for (final e in entries) PPPickerOption(id: e.key, label: e.key, count: e.value > 0 ? e.value : null),
        ];
      }

      final activeSubjCanon = canonicalSubjectName(filters.subject);
      final inlineSubjs = dedupedSubjects.take(6).toList();
      if (activeSubjCanon.isNotEmpty && !inlineSubjs.contains(activeSubjCanon) && dedupedSubjects.contains(activeSubjCanon)) {
        inlineSubjs.add(activeSubjCanon);
      }
      final hasMoreSubjs = dedupedSubjects.length > inlineSubjs.length;
      final availTopicOpts = topicOptionsFor(activeSubjCanon);
      final levelSubjects = filters.myOnly ? (s.user?.subjects ?? const <SubjectPref>[]) : const <SubjectPref>[];

      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(children: [
          const SheetHandle(),
          Expanded(
            child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
              Row(children: [
                Expanded(child: Text('Filters', style: PPType.display(ctx, size: 22, weight: FontWeight.w600))),
                PPButton('Reset', kind: BtnKind.ghost, onPressed: () {
                  setSt(() => filters.reset());
                  onReset?.call();
                }),
              ]),
              label('Show'),
              WideSegmented<bool>(
                options: const [(true, 'My subjects'), (false, 'All IB')],
                value: filters.myOnly,
                onChanged: (v) => setSt(() {
                  filters.myOnly = v;
                  filters.subject = '';
                  filters.topics = {};
                }),
              ),
              if (showViewToggle) ...[
                label('View'),
                WideSegmented<String>(
                  options: const [('list', 'List'), ('feed', 'Scroll')],
                  value: view,
                  onChanged: (v) => s.setBankView(v),
                ),
              ],
              label('Status'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final st in const [('', 'All'), ('unseen', 'Unseen'), ('mistakes', 'Mistakes'), ('correct', 'Mastered'), ('bookmarked', 'Saved')])
                  PPChip(st.$2,
                      selected: switch (st.$1) {
                        '' => filters.statusValues.isEmpty && !filters.saved,
                        'bookmarked' => filters.saved,
                        _ => filters.statusValues.contains(st.$1),
                      },
                      onTap: () => setSt(() => filters.toggleStatus(st.$1))),
              ]),
              label('Subject'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                PPChip('Any', selected: activeSubjCanon.isEmpty, onTap: () => setSt(() {
                      filters.subject = '';
                      filters.topics = {};
                    })),
                for (final sj in inlineSubjs)
                  PPChip(
                    shortSubject(sj),
                    icon: subjectIconKey(sj),
                    selected: activeSubjCanon == sj,
                    onTap: () => setSt(() {
                      filters.subject = sj;
                      filters.topics = {};
                    }),
                  ),
                if (hasMoreSubjs)
                  PPChip('More…', onTap: () async {
                    final picked = await showSearchablePickerSheet(
                      context: ctx,
                      title: 'Subject',
                      searchHint: 'Search subjects…',
                      multiSelect: false,
                      allOptionLabel: 'Any subject',
                      initialSelected: activeSubjCanon.isEmpty ? {} : {activeSubjCanon},
                      options: [
                        for (final sj in dedupedSubjects)
                          PPPickerOption(
                            id: sj,
                            label: shortSubject(sj),
                            icon: subjectIconKey(sj),
                            count: (subjCountByCanon[sj] ?? 0) > 0 ? subjCountByCanon[sj] : null,
                          ),
                      ],
                    );
                    if (picked != null && ctx.mounted) {
                      setSt(() {
                        filters.subject = picked.isEmpty ? '' : picked.first;
                        filters.topics = {};
                      });
                    }
                  }),
              ]),
              if (availTopicOpts.isNotEmpty) ...[
                label('Syllabus topics'),
                PPPickerField(
                  label: filters.topics.length == 1 ? filters.topicLabel(filters.topics.first) : '${filters.topics.length} topics selected',
                  placeholder: activeSubjCanon.isEmpty
                      ? 'All topics (${availTopicOpts.length}) · tap to search'
                      : 'All ${shortSubject(activeSubjCanon)} topics (${availTopicOpts.length})',
                  selectedCount: filters.topics.length,
                  onClear: filters.topics.isEmpty ? null : () => setSt(() => filters.topics = {}),
                  onTap: () async {
                    final picked = await showSearchablePickerSheet(
                      context: ctx,
                      title: activeSubjCanon.isEmpty ? 'Syllabus topics' : '${shortSubject(activeSubjCanon)} topics',
                      searchHint: 'Search topics…',
                      multiSelect: true,
                      initialSelected: filters.topics,
                      options: availTopicOpts,
                    );
                    if (picked != null && ctx.mounted) {
                      setSt(() => filters.topics = picked);
                    }
                  },
                ),
                if (filters.topics.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final tn in filters.topics)
                      PPChip(
                        '${filters.topicLabel(tn)} ×',
                        selected: true,
                        onTap: () => setSt(() => filters.topics.remove(tn)),
                      ),
                  ]),
                ],
              ],
              if (filters.previous || (asInt(liveFacets['previous_syllabus_total']) > 0 && filters.asksPrevious)) ...[
                const SizedBox(height: 14),
                SwitchRow(
                  'Include previous syllabus${asInt(liveFacets['previous_syllabus_total']) > 0 ? ' (${asInt(liveFacets['previous_syllabus_total'])})' : ''}',
                  value: filters.previous,
                  onChanged: (v) => setSt(() => filters.previous = v),
                ),
              ],
              label('Level'),
              WideSegmented<String>(
                options: levelChoices(levelSubjects, filters.subject),
                value: levelIn(levelSubjects, filters.subject, filters.level),
                onChanged: (v) => setSt(() => filters.level = v),
              ),
              label('Paper'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                PPChip('All', selected: filters.paper.isEmpty, onTap: () => setSt(() => filters.paper = '')),
                for (final p in (papers.isEmpty ? const ['Paper 1', 'Paper 2', 'Paper 3'] : papers))
                  PPChip(p, selected: filterValues(filters.paper).contains(p), onTap: () => setSt(() => filters.paper = pickToggled('paper', filters.paper, p))),
              ]),
              // Offered once something here is rated, or to undo a choice already made.
              if (asInt(liveFacets['rated_questions']) > 0 || filters.difficulty.isNotEmpty) ...[
                label('Difficulty'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final d in difficultyChoices)
                    PPChip(d.$2,
                        selected: d.$1.isEmpty ? filters.difficulty.isEmpty : filterValues(filters.difficulty).contains(d.$1),
                        onTap: () => setSt(() => filters.difficulty = d.$1.isEmpty ? '' : pickToggled('difficulty', filters.difficulty, d.$1))),
                ]),
              ],
              label('Season'),
              SeasonChips(
                selected: filters.seasons,
                onToggle: (v) => setSt(() => filters.toggleSeason(v)),
              ),
              label('Time zone'),
              ZoneChips(
                selected: filters.zones,
                onToggle: (v) => setSt(() => filters.toggleZone(v)),
              ),
              const SizedBox(height: 18),
              SpanSlider(
                title: 'Exam years',
                min: 1999,
                max: currentYear,
                from: filters.years.isNotEmpty ? null : filters.yearMin,
                to: filters.years.isNotEmpty ? null : filters.yearMax,
                onChanged: (a, b) => setSt(() => filters.setYearRange(a, b)),
              ),
              YearPickerChips(
                minYear: 1999,
                maxYear: currentYear,
                selected: filters.years,
                onToggle: (y) => setSt(() => filters.toggleYear(y)),
              ),
              const SizedBox(height: 16),
              SpanSlider(
                title: 'Marks per question',
                unit: 'mark',
                min: 1,
                max: 25,
                from: filters.marksMin,
                to: filters.marksMax,
                onChanged: (a, b) => setSt(() => filters
                  ..marksMin = a
                  ..marksMax = b),
              ),
              label('Sort'),
              SortChips(
                selected: filters.sort,
                onSelect: (so) => setSt(() => filters.setSort(so)),
              ),
            ]),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
            child: SafeArea(
              top: false,
              child: PPButton(confirmLabel, kind: BtnKind.primary, expand: true, height: 52, onPressed: () => Navigator.pop(ctx, true)),
            ),
          ),
        ]),
      );
    }),
  );
}
