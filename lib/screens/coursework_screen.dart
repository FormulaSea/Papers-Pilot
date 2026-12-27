import 'dart:async';
import 'dart:math' as math;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/coursework.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/web_ui.dart';
import 'coursework_steps.dart';
import 'settings_screen.dart';

/// "Notes | IA & EE | Languages" switch at the top of each shelf on phones. On tablets the side rail lists them.
class NotesShelfSwitch extends StatelessWidget {
  const NotesShelfSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final shelf = context.select<NavController, int>((n) => n.notesShelf);
    final nav = context.read<NavController>();
    final c = PPColors.of(context);
    return Semantics(
      label: 'Shelf',
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final item in const [(0, 'Notes'), (1, 'IA & EE'), (2, 'Languages')])
            Flexible(
              fit: FlexFit.loose,
              child: Semantics(
                button: true,
                selected: shelf == item.$1,
                child: PPPressable(pressedScale: PPMotion.pressScaleSmall, child: GestureDetector(
                  onTap: () => nav.setNotesShelf(item.$1),
                  child: AnimatedContainer(
                    duration: PPMotion.of(context, PPMotion.short),
                    curve: PPMotion.easeOut,
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: shelf == item.$1 ? c.paper : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: shelf == item.$1
                          ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 2, offset: const Offset(0, 1))]
                          : null,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        item.$2,
                        maxLines: 1,
                        softWrap: false,
                        style: PPType.body(
                          context,
                          size: 13,
                          weight: shelf == item.$1 ? FontWeight.w600 : FontWeight.w500,
                          color: shelf == item.$1 ? c.ink : c.sl,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
                )),
              ),
            ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Library
// ---------------------------------------------------------------------------

/// IA & EE: browse examiner-marked samples by type (IA, EE, TOK), subject and grade.
class CourseworkScreen extends StatefulWidget {
  const CourseworkScreen({super.key});

  @override
  State<CourseworkScreen> createState() => _CourseworkScreenState();
}

class _CourseworkScreenState extends State<CourseworkScreen> {
  final CourseworkStore _store = CourseworkStore.instance;
  String _kind = 'IA';
  String _subject = '';
  String _grade = '';
  String _query = '';
  final TextEditingController _searchCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStore);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_store.load(context.read<AppState>().api));
    });
  }

  @override
  void dispose() {
    _store.removeListener(_onStore);
    _searchCtl.dispose();
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  List<CWSample> _filtered(CWData d) {
    final q = _query.trim().toLowerCase();
    return d.samples.where((s) {
      if (s.kind != _kind) return false;
      if (_subject.isNotEmpty && s.subject != _subject) return false;
      if (_grade.isNotEmpty && s.gradeBand != _grade) return false;
      if (q.isNotEmpty && !'${s.title} ${s.subject} ${s.lede}'.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
  }

  void _openSample(CWSample sample, CWData data) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => CourseworkReaderScreen(sample: sample, data: data),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 700;
    final splitGuide = w >= 820 && MediaQuery.textScalerOf(context).scale(1) < 1.6;
    final d = _store.data;

    return PageBody(
      maxWidth: 1040,
      onRefresh: () => _store.load(context.read<AppState>().api, force: true),
      padding: EdgeInsets.fromLTRB(wide ? 36 : 18, wide ? 24 : 12, wide ? 36 : 18, 28),
      children: [
        LargeTitle('Coursework', trailing: [
          Semantics(
            button: true,
            label: 'Settings',
            excludeSemantics: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => openSettings(context),
              child: Builder(builder: (context) {
                final app = context.watch<AppState>();
                return AvatarCircle(avatarId: app.avatar, photo: app.photo, initial: app.user?.initial ?? 'U', size: 40);
              }),
            ),
          ),
        ]),
        if (!wide) ...[const SizedBox(height: 12), const NotesShelfSwitch()],
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 460 : double.infinity),
          child: _kindSegmented(context),
        ),
        const SizedBox(height: 14),
        CourseworkChecklist(kind: _kind),
        const SizedBox(height: 26),
        Semantics(header: true, child: Text('Marked samples', style: PPType.display(context, size: 20, weight: FontWeight.w600))),
        const SizedBox(height: 12),
        if (d == null)
          const LoadingView(label: 'Loading samples…')
        else if (splitGuide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _buildLibraryMain(context, d, twoCol: w >= 1120)),
            const SizedBox(width: 24),
            SizedBox(width: w >= 1100 ? 320 : 280, child: _buildMarkingGuide(context, d)),
          ])
        else ...[
          _buildLibraryMain(context, d, twoCol: false),
          const SizedBox(height: 18),
          _buildMarkingGuide(context, d),
        ],
      ],
    );
  }

  Widget _kindSegmented(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        for (final k in const ['IA', 'EE', 'TOK'])
          Expanded(
            child: Semantics(
              button: true,
              selected: _kind == k,
              child: GestureDetector(
                onTap: () {
                  if (_kind == k) return;
                  setState(() {
                    _kind = k;
                    _subject = '';
                    _grade = '';
                  });
                },
                child: AnimatedContainer(
                  duration: PPMotion.of(context, PPMotion.short),
                  curve: PPMotion.easeOut,
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _kind == k ? c.paper : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: _kind == k
                        ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 2, offset: const Offset(0, 1))]
                        : null,
                  ),
                  child: Text(
                    k,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(
                      context,
                      size: 13.5,
                      weight: _kind == k ? FontWeight.w600 : FontWeight.w500,
                      color: _kind == k ? c.ink : c.sl,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _buildLibraryMain(BuildContext context, CWData d, {required bool twoCol}) {
    final c = PPColors.of(context);
    final list = _filtered(d);
    final kindSamples = d.samples.where((s) => s.kind == _kind).toList();
    final subjects = kindSamples.map((s) => s.subject).where((s) => s.isNotEmpty).toSet().toList()..sort();
    final hasGrades = kindSamples.any((s) => s.grade.isNotEmpty);
    final gradeOpts = CWData.gradeOptions(_kind);
    String gradeLabel = 'Grade';
    if (_grade.isNotEmpty) {
      for (final opt in gradeOpts) {
        if (opt.$1 == _grade) {
          gradeLabel = opt.$2;
          break;
        }
      }
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d.placeholder) ...[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: PPIcon('info', size: 16, color: c.warn)),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(TextSpan(
                style: PPType.body(context, size: 13.5, color: c.ink2),
                children: [
                  TextSpan(
                      text: 'Placeholder samples. ',
                      style: PPType.body(context, size: 13.5, weight: FontWeight.w700, color: c.ink2)),
                  TextSpan(text: d.notice),
                ],
              )),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: TextField(
            controller: _searchCtl,
            textInputAction: TextInputAction.search,
            decoration: ppInput(
              context,
              hint: 'Search questions, subjects…',
              prefix: Padding(padding: const EdgeInsets.all(10), child: PPIcon('search', size: 17, color: c.muted)),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        if (hasGrades) ...[
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Grade filter',
            initialValue: _grade,
            onSelected: (v) => setState(() => _grade = v),
            itemBuilder: (_) => [
              for (final opt in gradeOpts)
                PopupMenuItem<String>(
                  value: opt.$1,
                  child: Row(children: [
                    Expanded(child: Text(opt.$2)),
                    if (_grade == opt.$1) PPIcon('check', size: 15, color: c.accent),
                  ]),
                ),
            ],
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: _grade.isNotEmpty ? c.primary : c.paper,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _grade.isNotEmpty ? c.primary : c.line2),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                  gradeLabel,
                  style: PPType.body(
                    context,
                    size: 13,
                    weight: FontWeight.w600,
                    color: _grade.isNotEmpty ? c.onPrimary : c.ink,
                    height: 1.1,
                  ),
                ),
                const SizedBox(width: 4),
                PPIcon('chev-down', size: 14, color: _grade.isNotEmpty ? c.onPrimary : c.muted),
              ]),
            ),
          ),
        ],
      ]),
      const SizedBox(height: 10),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          PPChip('All subjects', selected: _subject.isEmpty, onTap: () => setState(() => _subject = '')),
          for (final name in subjects) ...[
            const SizedBox(width: 8),
            PPChip(name, selected: _subject == name, onTap: () => setState(() => _subject = name)),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      Kicker('${list.length} ${list.length == 1 ? 'sample' : 'samples'}'),
      const SizedBox(height: 10),
      if (list.isEmpty)
        PPEmptyState(
          title: 'No samples match these filters',
          body: 'Try another subject or grade.',
          actionLabel: 'Clear filters',
          onAction: () {
            _searchCtl.clear();
            setState(() {
              _subject = '';
              _grade = '';
              _query = '';
            });
          },
        )
      else if (twoCol)
        Column(children: [
          for (var i = 0; i < list.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 14),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: CWCard(sample: list[i], data: d, onTap: () => _openSample(list[i], d))),
              const SizedBox(width: 14),
              if (i + 1 < list.length)
                Expanded(child: CWCard(sample: list[i + 1], data: d, onTap: () => _openSample(list[i + 1], d)))
              else
                const Expanded(child: SizedBox.shrink()),
            ]),
          ],
        ])
      else
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < list.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            CWCard(sample: list[i], data: d, onTap: () => _openSample(list[i], d)),
          ],
        ]),
    ]);
  }

  Widget _buildMarkingGuide(BuildContext context, CWData d) {
    final c = PPColors.of(context);
    final keys = List<String>.from(
      _kind == 'EE' ? const ['ee'] : (_kind == 'TOK' ? const ['tok_essay', 'tok_exh'] : const ['sci', 'math']),
    );
    for (final s in d.samples) {
      if (s.kind == _kind && !keys.contains(s.scheme) && d.schemes.containsKey(s.scheme)) {
        keys.add(s.scheme);
      }
    }
    const steps = [
      "Read the examiner's summary first.",
      'Filter by one criterion and follow its notes.',
      'Switch on Use as checklist and tick it off against your own draft.',
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('How it’s marked', style: PPType.display(context, size: 17, weight: FontWeight.w600)),
          const SizedBox(height: 10),
          for (final key in keys)
            if (d.schemes[key] != null) ...[
              _schemeBlock(context, d.schemes[key]!),
              const SizedBox(height: 10),
            ],
          Text(
            (_kind == 'EE' || _kind == 'TOK')
                ? 'Marks become a grade from A to E. Boundaries are set each session.'
                : 'Marks become a grade from 1 to 7. Boundaries are set each session.',
            style: PPType.body(context, size: 12.5, color: c.muted),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Using a sample', style: PPType.display(context, size: 17, weight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (var i = 0; i < steps.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${i + 1}.', style: PPType.mono(context, size: 12, weight: FontWeight.w600, color: c.accent)),
              const SizedBox(width: 8),
              Expanded(child: Text(steps[i], style: PPType.body(context, size: 13.5, color: c.ink2))),
            ]),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: PPIcon('shield-check', size: 16, color: c.muted)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            "Samples show how marks are awarded. Don't reuse their wording or structure: your coursework must be your own.",
            style: PPType.body(context, size: 12.5, color: c.muted),
          ),
        ),
      ]),
    ]);
  }

  Widget _schemeBlock(BuildContext context, CWScheme sch) {
    final c = PPColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 8,
        runSpacing: 4,
        children: [
          Kicker(sch.label),
          Kicker('${sch.max} marks'),
        ],
      ),
      const SizedBox(height: 6),
      for (final crit in sch.criteria)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: CWLook.criterion(crit.colour, dark: c.dark), shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(crit.name, style: PPType.body(context, size: 13.5, color: c.ink2))),
            const SizedBox(width: 8),
            Text('${crit.max}', style: PPType.mono(context, size: 12, color: c.muted)),
          ]),
        ),
    ]);
  }
}

// ---------------------------------------------------------------------------
// Pieces
// ---------------------------------------------------------------------------

/// The round grade stamp, pressed onto the sample (decorative; screen readers
/// read the grade from the card's accessible label at full font scale).
class CWStamp extends StatelessWidget {
  final CWSample sample;
  final double size;

  const CWStamp({super.key, required this.sample, this.size = 56});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final pen = sample.isLearnFrom ? c.warn : CWLook.pen(dark: c.dark);
    final small = size * 0.115;
    // Decorative circular rubber stamp (ExcludeSemantics): text is drawn at fixed stamp proportions
    // so it stays inside the circular ink ring; the readable grade is exposed in the card text & semantics.
    return ExcludeSemantics(
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
        child: Transform.rotate(
          angle: -9 * math.pi / 180,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: c.paper.withValues(alpha: 0.88),
              shape: BoxShape.circle,
              border: Border.all(color: pen, width: 2),
            ),
            padding: const EdgeInsets.all(3),
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: pen.withValues(alpha: 0.7), width: 1),
              ),
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(horizontal: size * 0.05),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${sample.kind} GRADE',
                      style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: small, fontWeight: FontWeight.w600, color: pen, height: 1.0)),
                  Text(sample.grade,
                      style: TextStyle(fontFamily: 'InterTight', fontSize: size * 0.38, fontWeight: FontWeight.w700, color: pen, height: 1.0)),
                  Text(sample.session.toUpperCase(),
                      maxLines: 1,
                      style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: small, fontWeight: FontWeight.w600, color: pen, height: 1.0)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Marks per criterion as one segmented bar.
class CWBars extends StatelessWidget {
  final CWSample sample;
  final CWScheme scheme;

  const CWBars({super.key, required this.sample, required this.scheme});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    if (scheme.criteria.isEmpty) return const SizedBox(height: 6);
    final label = scheme.criteria.map((k) => '${k.name} ${sample.scores[k.k] ?? 0} of ${k.max}').join(', ');
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: SizedBox(
        height: 6,
        child: Row(children: [
          for (var i = 0; i < scheme.criteria.length; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            Expanded(
              flex: math.max(1, scheme.criteria[i].max),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: Stack(fit: StackFit.expand, children: [
                  ColoredBox(color: c.surface2),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: scheme.criteria[i].max > 0
                        ? ((sample.scores[scheme.criteria[i].k] ?? 0) / scheme.criteria[i].max).clamp(0.0, 1.0)
                        : 0.0,
                    child: ColoredBox(color: CWLook.criterion(scheme.criteria[i].colour, dark: c.dark)),
                  ),
                ]),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

class CWTag extends StatelessWidget {
  final bool learn;

  const CWTag({super.key, required this.learn});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final fg = learn
        ? Color.lerp(c.ink, c.warn, 0.74)!
        : Color.lerp(c.ink, c.ok, 0.78)!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(color: learn ? c.warnSoft : c.okSoft, borderRadius: BorderRadius.circular(6)),
      child: Text(
        learn ? 'LEARN FROM' : 'EXEMPLAR',
        style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: fg),
      ),
    );
  }
}

/// A sample card in the library: miniature marked page thumbnail, title, criteria bars, marks.
class CWCard extends StatelessWidget {
  final CWSample sample;
  final CWData data;
  final VoidCallback onTap;

  const CWCard({super.key, required this.sample, required this.data, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final theme = context.select<AppState, PPTheme>((s) => s.theme);
    final sch = data.scheme(sample);
    final meta = [sample.subject, sample.kind, sample.session].where((e) => e.isNotEmpty).join(' · ');

    return Semantics(
      button: true,
      label:
          '${sample.title}. ${sample.subject} ${sample.kindLabel}${sample.session.isEmpty ? '' : ', ${sample.session}'}${sample.grade.isEmpty ? '' : ', grade ${sample.grade}'}, ${sample.total} of ${sch.max} marks, ${sample.isLearnFrom ? 'learn from' : 'exemplar'}. ${sample.notes.length} examiner notes.',
      child: PPPressable(
        child: Material(
          color: c.paper,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.line)),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _thumb(c, theme),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.mono(context, size: 11, color: c.muted)),
                      const SizedBox(height: 5),
                      Text(sample.title, maxLines: 4, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.35)),
                      const SizedBox(height: 6),
                      Wrap(spacing: 6, runSpacing: 4, children: [
                        CWTag(learn: sample.isLearnFrom),
                        if (sample.official)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(5)),
                            child: Text('Official IB sample', style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: c.accent)),
                          ),
                      ]),
                    ]),
                  ),
                ]),
                const SizedBox(height: 10),
                Text(sample.lede, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
                const SizedBox(height: 10),
                CWBars(sample: sample, scheme: sch),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text.rich(TextSpan(children: [
                      TextSpan(text: '${sample.total}', style: PPType.display(context, size: 17, weight: FontWeight.w600)),
                      TextSpan(text: '/${sch.max}', style: PPType.body(context, size: 12, color: c.ink)),
                    ])),
                    Text(
                      '${sample.notes.length} ${sample.notes.length == 1 ? 'note' : 'notes'} · ${_fmtWords(sample.words)} words',
                      style: PPType.body(context, size: 12.5, color: c.muted),
                    ),
                  ],
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _thumb(PPColors c, PPTheme theme) {
    final sheet = CWLook.paper(c, theme);
    return SizedBox(
      width: 78,
      height: 104,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: 70,
          height: 100,
          decoration: BoxDecoration(
            color: sheet,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: c.line),
          ),
          child: Stack(children: [
            for (var i = 0; i < math.min(6, sample.notes.length); i++)
              Positioned(
                left: 5.5,
                top: 100 * (18 + i * 13) / 100,
                child: Container(
                  width: 70 * (42 + (i * 23) % 40) / 100 * 0.84,
                  height: 5,
                  decoration: BoxDecoration(
                    color: CWLook.criterion(data.criterion(sample, sample.notes[i].crit).colour, dark: c.dark)
                        .withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
              ),
          ]),
        ),
        if (sample.grade.isNotEmpty)
          Positioned(
            right: -2,
            bottom: 4,
            child: CWStamp(sample: sample, size: 48),
          ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Reader
// ---------------------------------------------------------------------------

/// One coursework sample with examiner highlights, numbered pins, notes, and draft checklist.
class CourseworkReaderScreen extends StatefulWidget {
  final CWSample sample;
  final CWData data;

  const CourseworkReaderScreen({super.key, required this.sample, required this.data});

  @override
  State<CourseworkReaderScreen> createState() => _CourseworkReaderScreenState();
}

class _CourseworkReaderScreenState extends State<CourseworkReaderScreen> {
  final CourseworkStore _store = CourseworkStore.instance;
  String _crit = '';
  String _impact = ''; // '' | 'earned' | 'lost'
  late int _active;
  bool _checklist = false;
  final Map<String, GlobalKey> _paraKeys = {};

  @override
  void initState() {
    super.initState();
    _active = widget.sample.notes.isEmpty ? 1 : widget.sample.notes.first.n;
    _store.addListener(_onStore);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final uid = context.read<AppState>().user?.id ?? 0;
      unawaited(_store.loadChecks(uid).then((_) {
        if (mounted) setState(() {});
      }));
    });
  }

  @override
  void dispose() {
    _store.removeListener(_onStore);
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  List<int> get _visible => widget.sample.notes
      .where((n) =>
          (_crit.isEmpty || n.crit == _crit) &&
          (_impact.isEmpty || (_impact == 'lost') == n.lost))
      .map((n) => n.n)
      .toList();

  void _keepActiveVisible() {
    final vis = _visible;
    if (vis.isNotEmpty && !vis.contains(_active)) {
      _active = vis.first;
    }
  }

  String? _paragraphIdFor(int n) {
    for (var si = 0; si < widget.sample.body.length; si++) {
      final paras = widget.sample.body[si].paragraphs;
      for (var pi = 0; pi < paras.length; pi++) {
        if (paras[pi].contains('[[$n|')) return 'p-$si-$pi';
      }
    }
    return null;
  }

  void _scrollToNoteParagraph(int n) {
    final id = _paragraphIdFor(n);
    if (id == null) return;
    final ctx = _paraKeys[id]?.currentContext;
    if (ctx != null) {
      unawaited(Scrollable.ensureVisible(
        ctx,
        duration: PPMotion.of(context, PPMotion.medium),
        curve: PPMotion.easeInOut,
        alignment: 0.35,
      ));
    }
  }

  void _focusNote(int n, {required bool splitRail}) {
    setState(() {
      if (_checklist) _checklist = false;
      if (!_visible.contains(n)) {
        _crit = '';
        _impact = '';
      }
      _active = n;
    });
    if (splitRail) {
      _scrollToNoteParagraph(n);
    } else {
      _openNotesSheet();
    }
  }

  void _stepNote(int delta) {
    final vis = _visible;
    if (vis.isEmpty) return;
    final i = vis.indexOf(_active);
    final base = i < 0 ? 0 : i;
    final next = vis[(base + delta + vis.length) % vis.length];
    setState(() => _active = next);
    _scrollToNoteParagraph(next);
  }

  void _openNotesSheet() {
    final c = PPColors.of(context);
    PPSheet.show<void>(
      context,
      backgroundColor: c.bg,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final vis = _visible;
          final idx = vis.indexOf(_active);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.55,
            minChildSize: 0.35,
            maxChildSize: 0.92,
            builder: (_, scrollCtl) => Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      _checklist ? 'Checklist for your draft' : 'Examiner notes',
                      style: PPType.display(ctx, size: 18, weight: FontWeight.w600),
                    ),
                  ),
                  TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
                ]),
              ),
              Divider(height: 1, color: c.line),
              Expanded(
                child: CWRailList(
                  controller: scrollCtl,
                  sample: widget.sample,
                  data: widget.data,
                  visible: vis,
                  checklist: _checklist,
                  active: _active,
                  onPick: (n) {
                    setState(() => _active = n);
                    setSheetState(() {});
                    _scrollToNoteParagraph(n);
                  },
                ),
              ),
              if (!_checklist && vis.length > 1) ...[
                Divider(height: 1, color: c.line),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(children: [
                      IconButton(
                        tooltip: 'Previous note',
                        onPressed: () {
                          _stepNote(-1);
                          setSheetState(() {});
                        },
                        icon: PPIcon('chev-left', size: 18, color: c.ink),
                      ),
                      const Spacer(),
                      Text('${(idx < 0 ? 0 : idx) + 1} / ${vis.length}',
                          style: PPType.mono(ctx, size: 12, color: c.muted)),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Next note',
                        onPressed: () {
                          _stepNote(1);
                          setSheetState(() {});
                        },
                        icon: PPIcon('chev-right', size: 18, color: c.ink),
                      ),
                    ]),
                  ),
                ),
              ],
            ]),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final w = MediaQuery.sizeOf(context).width;
    final splitRail = w >= 820 && MediaQuery.textScalerOf(context).scale(1) < 1.6;
    final sch = widget.data.scheme(widget.sample);
    final vis = _visible;

    final mainCol = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(w >= 700 ? 28 : 16, 12, w >= 700 ? 28 : 16, splitRail ? 32 : 96),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _buildScoreCard(context, sch),
            const SizedBox(height: 14),
            _buildCriteriaFilter(context, sch),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: w >= 700 ? 420 : double.infinity),
              child: _buildImpactSegmented(context),
            ),
            const SizedBox(height: 14),
            const Kicker("Examiner's summary"),
            const SizedBox(height: 6),
            Text(widget.sample.summary, style: PPType.body(context, size: 15, color: c.ink2, height: 1.55)),
            const SizedBox(height: 16),
            _buildPaper(context, splitRail: splitRail),
          ]),
        ),
      ),
    );

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '${widget.sample.subject} · ${widget.sample.kind}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: PPType.body(context, size: 16, weight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            tooltip: _checklist ? 'Show examiner notes' : 'Use as checklist',
            onPressed: () {
              setState(() => _checklist = !_checklist);
              if (_checklist && !splitRail) _openNotesSheet();
            },
            icon: PPIcon('checklist', size: 20, color: _checklist ? c.accent : c.ink),
          ),
        ],
      ),
      body: splitRail
          ? Row(children: [
              Expanded(child: mainCol),
              Container(
                width: w >= 1100 ? 380 : 320,
                decoration: BoxDecoration(
                  color: c.surface2.withValues(alpha: 0.5),
                  border: Border(left: BorderSide(color: c.line)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                          _checklist ? 'Checklist for your draft' : 'Examiner notes',
                          style: PPType.display(context, size: 16, weight: FontWeight.w600),
                        ),
                      ),
                      if (!_checklist && vis.length > 1) ...[
                        IconButton(
                          tooltip: 'Previous note',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _stepNote(-1),
                          icon: PPIcon('chev-left', size: 16, color: c.ink),
                        ),
                        Text('${math.max(0, vis.indexOf(_active)) + 1} / ${vis.length}',
                            style: PPType.mono(context, size: 12, color: c.muted)),
                        IconButton(
                          tooltip: 'Next note',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _stepNote(1),
                          icon: PPIcon('chev-right', size: 16, color: c.ink),
                        ),
                      ],
                    ]),
                  ),
                  Expanded(
                    child: CWRailList(
                      sample: widget.sample,
                      data: widget.data,
                      visible: vis,
                      checklist: _checklist,
                      active: _active,
                      onPick: (n) {
                        setState(() => _active = n);
                        _scrollToNoteParagraph(n);
                      },
                    ),
                  ),
                ]),
              ),
            ])
          : Stack(children: [
              mainCol,
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: PPButton(
                      _checklist ? 'Checklist for your draft' : 'Examiner notes (${widget.sample.notes.length})',
                      kind: BtnKind.primary,
                      icon: _checklist ? 'checklist' : 'note',
                      height: 46,
                      onPressed: _openNotesSheet,
                    ),
                  ),
                ),
              ),
            ]),
    );
  }

  Widget _buildScoreCard(BuildContext context, CWScheme sch) {
    final c = PPColors.of(context);
    final s = widget.sample;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.paper,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.line),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        if (s.grade.isNotEmpty) ...[
          CWStamp(sample: s, size: 72),
          const SizedBox(width: 16),
        ],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(TextSpan(children: [
              TextSpan(text: '${s.total}', style: PPType.display(context, size: 30, weight: FontWeight.w600)),
              TextSpan(text: '/${sch.max}', style: PPType.body(context, size: 15, color: c.ink)),
            ])),
            Text(sch.label, style: PPType.body(context, size: 13.5, color: c.muted)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              CWTag(learn: s.isLearnFrom),
              if (s.official)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(6)),
                  child: Text('OFFICIAL IB', style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: c.accent)),
                ),
              if (widget.data.placeholder)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(border: Border.all(color: c.line2), borderRadius: BorderRadius.circular(6)),
                  child: Text('PLACEHOLDER', style: PPType.mono(context, size: 10, weight: FontWeight.w600, color: c.muted)),
                ),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _buildCriteriaFilter(BuildContext context, CWScheme sch) {
    final c = PPColors.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final cardWidth = (150.0 * scale.clamp(1.0, 1.5)).roundToDouble();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _critCard(
          context,
          width: cardWidth,
          keyVal: '',
          name: 'All criteria',
          score: '${widget.sample.notes.length}',
          suffix: widget.sample.notes.length == 1 ? ' note' : ' notes',
          colour: c.ink2,
          fraction: null,
          count: null,
        ),
        for (final k in sch.criteria) ...[
          const SizedBox(width: 8),
          _critCard(
            context,
            width: cardWidth,
            keyVal: k.k,
            name: k.name,
            score: '${widget.sample.scores[k.k] ?? 0}',
            suffix: '/${k.max}',
            colour: CWLook.criterion(k.colour, dark: c.dark),
            fraction: k.max > 0 ? (widget.sample.scores[k.k] ?? 0) / k.max : 0.0,
            count: widget.sample.notes.where((n) => n.crit == k.k).length,
          ),
        ],
      ]),
    );
  }

  Widget _critCard(
    BuildContext context, {
    required double width,
    required String keyVal,
    required String name,
    required String score,
    required String suffix,
    required Color colour,
    required double? fraction,
    required int? count,
  }) {
    final c = PPColors.of(context);
    final on = _crit == keyVal;
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? colour.withValues(alpha: 0.1) : c.paper,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: BorderSide(color: on ? colour : c.line, width: on ? 1.5 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: () => setState(() {
            _crit = (_crit == keyVal && keyVal.isNotEmpty) ? '' : keyVal;
            _keepActiveVisible();
          }),
          child: Container(
            width: width,
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (fraction != null) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Container(width: 8, height: 8, decoration: BoxDecoration(color: colour, shape: BoxShape.circle)),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: PPType.body(context, size: 13, weight: FontWeight.w600, height: 1.25)),
                ),
              ]),
              const SizedBox(height: 6),
              Text.rich(TextSpan(children: [
                TextSpan(text: score, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: c.ink2)),
                TextSpan(text: suffix, style: PPType.body(context, size: 11.5, color: c.ink2)),
              ])),
              if (fraction != null) ...[
                const SizedBox(height: 6),
                ThinBar(fraction, color: colour),
              ],
              if (count != null) ...[
                const SizedBox(height: 5),
                Text('$count ${count == 1 ? 'note' : 'notes'}', style: PPType.body(context, size: 11.5, color: c.muted)),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Widget _buildImpactSegmented(BuildContext context) {
    final c = PPColors.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        for (final item in const [('', 'All'), ('earned', 'Earned'), ('lost', 'Lost')])
          Expanded(
            child: Semantics(
              button: true,
              selected: _impact == item.$1,
              child: GestureDetector(
                onTap: () => setState(() {
                  _impact = item.$1;
                  _keepActiveVisible();
                }),
                child: AnimatedContainer(
                  duration: PPMotion.of(context, PPMotion.short),
                  curve: PPMotion.easeOut,
                  constraints: const BoxConstraints(minHeight: 38),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _impact == item.$1 ? c.paper : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    item.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PPType.body(
                      context,
                      size: 13,
                      weight: _impact == item.$1 ? FontWeight.w600 : FontWeight.w500,
                      color: _impact == item.$1 ? c.ink : c.sl,
                      height: 1.1,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _buildPaper(BuildContext context, {required bool splitRail}) {
    final c = PPColors.of(context);
    final theme = context.select<AppState, PPTheme>((s) => s.theme);
    final sheet = CWLook.paper(c, theme);
    final visSet = _visible.toSet();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: sheet,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Kicker('Research question · excerpt'),
        const SizedBox(height: 8),
        Text(widget.sample.title, style: PPType.serif(context, size: 20, weight: FontWeight.w600)),
        for (var si = 0; si < widget.sample.body.length; si++) ...[
          const SizedBox(height: 14),
          Text(widget.sample.body[si].heading, style: PPType.body(context, size: 15, weight: FontWeight.w600)),
          for (var pi = 0; pi < widget.sample.body[si].paragraphs.length; pi++) ...[
            const SizedBox(height: 8),
            KeyedSubtree(
              key: _paraKeys.putIfAbsent('p-$si-$pi', GlobalKey.new),
              child: Text.rich(
                _annotatedParagraph(context, widget.sample.body[si].paragraphs[pi], visSet, splitRail: splitRail),
              ),
            ),
          ],
        ],
        const SizedBox(height: 14),
        Text('${_fmtWords(widget.sample.words)} words in the full piece · excerpt shown',
            style: PPType.mono(context, size: 11, color: c.muted)),
      ]),
    );
  }

  TextSpan _annotatedParagraph(BuildContext context, String text, Set<int> visSet, {required bool splitRail}) {
    final c = PPColors.of(context);
    final baseStyle = PPType.serif(context, size: 16.5, color: c.ink);
    final spans = <InlineSpan>[];
    var pos = 0;

    while (pos < text.length) {
      final open = text.indexOf('[[', pos);
      if (open < 0) {
        spans.add(TextSpan(text: text.substring(pos), style: baseStyle));
        break;
      }
      if (open > pos) {
        spans.add(TextSpan(text: text.substring(pos, open), style: baseStyle));
      }
      final bar = text.indexOf('|', open + 2);
      final close = text.indexOf(']]', open + 2);
      if (bar < 0 || close < 0 || bar >= close) {
        spans.add(TextSpan(text: text.substring(open), style: baseStyle));
        break;
      }
      final n = int.tryParse(text.substring(open + 2, bar));
      if (n == null) {
        spans.add(TextSpan(text: text.substring(open), style: baseStyle));
        break;
      }
      final body = text.substring(bar + 1, close);
      CWNote? note;
      for (final item in widget.sample.notes) {
        if (item.n == n) {
          note = item;
          break;
        }
      }
      final colour = CWLook.criterion(
        note != null ? widget.data.criterion(widget.sample, note.crit).colour : 1,
        dark: c.dark,
      );
      final shown = visSet.contains(n);
      final on = shown && n == _active;

      spans.add(TextSpan(
        text: body,
        style: baseStyle.copyWith(
          color: shown ? c.ink : c.ink.withValues(alpha: 0.45),
          backgroundColor: shown ? colour.withValues(alpha: on ? 0.32 : (note?.lost == true ? 0.13 : 0.2)) : null,
        ),
      ));
      spans.add(const TextSpan(text: ' '));
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: GestureDetector(
          onTap: () => _focusNote(n, splitRail: splitRail),
          child: Semantics(
            button: true,
            label: 'Examiner note $n',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: shown ? colour.withValues(alpha: on ? 0.6 : 0.35) : c.line2,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '$n${note?.lost == true ? '−' : '+'}',
                style: PPType.body(context, size: 11.5, weight: FontWeight.w700, color: c.ink, height: 1.1),
              ),
            ),
          ),
        ),
      ));
      pos = close + 2;
    }
    return TextSpan(style: baseStyle, children: spans);
  }
}

// ---------------------------------------------------------------------------
// Notes & Checklist Rail List
// ---------------------------------------------------------------------------

/// The list of examiner notes, or the draft checklist, shared by the mobile sheet and tablet rail.
class CWRailList extends StatelessWidget {
  final ScrollController? controller;
  final CWSample sample;
  final CWData data;
  final List<int> visible;
  final bool checklist;
  final int active;
  final ValueChanged<int> onPick;

  const CWRailList({
    super.key,
    this.controller,
    required this.sample,
    required this.data,
    required this.visible,
    required this.checklist,
    required this.active,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: CourseworkStore.instance,
      builder: (context, _) {
        return ListView(
          controller: controller,
          padding: const EdgeInsets.all(16),
          children: checklist ? _buildChecklist(context) : _buildNotes(context),
        );
      },
    );
  }

  List<Widget> _buildNotes(BuildContext context) {
    final c = PPColors.of(context);
    final visSet = visible.toSet();
    final notes = sample.notes.where((n) => visSet.contains(n.n)).toList();
    if (notes.isEmpty) {
      return const [PPEmptyState(padding: EdgeInsets.symmetric(vertical: 20, horizontal: 16), title: 'No notes for this filter.')];
    }
    final holistic = data.scheme(sample).criteria.length <= 1;
    final out = <Widget>[];
    for (var i = 0; i < notes.length; i++) {
      if (i > 0) out.add(const SizedBox(height: 10));
      final note = notes[i];
      final crit = data.criterion(sample, note.crit);
      final colour = CWLook.criterion(crit.colour, dark: c.dark);
      final on = note.n == active;
      final badgeText = holistic
          ? (note.lost ? '− Weakness' : '+ Strength')
          : (note.lost ? '− Mark lost' : '+ Mark earned');

      out.add(Semantics(
        button: true,
        label: 'Note ${note.n}, ${crit.name}, ${note.lost ? 'mark lost' : 'mark earned'}. ${note.title}. ${note.text}',
        child: Material(
          color: c.paper,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: on ? colour : c.line, width: on ? 1.5 : 1),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onPick(note.n),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(
                  width: 3,
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  color: colour,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: colour.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(99)),
                            alignment: Alignment.center,
                            child: Text('${note.n}', style: PPType.body(context, size: 12, weight: FontWeight.w700, height: 1.0)),
                          ),
                          Text(
                            note.src == 'on-script annotation' ? 'Margin comment' : crit.name,
                            style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: colour, height: 1.2),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                            decoration: BoxDecoration(
                              color: note.lost ? c.badSoft : c.okSoft,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              badgeText,
                              style: PPType.mono(context, size: 10.5, weight: FontWeight.w600, color: note.lost ? c.bad : c.ok),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(note.title, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.35)),
                      const SizedBox(height: 4),
                      Text(note.text, style: PPType.body(context, size: 14, color: c.ink2, height: 1.45)),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ));
    }
    return out;
  }

  List<Widget> _buildChecklist(BuildContext context) {
    final c = PPColors.of(context);
    final userId = context.read<AppState>().user?.id ?? 0;
    final store = CourseworkStore.instance;
    final ticks = store.checksSync(userId);
    final done = sample.notes.where((n) => ticks.contains('${sample.id}:${n.n}')).length;

    final out = <Widget>[
      Text('$done of ${sample.notes.length} checked against your draft',
          style: PPType.body(context, size: 13.5, color: c.muted)),
      const SizedBox(height: 10),
    ];

    for (final crit in data.scheme(sample).criteria) {
      final notes = sample.notes.where((n) => n.crit == crit.k).toList();
      if (notes.isEmpty) continue;
      out.add(Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: CWLook.criterion(crit.colour, dark: c.dark), shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(crit.name, style: PPType.body(context, size: 14, weight: FontWeight.w600))),
          ]),
          if (crit.hint.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(crit.hint, style: PPType.body(context, size: 12.5, color: c.muted)),
          ],
          const SizedBox(height: 6),
          for (final note in notes) ...[
            _checkRow(context, store, userId, ticks, note),
          ],
        ]),
      ));
    }
    out.add(Text('Ticks are kept on this device.', style: PPType.body(context, size: 12, color: c.muted)));
    return out;
  }

  Widget _checkRow(BuildContext context, CourseworkStore store, int userId, Set<String> ticks, CWNote note) {
    final c = PPColors.of(context);
    final key = '${sample.id}:${note.n}';
    final on = ticks.contains(key);
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => unawaited(store.setCheck(userId, key, !on)),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 20,
              height: 20,
              margin: const EdgeInsets.only(top: 2),
              decoration: BoxDecoration(
                color: on ? c.accent : Colors.transparent,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: on ? c.accent : c.line2, width: 1.5),
              ),
              alignment: Alignment.center,
              child: on ? PPIcon('check', size: 13, color: c.onAccent, stroke: 2.2) : null,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                note.lost ? 'Avoid: ${note.title}' : 'Do: ${note.title}',
                style: PPType.body(context, size: 14.5, color: on ? c.muted : c.ink, height: 1.4),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

String _fmtWords(int n) {
  final s = '$n';
  if (s.length <= 3) return s;
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}
