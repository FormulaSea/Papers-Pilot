import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/languages.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/web_ui.dart';
import 'coursework_screen.dart';
import 'settings_screen.dart';
import 'subjects_editor.dart';

/// A language's drawing on its own wash: a scene, a greeting and letters of the script.
class LanguageBanner extends StatelessWidget {
  final LangData data;
  final String language;

  /// "a", "b" or "n" (no course yet).
  final String group;
  final double height;
  const LanguageBanner({super.key, required this.data, required this.language, required this.group, this.height = 110});

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    var g = data.wash(language);
    if (c.dark) g = [for (final x in g) Color.alphaBlend(x.withValues(alpha: .36), c.paper)];
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        child: Stack(fit: StackFit.expand, children: [
          DecoratedBox(decoration: BoxDecoration(color: c.surface2, gradient: g.length < 2 ? null : LinearGradient(colors: g))),
          Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: WebPicture('lang_${data.code(language)}_$group')),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              height: height * .24,
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c.paper.withValues(alpha: 0), c.paper]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Languages, as on the website: a course's papers and what each is worth, practice material for each paper, word
/// review and the individual oral. Works, word boxes, reading scores and the oral plan are the account's own and
/// sync with the website; full essays are written there.
class LanguagesScreen extends StatefulWidget {
  const LanguagesScreen({super.key});
  @override
  State<LanguagesScreen> createState() => _LanguagesScreenState();
}

class _LanguagesScreenState extends State<LanguagesScreen> with WidgetsBindingObserver {
  LangData? _data = LangData.loaded;
  LangStore? _store;
  String _chosen = '';
  String _library = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_init());
  }

  Future<void> _init() async {
    final data = await LangData.load();
    var chosen = '';
    try {
      chosen = (await SharedPreferences.getInstance()).getString('pp_lang_course') ?? '';
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _data = data;
      _chosen = chosen;
      _store = LangStore(context.read<AppState>().api, data);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_store?.flush() ?? Future.value());
  }

  void _pick(LangCourse k) {
    setState(() {
      _chosen = k.id;
      _library = '';
    });
    SharedPreferences.getInstance().then((p) => p.setString('pp_lang_course', k.id)).ignore();
  }

  void _go(LangCourse k, LangRoute r) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LanguagePage(route: r, course: k, store: _store!, data: _data!)));
  }

  Future<void> _website() => launchUrl(Uri.parse(context.read<AppState>().api.baseUrl), mode: LaunchMode.externalApplication).then((_) {}, onError: (_) {});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final courses = LangCourse.list(s.user);
    final k = courses.where((x) => x.id == _chosen).firstOrNull ?? courses.firstOrNull;
    final data = _data;
    final store = _store;
    if (k != null && store != null && !store.failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(store.open(k, user: s.user?.id ?? 0));
      });
    }
    return PageBody(
      maxWidth: 900,
      onRefresh: () async => store?.flush(),
      padding: EdgeInsets.fromLTRB(wide ? 36 : 18, wide ? 24 : 12, wide ? 36 : 18, 28),
      children: [
        LargeTitle('Languages', trailing: [
          Semantics(
            button: true,
            label: 'Settings',
            excludeSemantics: true,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => openSettings(context),
              child: AvatarCircle(avatarId: s.avatar, photo: s.photo, initial: s.user?.initial ?? 'U', size: 40),
            ),
          ),
        ]),
        if (!wide) ...[const SizedBox(height: 12), const NotesShelfSwitch()],
        const SizedBox(height: 14),
        if (data == null || store == null)
          const LoadingView()
        else if (k == null)
          _empty(context, data)
        else
          ListenableBuilder(
            listenable: store,
            builder: (context, _) => store.failed
                ? MessageView(
                    title: 'Couldn\'t load your languages',
                    body: 'Check your connection and try again. Your saved work is safe on the website.',
                    actionLabel: 'Try again',
                    onAction: () => store.open(k, user: s.user?.id ?? 0),
                  )
                : (store.loaded ? _home(context, k, courses, data, store) : const LoadingView()),
          ),
      ],
    );
  }

  Widget _empty(BuildContext context, LangData data) {
    final c = PPColors.of(context);
    return PPCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(borderRadius: BorderRadius.circular(14), child: LanguageBanner(data: data, language: 'English', group: 'n')),
        const SizedBox(height: 14),
        Text('Pick your Group 1 and Group 2 language courses with your other subjects. The page then shows the right papers, criteria and timings for each.',
            style: PPType.body(context, size: 15, color: c.muted, height: 1.45)),
        const SizedBox(height: 14),
        PPButton('Choose your languages', kind: BtnKind.primary, onPressed: () => showSubjectsEditor(context)),
      ]),
    );
  }

  Widget _home(BuildContext context, LangCourse k, List<LangCourse> courses, LangData data, LangStore store) {
    final c = PPColors.of(context);
    final parts = _parts(context, k, data, store);
    const gap = SizedBox(height: 14);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(children: [
          for (final x in courses) ...[
            SubjectChip(x.isA ? '${x.language} A' : x.name, level: x.level, selected: x.id == k.id, onTap: () => _pick(x)),
            const SizedBox(width: 8),
          ],
          PPIconButton('pen', tooltip: 'Change your language courses', onPressed: () => showSubjectsEditor(context)),
        ]),
      ),
      if (!k.isA) ...[
        const SizedBox(height: 10),
        Text('For exams up to November 2028. From May 2029 this is a new course, and its papers may change.',
            style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
      ],
      gap,
      _next(context, k, data, store),
      gap,
      LayoutBuilder(builder: (context, box) {
        final n = box.maxWidth >= 700 ? 3 : 1;
        final w = (box.maxWidth - 12 * (n - 1)) / n;
        return Wrap(spacing: 12, runSpacing: 12, children: [for (final p in parts) SizedBox(width: w, child: p)]);
      }),
      gap,
      _practice(context, k, data, store),
      gap,
      _words(context, k, data, store),
      gap,
      if (k.isA) _works(context, store) else _types(context, k, data),
      gap,
      Text(store.status.isEmpty ? 'Practice texts are written for Studylantern.' : '${store.status} · Practice texts are written for Studylantern.',
          style: PPType.body(context, size: 13, color: c.muted)),
    ]);
  }

  int _points(LangStore store) => store.outline.where((p) => p.trim().isNotEmpty).length;

  int? _oralDays(LangStore store) {
    final d = DateTime.tryParse(asStr(store.oral['date']));
    if (d == null) return null;
    final n = daysBetween(DateTime.now(), d);
    return n >= 0 ? n : null;
  }

  /// What to do next, on the language's banner.
  Widget _next(BuildContext context, LangCourse k, LangData data, LangStore store) {
    final c = PPColors.of(context);
    final plan = data.oralPlan(k);
    final n = _points(store);
    final review = store.review(k).length;
    final reading = data.reading(k).where((t) => store.read(asStr(t['id'])).isEmpty).firstOrNull;
    final text = data.texts(k).firstOrNull;
    final full = data.fullTexts(k).where((t) => store.read(t.id).isEmpty).firstOrNull;
    final days = _oralDays(store);
    final ({String title, String why, int mins, LangRoute route}) step;
    if (days != null && days <= 45 && n < plan.length) {
      step = (
        title: 'Write your oral plan',
        why: 'Your oral is in $days day${days == 1 ? '' : 's'}. Each point already says what goes there; a line or two is enough.',
        mins: 15,
        route: const LangRoute.oral(),
      );
    } else if (reading != null) {
      step = (
        title: 'Reading: “${asStr(reading['title'])}”',
        why: 'Paper 2 is half your ${k.language} grade. One text, ${asList(reading['qs']).length} questions, answers checked at the end.',
        mins: asInt(reading['mins'], 20),
        route: LangRoute.reading(reading),
      );
    } else if (k.isA && review >= 5) {
      step = (title: 'Review $review literary terms', why: 'Short and often: the terms you use in Paper 1 and the oral.', mins: 5, route: const LangRoute.words(null));
    } else if (full != null) {
      step = (
        title: 'Read “${full.title}” with its notes',
        why: '${full.author}. The full text, what to notice in it, and ${full.questions.length} questions to check your reading.',
        mins: math.max(10, (full.words / 150).round() + 8),
        route: LangRoute.full(full),
      );
    } else if (text != null) {
      step = (title: 'Plan a Paper 1 answer: “${asStr(text['title'])}”', why: 'A thesis and three points is enough for today.', mins: 20, route: LangRoute.text(text));
    } else {
      step = (title: 'Start your oral plan', why: 'Each point already says what goes there; a line or two is enough.', mins: 15, route: const LangRoute.oral());
    }
    return PPCard(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        LanguageBanner(data: data, language: k.language, group: k.isA ? 'a' : 'b', height: 104),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(k.kicker, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
            const SizedBox(height: 4),
            Text(k.name, style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3)),
            const SizedBox(height: 14),
            Text('Next · ${step.mins} min', style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: c.accent, height: 1.3)),
            const SizedBox(height: 6),
            Text(step.title, style: PPType.display(context, size: 21, weight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(step.why, style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4)),
            const SizedBox(height: 14),
            Wrap(spacing: 18, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              PPButton('Start this step', kind: BtnKind.primary, onPressed: () => _go(k, step.route)),
              LinkText(days == null ? 'Set your oral date' : 'Oral in $days day${days == 1 ? '' : 's'}', strong: false, onTap: () => _go(k, const LangRoute.oral())),
            ]),
          ]),
        ),
      ]),
    );
  }

  List<Widget> _parts(BuildContext context, LangCourse k, LangData data, LangStore store) {
    final c = PPColors.of(context);
    final plan = data.oralPlan(k).length;
    final n = _points(store);
    int pieces(String kind) => store.pieces.where((p) => asStr(asMap(p['meta'])['kind']) == kind).length;
    Widget part(String name, String key, String title, String meta, String status, VoidCallback onTap, {double? bar}) {
      final weight = data.weight(k, key);
      return PPCard(
        radius: 16,
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(name, style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: c.accent, height: 1.3))),
            if (weight > 0) Text('$weight%', style: PPType.body(context, size: 13, weight: FontWeight.w600, color: c.muted, height: 1.3)),
          ]),
          const SizedBox(height: 4),
          Text(title, style: PPType.body(context, size: 16.5, weight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 3),
          Text(meta, style: PPType.body(context, size: 14, color: c.muted, height: 1.35)),
          const SizedBox(height: 3),
          Text(status, style: PPType.body(context, size: 14, color: c.ink2, height: 1.35)),
          if (bar != null) ...[const SizedBox(height: 8), SoftBar(bar)],
        ]),
      );
    }

    void show(String tab) => setState(() => _library = tab);
    final oralBar = plan == 0 ? 0.0 : n / plan;
    if (k.isA) {
      final hl = k.level == 'HL';
      return [
        part('Paper 1', 'p1', k.course == 'lit' ? 'Guided literary analysis' : 'Guided textual analysis', hl ? '2 texts, 2h 15m' : '1 text, 1h 15m', '${pieces('p1')} practised', () => show('p1')),
        part('Paper 2', 'p2', 'Comparative essay', 'Compare 2 works · 1h 45m', '${store.works.length} work${store.works.length == 1 ? '' : 's'} · ${pieces('p2')} essays', () => show('p2')),
        part('Oral', 'io', 'Individual oral', '10 min + 5 min questions', 'Outline $n of $plan', () => _go(k, const LangRoute.oral()), bar: oralBar),
        if (hl) part('HL essay', 'hl', 'Higher level essay', '1,200–1,500 words', '${pieces('hl')} drafts · written on the website', _website),
      ];
    }
    final reads = data.reading(k);
    final done = reads.where((t) => store.read(asStr(t['id'])).isNotEmpty).length;
    final ab = k.course == 'abinitio';
    final hl = k.level == 'HL';
    return [
      part('Paper 1', 'p1', 'Writing',
          ab ? '1 task · 70–150 words · 1h' : (hl ? '1 task · 450–600 words · 1h 30m' : '1 task · 250–400 words · 1h 15m'), '${pieces('w')} written', () => show('write')),
      part('Paper 2', 'p2', 'Listening and reading', 'Listening ${hl ? '1h' : '45m'} · Reading 1h',
          reads.isEmpty ? 'No reading texts in ${k.language} yet' : 'Reading $done of ${reads.length}', () => show('read'), bar: reads.isEmpty ? null : done / reads.length),
      part('Oral', 'io', 'Individual oral',
          ab ? 'Visual stimulus · 7–10 min' : (hl ? 'Literary extract · 12–15 min' : 'Visual stimulus · 12–15 min'), 'Outline $n of $plan', () => _go(k, const LangRoute.oral()), bar: oralBar),
    ];
  }

  // ---------- Practice library ----------

  Widget _head(BuildContext context, String t, {String action = '', VoidCallback? onTap}) => Row(children: [
        Expanded(child: Semantics(header: true, child: Text(t, style: PPType.display(context, size: 20, weight: FontWeight.w600)))),
        if (action.isNotEmpty) LinkText(action, strong: false, onTap: onTap),
      ]);

  Widget _row(BuildContext context, String title, String sub, {String mark = '', VoidCallback? onTap}) {
    final c = PPColors.of(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.35)),
              ],
            ]),
          ),
          if (mark.isNotEmpty) ...[
            const SizedBox(width: 10),
            Text(mark, style: PPType.body(context, size: 13, weight: FontWeight.w600, color: mark == 'New' ? c.accent : c.ok, height: 1.2)),
          ],
          if (onTap != null) ...[const SizedBox(width: 8), PPIcon('chev-right', size: 15, color: c.muted)],
        ]),
      ),
    );
  }

  Widget _practice(BuildContext context, LangCourse k, LangData data, LangStore store) {
    final c = PPColors.of(context);
    final texts = data.texts(k), questions = data.questions(k), reading = data.reading(k), prompts = data.prompts(k), full = data.fullTexts(k);
    final tabs = <(String, String)>[
      if (k.isA) ...[('p1', 'Paper 1 texts · ${texts.length}'), ('p2', 'Paper 2 questions · ${questions.length}')] else ...[
        if (reading.isNotEmpty) ('read', 'Reading · ${reading.length}'),
        ('write', 'Writing tasks · ${prompts.length}'),
      ],
      if (store.pieces.isNotEmpty) ('mine', 'Your writing · ${store.pieces.length}'),
      if (full.isNotEmpty) ('full', 'Full texts · ${full.length}'),
    ];
    final cur = tabs.any((t) => t.$1 == _library) ? _library : tabs.first.$1;
    Widget none(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(t, style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4)));
    String scored(String id) => store.read(id).isEmpty ? 'New' : '${asInt(store.read(id)['score'])}/${asInt(store.read(id)['max'])}';
    final rows = switch (cur) {
      'p1' => texts.isEmpty
          ? [none('No Paper 1 texts in ${k.language} yet. The ones your teacher gives you work the same way.')]
          : [
              for (final t in texts)
                _row(context, asStr(t['title']), '${asStr(t['body']).split(RegExp(r'\s+')).length} words', onTap: () => _go(k, LangRoute.text(t))),
            ],
      'p2' => questions.isEmpty
          ? [none('No Paper 2 questions in ${k.language} yet.')]
          : [for (final q in questions) _row(context, q.$1, q.$2, onTap: () => _go(k, LangRoute.question(q)))],
      'read' => [
          for (final t in reading)
            _row(context, asStr(t['title']), '${asStr(t['type'])} · ${asList(t['qs']).length} questions · ${asInt(t['mins'])} min',
                mark: scored(asStr(t['id'])),
                onTap: () => _go(k, LangRoute.reading(t))),
        ],
      'write' => prompts.isEmpty
          ? [none('No writing tasks in ${k.language} yet. The text types below show what each one needs.')]
          : [
              for (final p in prompts)
                _row(context, '${asStr(data.type(asStr(p['type']))['name'])} · ${data.theme(asStr(p['theme']))}', asStr(p['text']), onTap: () => _go(k, LangRoute.prompt(p))),
            ],
      'full' => [
          for (final (name, own) in const [('Complete works', false), ('Written for Studylantern', true)])
            if (full.any((t) => t.own == own)) ...[
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 10),
                child: Semantics(header: true, child: Text(name, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: c.ink2, height: 1.3))),
              ),
              for (final t in full.where((t) => t.own == own))
                _row(context, t.title, [if (!own) t.author, t.form, '${_thousands(t.words)} words'].join(' · '), mark: scored(t.id), onTap: () => _go(k, LangRoute.full(t))),
            ],
        ],
      _ => [
          for (final m in store.pieces.map((p) => asMap(p['meta'])))
            _row(context, asStr(m['title'], 'Untitled'), [if (asInt(m['words']) > 0) '${asInt(m['words'])} words', if (asStr(m['score']).isNotEmpty) asStr(m['score'])].join(' · ')),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: PPButton('Open on the website', onPressed: _website)),
        ],
    };
    return PPCard(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _head(context, 'Practice'),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final t in tabs) PPChip(t.$2, selected: t.$1 == cur, onTap: () => setState(() => _library = t.$1))]),
        const SizedBox(height: 12),
        ...rows,
      ]),
    );
  }

  // ---------- Words, works, text types ----------

  Widget _words(BuildContext context, LangCourse k, LangData data, LangStore store) {
    final c = PPColors.of(context);
    final all = store.words(k);
    final now = LangStore.now();
    final review = store.review(k).length;
    return PPCard(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _head(context, k.isA ? 'Literary terms' : 'Words by theme', action: all.isEmpty && k.isA ? '' : 'See all', onTap: () => _go(k, const LangRoute.words(null))),
        const SizedBox(height: 4),
        if (k.isA)
          Text(
              all.isEmpty
                  ? 'No list of terms in ${k.language} yet.'
                  : '${all.length} terms with what each means: ${all.take(4).map((w) => w.word.split(' (').first.toLowerCase()).join(', ')}…',
              style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4))
        else
          for (final th in data.themes)
            Builder(builder: (context) {
              final list = all.where((w) => w.theme == th.$1);
              final due = list.where((w) => w.box > 0 && w.due <= now).length;
              return InkWell(
                onTap: () => _go(k, LangRoute.words(th.$1)),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 46),
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
                  child: Row(children: [
                    Expanded(child: Text(th.$2, style: PPType.body(context, size: 15, weight: FontWeight.w500, height: 1.3))),
                    const SizedBox(width: 8),
                    Text('${list.length} phrase${list.length == 1 ? '' : 's'}${due > 0 ? ' · $due due' : ''}', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.3)),
                  ]),
                ),
              );
            }),
        if (review > 0) ...[const SizedBox(height: 12), PPButton('Review $review', kind: BtnKind.primary, onPressed: () => _go(k, const LangRoute.words(null)))],
      ]),
    );
  }

  Widget _works(BuildContext context, LangStore store) {
    final c = PPColors.of(context);
    final works = store.works;
    return PPCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _head(context, 'Your works'),
        const SizedBox(height: 8),
        if (works.isEmpty) ...[
          Text('The works you study, with their global issues and quotes, show up here once you add them on the website. Paper 2 and the oral use them.',
              style: PPType.body(context, size: 14.5, color: c.muted, height: 1.4)),
          const SizedBox(height: 12),
          PPButton('Open the website', onPressed: _website),
        ],
        for (final w in works)
          Builder(builder: (context) {
            final quotes = asMap(w['quotes']).values.where((q) => !asBool(asMap(q)['x'])).length;
            final issue = asList(w['issues']).map((x) => '$x').where((x) => x.isNotEmpty).firstOrNull;
            return _row(context, asStr(w['title']), [
              [if (asStr(w['author']).isNotEmpty) asStr(w['author']), if (asStr(w['form']).isNotEmpty) asStr(w['form']), '$quotes quote${quotes == 1 ? '' : 's'}'].join(' · '),
              if (issue != null) 'Global issue: $issue',
            ].join('\n'));
          }),
      ]),
    );
  }

  Widget _types(BuildContext context, LangCourse k, LangData data) {
    final c = PPColors.of(context);
    return PPCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _head(context, 'Text types'),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final t in data.types) PPChip(asStr(t['name']), onTap: () => _go(k, LangRoute.type(t)))]),
        const SizedBox(height: 10),
        Text('Each has a checklist of what the examiner looks for.', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.35)),
      ]),
    );
  }
}

enum LangPageKind { text, full, question, reading, prompt, type, words, oral }

/// One page inside a course.
@immutable
class LangRoute {
  final LangPageKind kind;
  final Map<String, dynamic> item;
  final (String, String) pair;
  final String? theme;
  final FullText? text;
  const LangRoute._(this.kind, {this.item = const {}, this.pair = ('', ''), this.theme, this.text});
  const LangRoute.text(Map<String, dynamic> t) : this._(LangPageKind.text, item: t);
  const LangRoute.full(FullText t) : this._(LangPageKind.full, text: t);
  const LangRoute.reading(Map<String, dynamic> t) : this._(LangPageKind.reading, item: t);
  const LangRoute.prompt(Map<String, dynamic> t) : this._(LangPageKind.prompt, item: t);
  const LangRoute.type(Map<String, dynamic> t) : this._(LangPageKind.type, item: t);
  const LangRoute.question((String, String) q) : this._(LangPageKind.question, pair: q);
  const LangRoute.words(String? theme) : this._(LangPageKind.words, theme: theme);
  const LangRoute.oral() : this._(LangPageKind.oral);
}

bool _langHasWordMatch(String hay, String needle) {
  if (hay.isEmpty || needle.isEmpty) return false;
  if (hay == needle) return true;
  final padded = ' $hay ';
  final idx = padded.indexOf(' $needle ');
  if (idx < 0) return false;
  final before = padded.substring(0, idx).trim();
  final after = padded.substring(idx + needle.length + 2).trim();
  if (RegExp(r'(?:^| )(?:not|never|no|neither|without)$').hasMatch(before) ||
      RegExp(r'^(?:degil|değil)(?: |$)').hasMatch(after)) {
    return false;
  }
  return true;
}

/// Marks a reading answer the way the paper does; a true or false also needs the right words from the text.
@visibleForTesting
bool langAnswerRight(Map<String, dynamic> q, String answer, String reason) {
  if (answer.isEmpty) return false;
  final n = langNorm(answer);
  switch (asStr(q['t'])) {
    case 'mc':
      return int.tryParse(answer) == asInt(q['a']);
    case 'tf':
      final r = langNorm(reason);
      return (answer == 't') == asBool(q['a']) && asList(q['j']).every((w) => r.contains(langNorm('$w')));
    case 'word':
      return asList(q['a']).any((w) => langNorm('$w') == n);
    default:
      return n.isNotEmpty && asList(q['a']).any((w) => _langHasWordMatch(n, langNorm('$w')));
  }
}

String _thousands(int n) => n < 1000 ? '$n' : '${n ~/ 1000},${(n % 1000).toString().padLeft(3, '0')}';

String langNorm(String s) => s
    .toLowerCase()
    // the dot a Turkish İ leaves behind, and ı: typed either way they are the same letter here
    .replaceAll('\u0307', '')
    .replaceAll('ı', 'i')
    .replaceAll(RegExp('[’‘]'), "'")
    .replaceAll(RegExp('[“”"]'), '')
    .replaceAll(RegExp(r"[^\p{L}\p{N}%' ]", unicode: true), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

class LanguagePage extends StatefulWidget {
  final LangRoute route;
  final LangCourse course;
  final LangStore store;
  final LangData data;
  const LanguagePage({super.key, required this.route, required this.course, required this.store, required this.data});
  @override
  State<LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends State<LanguagePage> {
  LangCourse get k => widget.course;
  LangStore get store => widget.store;
  LangData get data => widget.data;

  final Map<int, String> _answers = {};
  final Map<int, TextEditingController> _texts = {}; // typed answers and reasons, by question
  bool _checked = false;

  List<LangWord> _session = [];
  int _at = 0;
  int _known = 0;
  bool _turned = false;
  final _newWord = TextEditingController();
  final _newMeaning = TextEditingController();

  late final _issue = TextEditingController(text: asStr(store.oral['issue']));
  late final _points = [
    for (final (i, _) in data.oralPlan(k).indexed) TextEditingController(text: i < store.outline.length ? store.outline[i] : ''),
  ];

  // A full text: the part shown, whether its notes are, and the note that is open
  int _pane = 0;
  bool _notes = true;
  int? _note;
  final Map<int, TapGestureRecognizer> _marks = {};
  final Map<int, GlobalKey> _paras = {};

  @override
  void dispose() {
    for (final m in _marks.values) {
      m.dispose();
    }
    for (final t in _texts.values) {
      t.dispose();
    }
    _newWord.dispose();
    _newMeaning.dispose();
    if (widget.route.kind == LangPageKind.oral) {
      _issue.dispose();
      for (final p in _points) {
        p.dispose();
      }
    }
    unawaited(store.flush());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return Scaffold(
      body: SafeArea(
        child: ThemeBackdrop(
          child: ListenableBuilder(
            listenable: store,
            builder: (context, _) => Stack(children: [
              PageBody(
                maxWidth: 760,
                padding: EdgeInsets.fromLTRB(wide ? 32 : 18, 12, wide ? 32 : 18, _note == null ? 32 : 220),
                children: [
                  const BackBar('Languages'),
                  const SizedBox(height: 14),
                  for (final w in _content(context)) Padding(padding: const EdgeInsets.only(bottom: 14), child: w),
                ],
              ),
              if (_note != null && _pane == 0) Positioned(left: 12, right: 12, bottom: 12 + MediaQuery.paddingOf(context).bottom, child: _noteCard(context, widget.route.text!.notes[_note!])),
            ]),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(BuildContext context) {
    final r = widget.route;
    final t = r.item;
    switch (r.kind) {
      case LangPageKind.text:
        return [
          _title(context, asStr(t['title']), 'Paper 1 · ${asStr(t['kind']) == 'literary' ? 'Literary' : 'Non-literary'}'),
          _passage(context, asStr(t['body']).split('\n\n'), numbered: false),
          _card(context, 'Guiding question', asStr(t['question'])),
          _checklist(context, 'What to have ready', const [
            'A thesis: one sentence that answers the question',
            'Three points, each with a technique and its effect',
            'A short quote for each point',
            'A closing line on what the text does as a whole',
          ]),
        ];
      case LangPageKind.full:
        return _fullText(context, r.text!);
      case LangPageKind.question:
        return [
          _title(context, r.pair.$1, 'Paper 2 · compare two works'),
          _card(context, 'Question', r.pair.$2),
          _checklist(context, 'Plan it', const [
            'Two works chosen that both answer the question',
            'A thesis that says how they differ, not only that they do',
            'Three comparisons, each with evidence from both works',
          ]),
          if (store.works.isNotEmpty)
            _checklist(context, 'Your works', [for (final w in store.works) [asStr(w['title']), asStr(w['author'])].where((x) => x.isNotEmpty).join(', ')]),
        ];
      case LangPageKind.prompt:
        final ty = data.type(asStr(t['type']));
        return [
          _title(context, '${asStr(ty['name'])} · ${data.theme(asStr(t['theme']))}', 'Paper 1 · writing'),
          _card(context, 'Task', asStr(t['text'])),
          _checklist(context, 'A good ${asStr(ty['name']).toLowerCase()} has', [for (final x in asList(ty['list'])) '$x']),
        ];
      case LangPageKind.type:
        return [
          _title(context, asStr(t['name']), 'Text type'),
          _checklist(context, 'What the examiner looks for', [for (final x in asList(t['list'])) '$x']),
        ];
      case LangPageKind.reading:
        return _reading(context, t);
      case LangPageKind.words:
        return _wordsPage(context, r.theme);
      case LangPageKind.oral:
        return _oral(context);
    }
  }

  Widget _title(BuildContext context, String text, String kicker) {
    final c = PPColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(kicker, style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: c.accent, height: 1.3)),
      const SizedBox(height: 5),
      Semantics(header: true, child: Text(text, style: PPType.display(context, size: 26, weight: FontWeight.w600))),
    ]);
  }

  Widget _box(List<Widget> children, {double padding = 18}) =>
      PPCard(padding: EdgeInsets.all(padding), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children));

  Widget _card(BuildContext context, String head, String text) => _box([
        Text(head, style: PPType.body(context, size: 13.5, weight: FontWeight.w600, color: PPColors.of(context).muted, height: 1.3)),
        const SizedBox(height: 6),
        SelectableText(text, style: PPType.body(context, size: 16, height: 1.5)),
      ]);

  Widget _checklist(BuildContext context, String head, List<String> items) {
    final c = PPColors.of(context);
    return _box([
      Text(head, style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
      for (final item in items)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 6, height: 6, margin: const EdgeInsets.only(top: 8), decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle)),
            const SizedBox(width: 10),
            Expanded(child: Text(item, style: PPType.body(context, size: 15, color: c.ink2, height: 1.45))),
          ]),
        ),
    ]);
  }

  Widget _passage(BuildContext context, List<String> paras, {required bool numbered}) {
    final c = PPColors.of(context);
    return _box([
      for (final (i, p) in paras.indexed)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 14),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (numbered)
              Padding(
                padding: const EdgeInsets.only(top: 5, right: 12),
                child: Text('${i + 1}', style: PPType.body(context, size: 12.5, weight: FontWeight.w600, color: c.muted, height: 1.2)),
              ),
            Expanded(child: SelectableText(p, style: PPType.serif(context, size: 17))),
          ]),
        ),
    ]);
  }

  // ---------- Reading, marked like the paper ----------

  TextEditingController _text(int i) => _texts.putIfAbsent(i, TextEditingController.new);

  bool _right(int i, Map<String, dynamic> q) => asStr(q['t']) == 'mc' || asStr(q['t']) == 'tf'
      ? langAnswerRight(q, _answers[i] ?? '', _texts[i]?.text ?? '')
      : langAnswerRight(q, _texts[i]?.text ?? '', '');

  List<Widget> _reading(BuildContext context, Map<String, dynamic> t) {
    final c = PPColors.of(context);
    final qs = asList(t['qs']).map(asMap).toList();
    return [
      _title(context, asStr(t['title']), 'Text · ${asStr(t['type'])} · ${asInt(t['mins'])} min'),
      if (asStr(t['sub']).isNotEmpty) Text(asStr(t['sub']), style: PPType.serif(context, size: 17, color: c.muted, fontStyle: FontStyle.italic)),
      _passage(context, [for (final p in asList(t['paras'])) '$p'], numbered: true),
      ..._questions(context, asStr(t['id']), qs, 'Questions 1–${qs.length}'),
    ];
  }

  /// The questions on a text, checked together at the end; the score is kept with the account.
  List<Widget> _questions(BuildContext context, String id, List<Map<String, dynamic>> qs, String head) {
    final c = PPColors.of(context);
    int score() => [for (final (i, q) in qs.indexed) if (_right(i, q)) i].length;
    return [
      Row(children: [
        Expanded(child: Text(head, style: PPType.display(context, size: 20, weight: FontWeight.w600))),
        if (_checked) Text('${score()} / ${qs.length}', style: PPType.display(context, size: 20, weight: FontWeight.w700)),
      ]),
      for (final (i, q) in qs.indexed) _question(context, c, i, q),
      if (_checked)
        PPButton('Try again', expand: true, height: 48, onPressed: () {
          for (final x in _texts.values) {
            x.clear();
          }
          setState(() {
            _answers.clear();
            _checked = false;
          });
        })
      else ...[
        PPButton('Check answers', kind: BtnKind.primary, expand: true, height: 48, onPressed: () {
          FocusScope.of(context).unfocus();
          setState(() => _checked = true);
          store.saveRead(id, score(), qs.length);
        }),
        Text('Marked like the paper; a true or false needs the right words to count.', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
      ],
    ];
  }

  Widget _question(BuildContext context, PPColors c, int i, Map<String, dynamic> q) {
    final kind = asStr(q['t']);
    final ok = _checked && _right(i, q);
    final options = [for (final o in asList(q['o'])) '$o'];
    final model = switch (kind) {
      'mc' => ok || options.isEmpty ? '' : 'Answer: ${options[asInt(q['a']).clamp(0, options.length - 1)]}',
      'tf' => '${asBool(q['a']) ? 'True' : 'False'}: ${asStr(q['m'])}',
      'word' => ok ? '' : 'Answer: ${asList(q['a']).firstOrNull ?? ''}',
      _ => asStr(q['m']),
    };
    return AbsorbPointer(
      absorbing: _checked,
      child: _box(padding: 16, [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${i + 1}', style: PPType.body(context, size: 15, weight: FontWeight.w700, color: _checked ? (ok ? c.ok : c.bad) : c.muted, height: 1.4)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(kind == 'tf' ? 'True or false? Justify with words from the text.' : asStr(q['q']), style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.4)),
          ),
        ]),
        const SizedBox(height: 10),
        if (kind == 'mc')
          for (final (j, o) in options.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _option(context, c, o, on: _answers[i] == '$j', right: _checked && j == asInt(q['a']), onTap: () => setState(() => _answers[i] = '$j')),
            )
        else if (kind == 'tf') ...[
          Text(asStr(q['s']), style: PPType.serif(context, size: 16.5)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _option(context, c, 'True', on: _answers[i] == 't', right: _checked && asBool(q['a']), onTap: () => setState(() => _answers[i] = 't'))),
            const SizedBox(width: 10),
            Expanded(child: _option(context, c, 'False', on: _answers[i] == 'f', right: _checked && !asBool(q['a']), onTap: () => setState(() => _answers[i] = 'f'))),
          ]),
          const SizedBox(height: 10),
          TextField(controller: _text(i), autocorrect: false, decoration: ppInput(context, hint: 'Words from the text')),
        ] else
          TextField(controller: _text(i), autocorrect: false, decoration: ppInput(context, hint: kind == 'word' ? 'One word or phrase' : 'Your answer')),
        if (_checked) ...[
          const SizedBox(height: 10),
          Text('${ok ? '✓ Right.' : '✗'} $model', style: PPType.body(context, size: 14, color: ok ? c.ok : c.bad, height: 1.4)),
        ],
      ]),
    );
  }

  Widget _option(BuildContext context, PPColors c, String text, {required bool on, required bool right, required VoidCallback onTap}) {
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: right ? c.okSoft : c.paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: right ? c.ok : (on ? c.accent : c.line2))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(children: [
                Container(
                  width: 18,
                  height: 18,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? c.accent : c.line2, width: 1.6)),
                  child: on ? Container(width: 8, height: 8, decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle)) : null,
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: PPType.body(context, size: 15, height: 1.35))),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  // ---------- Full texts: the text with its notes, the analysis, and questions ----------

  static const _noteKinds = {'t': 'Technique', 'e': 'Effect', 'k': 'Key idea'};
  Color _noteColor(PPColors c, String kind) => switch (kind) {
        'e' => c.dark ? const Color(0xFFE6B65C) : const Color(0xFFB7791F),
        'k' => c.dark ? const Color(0xFF5ECFAC) : const Color(0xFF0E8A69),
        _ => c.dark ? const Color(0xFF93ABF6) : const Color(0xFF2F55C9),
      };

  /// Brings the words of a note into the part of the screen its card leaves free.
  void _show(({int para, String quote, String kind, String name, String text}) n) => WidgetsBinding.instance.addPostFrameCallback((_) {
        final at = _paras[n.para]?.currentContext;
        if (at == null || !at.mounted) return;
        final words = n.quote.split('\n').first;
        Rect? spot;
        void look(RenderObject o) {
          if (spot != null) return;
          if (o is RenderParagraph) {
            final i = o.text.toPlainText().indexOf(words);
            final boxes = i < 0 ? const <TextBox>[] : o.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + words.length));
            if (boxes.isNotEmpty) spot = boxes.first.toRect().shift(o.localToGlobal(Offset.zero));
          }
          o.visitChildren(look);
        }

        look(at.findRenderObject()!);
        final position = Scrollable.of(at).position;
        final height = MediaQuery.sizeOf(context).height;
        final y = spot?.center.dy;
        if (y == null || (y > 90 && y < height * .55)) return;
        final to = (position.pixels + y - height * .3).clamp(position.minScrollExtent, position.maxScrollExtent);
        if (PPMotion.reduced(context)) {
          position.jumpTo(to);
        } else {
          unawaited(position.animateTo(to, duration: PPMotion.medium, curve: Curves.easeOut));
        }
      });

  List<Widget> _fullText(BuildContext context, FullText t) {
    final c = PPColors.of(context);
    return [
      _title(context, t.title, t.form),
      UnderlineTabs(labels: const ['Text', 'Analysis', 'Questions'], index: _pane, onChanged: (i) => setState(() => _pane = i)),
      ...switch (_pane) {
        0 => [
            _box([
              Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 8, children: [
                Text.rich(
                  TextSpan(text: t.by, style: PPType.body(context, size: 14, weight: FontWeight.w600, height: 1.4), children: [
                    TextSpan(text: ' · ${t.formYear}', style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
                  ]),
                ),
                PPButton(_notes ? 'Hide notes' : 'Show notes', onPressed: () => setState(() {
                      _notes = !_notes;
                      _note = null;
                    })),
              ]),
              const SizedBox(height: 14),
              SelectionArea(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final (i, p) in t.paras.indexed) _paragraph(context, c, t, i, p)]),
              ),
              Text(t.source, style: PPType.body(context, size: 13, color: c.muted, height: 1.4)),
            ]),
          ],
        1 => _analysis(context, c, t),
        _ => _fullQuestions(context, c, t),
      },
    ];
  }

  /// One paragraph or stanza: notes become marks, and every fifth line of a poem gets its number.
  Widget _paragraph(BuildContext context, PPColors c, FullText t, int i, String text) {
    final style = PPType.serif(context, size: 17);
    final found = <({int at, int end, int note})>[];
    if (_notes) {
      for (final (n, x) in t.notes.indexed) {
        final at = x.para == i && x.quote.isNotEmpty ? text.indexOf(x.quote) : -1;
        if (at >= 0) found.add((at: at, end: at + x.quote.length, note: n));
      }
      found.sort((a, b) => a.at.compareTo(b.at));
    }
    // [from, to) of this paragraph with its marks. A mark inside another keeps only the part after it.
    TextSpan part(int from, int to) {
      final out = <InlineSpan>[];
      var pos = from;
      for (final m in found) {
        final a = math.max(m.at, pos), b = math.min(m.end, to);
        if (a >= b) continue;
        if (a > pos) out.add(TextSpan(text: text.substring(pos, a)));
        final color = _noteColor(c, t.notes[m.note].kind);
        out.add(TextSpan(
          text: text.substring(a, b),
          style: TextStyle(
            backgroundColor: color.withValues(alpha: _note == m.note ? .42 : .2),
            decoration: TextDecoration.underline,
            decorationColor: color,
            decorationThickness: 1.5,
          ),
          semanticsLabel: '${text.substring(a, b)}. Note: ${t.notes[m.note].name}',
          recognizer: _marks.putIfAbsent(m.note, TapGestureRecognizer.new)
            ..onTap = () {
              setState(() => _note = _note == m.note ? null : m.note);
              if (_note != null) _show(t.notes[m.note]);
            },
        ));
        pos = b;
      }
      if (pos < to) out.add(TextSpan(text: text.substring(pos, to)));
      return TextSpan(style: style, children: out);
    }

    Widget row(String number, TextSpan span) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 30,
            child: SelectionContainer.disabled(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(number, maxLines: 1, softWrap: false, style: PPType.body(context, size: 12, color: c.muted, height: 1.2)),
              ),
            ),
          ),
          Expanded(child: Text.rich(span)),
        ]);
    final Widget body;
    if (t.poem) {
      final first = t.linesBefore(i) + 1;
      final lines = <Widget>[];
      var at = 0;
      for (final (n, line) in text.split('\n').indexed) {
        lines.add(row((first + n) % 5 == 0 ? '${first + n}' : '', part(at, at + line.length)));
        at += line.length + 1;
      }
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: lines);
    } else {
      body = row(i == 0 || (i + 1) % 5 == 0 ? '${i + 1}' : '', part(0, text.length));
    }
    return Padding(key: _paras.putIfAbsent(i, GlobalKey.new), padding: EdgeInsets.only(bottom: t.poem ? 20 : 12), child: body);
  }

  Widget _noteCard(BuildContext context, ({int para, String quote, String kind, String name, String text}) n) {
    final c = PPColors.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 736, maxHeight: MediaQuery.sizeOf(context).height * .45),
        child: Semantics(
          liveRegion: true,
          child: Material(
            color: c.paper,
            elevation: 8,
            shadowColor: Colors.black45,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.line2)),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 10, 10, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width: 10, height: 10, decoration: BoxDecoration(color: _noteColor(c, n.kind), shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(n.name, style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3))),
                  PPIconButton('close', tooltip: 'Close', onPressed: () => setState(() => _note = null)),
                ]),
                const SizedBox(height: 4),
                Padding(padding: const EdgeInsets.only(right: 6), child: Text(n.text, style: PPType.body(context, size: 15, color: c.ink2, height: 1.5))),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String head, List<Widget> children) => _box([
        Semantics(header: true, child: Text(head, style: PPType.display(context, size: 19, weight: FontWeight.w600))),
        const SizedBox(height: 8),
        ...children,
      ]);

  List<Widget> _analysis(BuildContext context, PPColors c, FullText t) {
    Widget pairs(String head, String key) => _section(context, head, [
          for (final (i, p) in t.pairs(key).indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: c.line))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.$1, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.35)),
                const SizedBox(height: 2),
                Text(p.$2, style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.45)),
              ]),
            ),
        ]);
    return [
      _section(context, 'About the text', [
        for (final (i, p) in t.about.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 10), child: Text(p, style: PPType.body(context, size: 15, color: c.ink2, height: 1.55))),
      ]),
      _section(context, 'Close reading', [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final k in _noteKinds.entries)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _noteColor(c, k.key).withValues(alpha: .2),
                border: Border.all(color: _noteColor(c, k.key).withValues(alpha: .55)),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(k.value, style: PPType.body(context, size: 13, weight: FontWeight.w500, height: 1.2)),
            ),
        ]),
        const SizedBox(height: 6),
        for (final (i, n) in t.notes.indexed)
          Semantics(
            button: true,
            hint: 'Shows it in the text',
            child: InkWell(
              onTap: () {
                setState(() {
                  _pane = 0;
                  _notes = true;
                  _note = i;
                });
                _show(n);
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: c.line))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(n.quote.replaceAll('\n', ' / '), style: PPType.serif(context, size: 16).copyWith(backgroundColor: _noteColor(c, n.kind).withValues(alpha: .2))),
                  const SizedBox(height: 5),
                  Text(n.name, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.35)),
                  const SizedBox(height: 3),
                  Text(n.text, style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.5)),
                ]),
              ),
            ),
          ),
      ]),
      pairs('How it is built', 'structure'),
      pairs('Themes', 'themes'),
      if (t.pairs('words').isNotEmpty) pairs('Words', 'words'),
    ];
  }

  List<Widget> _fullQuestions(BuildContext context, PPColors c, FullText t) {
    Widget bullets(List<String> items) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final x in items)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(width: 5, height: 5, margin: const EdgeInsets.only(top: 9), decoration: BoxDecoration(color: c.muted, shape: BoxShape.circle)),
                const SizedBox(width: 10),
                Expanded(child: Text(x, style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.5))),
              ]),
            ),
        ]);
    Widget fold(String head, Widget child) => Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 12),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            iconColor: c.muted,
            collapsedIconColor: c.muted,
            title: Text(head, style: PPType.body(context, size: 14.5, weight: FontWeight.w600, color: c.ink2, height: 1.3)),
            children: [child],
          ),
        );
    return [
      ..._questions(context, t.id, t.questions, 'Check your reading'),
      _section(context, k.isA ? 'Paper 1 questions' : 'Analysis questions', [
        Text(
            'Written for Studylantern in the style of the exam. '
            '${k.isA ? 'Write first, then compare with the plan.' : 'Answer aloud or in writing, then compare with the plan.'}',
            style: PPType.body(context, size: 14, color: c.muted, height: 1.45)),
        for (final g in t.guides) ...[
          Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: c.line)),
          Text(g.question, style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.45)),
          const SizedBox(height: 3),
          Text(t.where(g.from, g.to), style: PPType.body(context, size: 13.5, color: c.muted, height: 1.35)),
          fold('Show a plan', Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(g.thesis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.5)),
            bullets(g.points),
          ])),
          if (g.model.isNotEmpty)
            fold('Show a model paragraph', Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: c.surface2, borderRadius: BorderRadius.circular(10)),
              child: Text(g.model, style: PPType.body(context, size: 14.5, color: c.ink2, height: 1.55)),
            )),
        ],
      ]),
      if (t.talk.isNotEmpty) _section(context, 'Talk about it', [bullets(t.talk)]),
    ];
  }

  // ---------- Words ----------

  List<Widget> _wordsPage(BuildContext context, String? theme) {
    final c = PPColors.of(context);
    final head = _title(context, theme != null ? data.theme(theme) : (k.isA ? 'Literary terms' : 'Words by theme'), k.name);
    if (_session.isNotEmpty) return [head, ..._review(context, c)];
    final due = store.review(k, theme: theme).length;
    final list = store.words(k, theme: theme);
    final groups = k.isA ? const [('terms', '')] : data.themes.where((t) => theme == null || t.$1 == theme).toList();
    return [
      head,
      if (due > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: PPButton('Review $due', kind: BtnKind.primary, onPressed: () => setState(() {
                _at = 0;
                _known = 0;
                _turned = false;
                _session = store.review(k, theme: theme);
              })),
        )
      else
        Text('All reviewed for now.', style: PPType.body(context, size: 15, color: c.muted)),
      if (!k.isA && theme != null)
        _box([
          Text('Add your own', style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 10),
          TextField(controller: _newWord, autocorrect: false, textInputAction: TextInputAction.next, decoration: ppInput(context, hint: 'Word or phrase')),
          const SizedBox(height: 10),
          TextField(controller: _newMeaning, decoration: ppInput(context, hint: 'Meaning')),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: PPButton('Add', onPressed: () {
              final w = _newWord.text.trim(), m = _newMeaning.text.trim();
              if (w.isEmpty || m.isEmpty) return;
              store.addWord(theme, w, m);
              _newWord.clear();
              _newMeaning.clear();
            }),
          ),
        ]),
      for (final g in groups)
        if (list.any((w) => w.theme == g.$1)) ...[
          if (theme == null && g.$2.isNotEmpty) MonoLabel(g.$2, size: 12),
          PPCard(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(children: [
              for (final (i, w) in list.where((w) => w.theme == g.$1).indexed)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(border: i == 0 ? null : Border(top: BorderSide(color: c.line))),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(w.word, style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3)),
                        const SizedBox(height: 2),
                        Text(w.meaning, style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
                      ]),
                    ),
                    const SizedBox(width: 10),
                    Semantics(
                      label: w.box == 0 ? 'Not reviewed yet' : 'Box ${w.box} of 6',
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        for (var n = 0; n < 6; n++)
                          Container(width: 5, height: 5, margin: const EdgeInsets.only(left: 2), decoration: BoxDecoration(color: n < w.box ? c.ok : c.line, shape: BoxShape.circle)),
                      ]),
                    ),
                  ]),
                ),
            ]),
          ),
        ],
    ];
  }

  List<Widget> _review(BuildContext context, PPColors c) {
    if (_at >= _session.length) {
      return [
        _box([
          Text('Review finished', style: PPType.display(context, size: 24, weight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text('$_known of ${_session.length} known.', style: PPType.body(context, size: 16, color: c.muted)),
          const SizedBox(height: 14),
          Align(alignment: Alignment.centerLeft, child: PPButton('Back to the list', kind: BtnKind.primary, onPressed: () => setState(() => _session = []))),
        ]),
      ];
    }
    final w = _session[_at];
    void grade(bool known) {
      store.grade(w, known: known);
      setState(() {
        if (known) _known++;
        _turned = false;
        _at++;
      });
    }

    Widget face(List<Widget> inner) => PPCard(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 200, minWidth: double.infinity),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: inner),
          ),
        );
    return [
      Text('${_at + 1} of ${_session.length} · ${data.theme(w.theme)}${w.box == 0 ? ' · new' : ''}', style: PPType.body(context, size: 14, color: c.muted)),
      Semantics(
        button: true,
        hint: _turned ? 'Shows the word' : 'Shows the meaning',
        child: GestureDetector(
          onTap: () => setState(() => _turned = !_turned),
          child: FlipPanel(
            key: ValueKey(w.id),
            flipped: _turned,
            front: face([Text(w.word, textAlign: TextAlign.center, style: PPType.display(context, size: 27, weight: FontWeight.w600))]),
            back: face([
              Text(w.word, textAlign: TextAlign.center, style: PPType.body(context, size: 15, weight: FontWeight.w600, color: c.muted, height: 1.3)),
              const SizedBox(height: 10),
              Text(w.meaning, textAlign: TextAlign.center, style: PPType.body(context, size: 19, height: 1.4)),
            ]),
          ),
        ),
      ),
      if (_turned)
        Row(children: [
          Expanded(child: PPButton('Again', expand: true, height: 50, onPressed: () => grade(false))),
          const SizedBox(width: 10),
          Expanded(child: PPButton('Knew it', kind: BtnKind.primary, expand: true, height: 50, onPressed: () => grade(true))),
        ])
      else
        PPButton('Show meaning', kind: BtnKind.primary, expand: true, height: 50, onPressed: () => setState(() => _turned = true)),
    ];
  }

  // ---------- Oral ----------

  static String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final saved = DateTime.tryParse(asStr(store.oral['date']));
    final init = saved == null || saved.isBefore(today) ? today.add(const Duration(days: 30)) : saved;
    final d = await showDatePicker(context: context, initialDate: init, firstDate: today, lastDate: lastPickable(init), helpText: 'Oral date');
    if (d != null) store.setOral('date', _iso(d));
  }

  List<Widget> _oral(BuildContext context) {
    final c = PPColors.of(context);
    final plan = data.oralPlan(k);
    final date = DateTime.tryParse(asStr(store.oral['date']));
    return [
      _title(context, 'Individual oral', k.name),
      _box([
        Text(
            k.isA ? 'Global issue' : (k.level == 'HL' && k.course == 'b' ? 'Literary extract: work and passage' : 'Visual stimulus: theme and what it shows'),
            style: PPType.body(context, size: 15.5, weight: FontWeight.w600, height: 1.3)),
        const SizedBox(height: 10),
        TextField(
          controller: _issue,
          minLines: 1,
          maxLines: 4,
          onChanged: (v) => store.setOral('issue', v),
          decoration: ppInput(context, hint: k.isA ? 'How technology changes who gets to belong' : 'Theme, and what it shows'),
        ),
        const SizedBox(height: 12),
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 6, children: [
          Text('Oral date', style: PPType.body(context, size: 15)),
          PPButton(date == null ? 'Set a date' : shortDate(date), icon: 'calendar', height: 42, onPressed: _pickDate),
        ]),
      ]),
      _box([
        Text('Your ${plan.length} points', style: PPType.display(context, size: 20, weight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(
            k.isA
                ? 'Up to 10 points on one page. Each starts at the time shown, so the talk lasts 10 minutes.'
                : 'Notes for the presentation. Keep each to a few words: you will speak, not read.',
            style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
        for (final (i, p) in plan.indexed) ...[
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: Text('${i + 1}  ${p.title}', style: PPType.body(context, size: 14.5, weight: FontWeight.w600, height: 1.3))),
            Text('${p.start ~/ 60}:${(p.start % 60).toString().padLeft(2, '0')}', style: PPType.body(context, size: 13, color: c.muted, height: 1.3)),
          ]),
          const SizedBox(height: 6),
          TextField(controller: _points[i], minLines: 1, maxLines: 5, onChanged: (v) => store.setPoint(i, v), decoration: ppInput(context, hint: p.hint)),
        ],
      ]),
      _checklist(context, 'Questions to expect', data.oralQuestions(k)),
      _box([
        Text('What the marks ask for', style: PPType.body(context, size: 16, weight: FontWeight.w600, height: 1.3)),
        for (final x in data.oralCriteria(k)) ...[
          const SizedBox(height: 12),
          Text('${x.key} · ${x.name} /${x.marks}', style: PPType.body(context, size: 14.5, weight: FontWeight.w600, height: 1.3)),
          const SizedBox(height: 2),
          Text(x.note, style: PPType.body(context, size: 14, color: c.muted, height: 1.4)),
        ],
      ]),
    ];
  }
}
