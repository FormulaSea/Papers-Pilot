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
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/subject_art.dart';
import '../widgets/web_ui.dart';
import 'coursework_screen.dart';
import 'settings_screen.dart';
import 'subjects_editor.dart';

/// A language's light drawing, on the night sky.
class LanguageBanner extends StatelessWidget {
  final LangData data;
  final String language;
  final double height;
  const LanguageBanner({super.key, required this.data, required this.language, this.height = 110});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(height: height, child: ColoredBox(color: kNight, child: LightPicture('lang-${data.code(language)}'))),
      );
}

/// Languages, as on the website: each course is a book. Several courses are closed books on a shelf; the open one has
/// a tab for every part of the grade, the next thing to do in that part, and everything there is for it. Works, word
/// boxes, reading scores and the oral plan are the account's own and sync with the website; essays are written there.
class LanguagesScreen extends StatefulWidget {
  const LanguagesScreen({super.key});
  @override
  State<LanguagesScreen> createState() => _LanguagesScreenState();
}

class _LanguagesScreenState extends State<LanguagesScreen> with WidgetsBindingObserver {
  LangData? _data = LangData.loaded;
  LangStore? _store;
  String _chosen = '';
  String _part = '';
  bool _open = false; // with several courses: a book is open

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
      _part = '';
      _open = true;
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
    final shelf = courses.length > 1 && !_open;
    final nav = context.watch<NavController?>();
    if (k != null && !shelf && store != null && !store.failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(store.open(k, user: s.user?.id ?? 0));
      });
    }
    // System back closes the book (only while Languages is the visible page: all tabs stay mounted).
    return PopScope(
      canPop: courses.length < 2 || shelf || nav == null || nav.index != 2 || nav.notesShelf != 2,
      onPopInvokedWithResult: (did, _) {
        if (!did) setState(() => _open = false);
      },
      child: PageBody(
      maxWidth: 1040,
      onRefresh: () async {
        if (store == null) return;
        if (store.failed && k != null) {
          await store.open(k, user: s.user?.id ?? 0);
        } else {
          await store.flush();
        }
      },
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
        else if (shelf)
          _shelf(context, courses, data)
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
    ));
  }

  Widget _empty(BuildContext context, LangData data) {
    final c = PPColors.of(context);
    return PPCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(borderRadius: BorderRadius.circular(14), child: LanguageBanner(data: data, language: 'English')),
        const SizedBox(height: 14),
        Text('Pick your Group 1 and Group 2 language courses with your other subjects. The page then shows the right papers, criteria and timings for each.',
            style: PPType.body(context, size: 15, color: c.muted, height: 1.45)),
        const SizedBox(height: 14),
        PPButton('Choose your languages', kind: BtnKind.primary, onPressed: () => showSubjectsEditor(context)),
      ]),
    );
  }

  Widget _edit(BuildContext context) => PPIconButton('pen', tooltip: 'Change your language courses', onPressed: () => showSubjectsEditor(context));

  /// Several courses: a closed book each.
  Widget _shelf(BuildContext context, List<LangCourse> courses, LangData data) {
    return LayoutBuilder(builder: (context, box) {
      final two = box.maxWidth >= 560;
      final w = math.min(300.0, two ? (box.maxWidth - 48) / 2 : box.maxWidth - 40);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerRight, child: _edit(context)),
        const SizedBox(height: 6),
        Wrap(alignment: WrapAlignment.center, spacing: 48, runSpacing: 34, children: [
          for (final x in courses) LanguageBook(key: ValueKey(x.id), course: x, data: data, width: w, onOpen: () => _pick(x)),
        ]),
        const SizedBox(height: 16),
      ]);
    });
  }

  int _points(LangStore store) => store.outline.where((p) => p.trim().isNotEmpty).length;

  int? _oralDays(LangStore store) {
    final d = DateTime.tryParse(asStr(store.oral['date']));
    if (d == null) return null;
    final n = daysBetween(DateTime.now(), d);
    return n >= 0 ? n : null;
  }

  static Color _paper(PPColors c) => c.dark ? c.paper : const Color(0xFFFFFDF8);
  static String _days(int n) => n == 0 ? 'today' : 'in $n day${n == 1 ? '' : 's'}';

  Widget _home(BuildContext context, LangCourse k, List<LangCourse> courses, LangData data, LangStore store) {
    final c = PPColors.of(context);
    final days = _oralDays(store);
    final parts = [
      ('p1', 'Paper 1'),
      ('p2', 'Paper 2'),
      ('io', 'Oral'),
      if (k.isA && k.level == 'HL') ('hl', 'HL essay'),
    ];
    final part = parts.any((p) => p.$1 == _part) ? _part : (days != null && days <= 45 ? 'io' : 'p1');
    final tone = c.dark ? Color.lerp(data.tone(k.language), Colors.white, .35)! : Color.lerp(data.tone(k.language), c.ink, .2)!;
    final spread = _spread(context, part, k, data, store, tone);
    final paper = _paper(c);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (courses.length > 1) ...[BackBar('Your languages', onBack: () => setState(() => _open = false)), const SizedBox(height: 10)],
      Row(children: [
        Expanded(
          child: Text('${k.name} · ${k.level}', maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 14.5, weight: FontWeight.w600, height: 1.3)),
        ),
        _edit(context),
      ]),
      const SizedBox(height: 12),
      _tabs(context, parts, part, k, data, days, tone),
      Container(
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(color: data.deep(k.language), borderRadius: BorderRadius.circular(14)),
        child: Container(
          decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(10)),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(builder: (context, box) {
            final (left, right) = (_left(context, k, data, spread, tone), _right(context, spread));
            if (box.maxWidth < 700) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [left, Divider(height: 1, color: c.line), right]);
            }
            return IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: left),
                // the fold between the two pages
                SizedBox(
                  width: 1,
                  child: OverflowBox(
                    maxWidth: 60,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: c.dark ? .3 : .09), Colors.black.withValues(alpha: 0)]),
                        ),
                        child: const SizedBox(width: 60, height: double.infinity),
                      ),
                    ),
                  ),
                ),
                Expanded(child: right),
              ]),
            );
          }),
        ),
      ),
      if (!k.isA) ...[
        const SizedBox(height: 14),
        Text('For exams up to November 2028. From May 2029 this is a new course, and its papers may change.', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4)),
      ],
      if (store.status.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text(store.status, style: PPType.body(context, size: 13, color: c.muted)),
      ],
    ]);
  }

  /// The book's tabs: the parts of the grade, each with its weight.
  Widget _tabs(BuildContext context, List<(String, String)> parts, String cur, LangCourse k, LangData data, int? days, Color tone) {
    final c = PPColors.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        const SizedBox(width: 12),
        for (final p in parts) ...[
          Semantics(
            button: true,
            selected: p.$1 == cur,
            child: Material(
              color: p.$1 == cur ? data.deep(k.language) : c.surface2,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => setState(() => _part = p.$1),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48, minWidth: 70),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(p.$2, style: PPType.body(context, size: 14.5, weight: FontWeight.w600, color: p.$1 == cur ? Colors.white : c.ink, height: 1.25)),
                      Text([if (p.$1 == 'io' && days != null) _days(days), '${data.weight(k, p.$1)}%'].join(' · '),
                          style: PPType.body(context, size: 12.5, color: p.$1 == cur ? Colors.white.withValues(alpha: .86) : c.muted, height: 1.25)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 5),
        ],
      ]),
    );
  }

  Widget _left(BuildContext context, LangCourse k, LangData data, _Spread s, Color tone) {
    final c = PPColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${s.head} · ${s.side}', style: PPType.body(context, size: 13.5, color: c.muted, height: 1.35)),
        const SizedBox(height: 20),
        if (s.kick.isNotEmpty) ...[
          Text(s.kick, style: PPType.body(context, size: 13.5, weight: FontWeight.w500, color: tone, height: 1.3)),
          const SizedBox(height: 6),
        ],
        Semantics(header: true, child: Text(s.title, style: PPType.serif(context, size: 25, weight: FontWeight.w600, height: 1.2))),
        if (s.by.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(s.by, style: PPType.serif(context, size: 15.5, color: c.ink2, height: 1.4)),
        ],
        if (s.text.isNotEmpty) ...[
          const SizedBox(height: 12),
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF000000), Color(0xFF000000), Color(0x33000000)],
              stops: [0, .6, 1],
            ).createShader(r),
            child: Text(s.text, maxLines: 6, overflow: TextOverflow.clip, style: PPType.serif(context, size: 16, color: c.ink2, height: 1.65)),
          ),
        ],
        if (s.why.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(s.why, style: PPType.body(context, size: 14.5, color: c.muted, height: 1.45)),
        ],
        const SizedBox(height: 16),
        Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: s.actions),
        const SizedBox(height: 24),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: AspectRatio(
              aspectRatio: 34 / 12,
              child: ClipRRect(borderRadius: BorderRadius.circular(6), child: LanguageBanner(data: data, language: k.language)),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _right(BuildContext context, _Spread s) {
    final c = PPColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: Text(s.listTitle, style: PPType.serif(context, size: 19, weight: FontWeight.w600, height: 1.3))),
        const SizedBox(height: 4),
        if (s.list.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Nothing here yet.', style: PPType.body(context, size: 14.5, color: c.muted))),
        ...s.list,
        if (s.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(s.note, style: PPType.body(context, size: 13.5, color: c.muted, height: 1.4))),
        if (s.foot != null) ...[const SizedBox(height: 14), Divider(height: 1, color: c.line), const SizedBox(height: 8), s.foot!],
      ]),
    );
  }

  /// One line of a list of contents: a title, dots, and what is known about it.
  Widget _entry(BuildContext context, String title, String meta, {bool done = false, VoidCallback? onTap}) {
    final c = PPColors.of(context);
    final paper = _paper(c);
    return Semantics(
      button: onTap != null,
      label: [title, if (meta.isNotEmpty) meta, if (done) 'done'].join(', '),
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 46),
          child: CustomPaint(
            painter: meta.isEmpty ? null : _LeaderDots(c.ink.withValues(alpha: .26)),
            child: Row(children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    color: paper,
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.serif(context, size: 16, height: 1.3)),
                  ),
                ),
              ),
              if (meta.isNotEmpty)
                Container(
                  color: paper,
                  padding: const EdgeInsets.only(left: 8),
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(done ? '✓ $meta' : meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PPType.body(context, size: 14, weight: done ? FontWeight.w600 : FontWeight.w400, color: done ? c.ok : c.muted, height: 1.3)),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _group(BuildContext context, String name) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 2),
        child: Text(name, style: PPType.body(context, size: 14, weight: FontWeight.w500, color: PPColors.of(context).muted, height: 1.3)),
      );

  Widget _foot(BuildContext context, String title, String meta, List<Widget> actions) => Wrap(
        spacing: 14,
        runSpacing: 6,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text.rich(TextSpan(text: title, style: PPType.body(context, size: 14.5, weight: FontWeight.w600, height: 1.3), children: [
            if (meta.isNotEmpty) TextSpan(text: '  $meta', style: PPType.body(context, size: 14, color: PPColors.of(context).muted, height: 1.3)),
          ])),
          Wrap(spacing: 14, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
        ],
      );

  _Spread _spread(BuildContext context, String part, LangCourse k, LangData data, LangStore store, Color tone) {
    Widget go(String label, VoidCallback onTap) => PPButton(label, kind: BtnKind.primary, onPressed: onTap);
    final full = data.fullTexts(k);
    String score(FullText t) => store.read(t.id).isEmpty ? '' : '${asInt(store.read(t.id)['score'])}/${asInt(store.read(t.id)['max'])}';
    Widget text(FullText t) => _entry(context, t.title, score(t).isEmpty ? t.author : score(t), done: score(t).isNotEmpty, onTap: () => _go(k, LangRoute.full(t)));
    final next = full.where((t) => score(t).isEmpty).firstOrNull ?? full.firstOrNull;

    // the student's own pieces of these kinds; they are opened on the website
    List<Widget> own(String kind) {
      final mine = store.pieces.map((p) => asMap(p['meta'])).where((m) => asStr(m['kind']) == kind).toList();
      return [
        if (mine.isNotEmpty) _group(context, 'Your writing'),
        for (final m in mine)
          _entry(context, asStr(m['title'], 'Untitled'), asStr(m['score']).isNotEmpty ? asStr(m['score']) : (asInt(m['words']) > 0 ? '${asInt(m['words'])} words' : 'Started'),
              done: asStr(m['score']).isNotEmpty, onTap: _website),
      ];
    }

    Widget words() {
      final all = store.words(k).length, review = store.review(k).length;
      return _foot(context, k.isA ? 'Literary terms' : 'Words by theme', '$all', [
        LinkText('See all', strong: false, onTap: () => _go(k, const LangRoute.words(null))),
        if (review > 0) PPButton('Review $review', height: 40, onPressed: () => _go(k, const LangRoute.words(null))),
      ]);
    }

    _Spread reading(String head, String side, String action, String noneTitle, String noneWhy) => _Spread(
          head: head,
          side: side,
          kick: next == null ? '' : (score(next).isEmpty ? 'Next up' : 'Read again'),
          title: next?.title ?? noneTitle,
          by: next == null ? '' : '${next.author} · ${next.form} · ${_thousands(next.words)} words',
          text: next == null ? '' : next.paras.take(3).join(next.poem ? '\n\n' : '\n'),
          why: next == null ? noneWhy : '',
          actions: [if (next != null) go(action, () => _go(k, LangRoute.full(next))) else go(k.isA ? 'Literary terms' : 'Words by theme', () => _go(k, const LangRoute.words(null)))],
          listTitle: k.isA ? 'Texts' : 'Reading texts',
          list: const [],
          foot: store.words(k).isEmpty ? null : words(),
        );

    final hl = k.level == 'HL', ab = k.course == 'abinitio';
    if (part == 'p1' && k.isA) {
      final kind = k.course == 'lit' ? 'literary' : 'non-literary';
      final rest = full.where((t) => t.kind != kind).toList();
      return reading(k.course == 'lit' ? 'Guided literary analysis' : 'Guided textual analysis', hl ? '2 texts · 2h 15m' : '1 text · 1h 15m', 'Read and analyse', 'Bring your own text',
              'There are no texts in ${k.language} yet. Paste one from your teacher or a past paper on the website, and write your analysis beside it.')
          .copy(list: [
        for (final t in full.where((t) => t.kind == kind)) text(t),
        if (rest.isNotEmpty) _group(context, kind == 'literary' ? 'Non-literary' : 'Literary'),
        for (final t in rest) text(t),
        ...own('p1'),
      ]);
    }
    if (part == 'p1') {
      final prompts = data.prompts(k), first = prompts.firstOrNull;
      String name(Map<String, dynamic> p) => asStr(data.type(asStr(p['type']))['name']);
      return _Spread(
        head: 'Writing',
        side: ab ? '2 tasks · 1h' : (hl ? '1 task · 1h 30m' : '1 task · 1h 15m'),
        kick: first == null ? '' : 'Next · ${ab ? '70–150' : (hl ? '450–600' : '250–400')} words',
        title: first == null ? 'Choose a text type' : name(first),
        text: first == null ? '' : asStr(first['text']),
        why: first == null ? 'Pick one, write, and check it against its list of features.' : '',
        actions: [if (first != null) go('See the task', () => _go(k, LangRoute.prompt(first)))],
        listTitle: 'Writing tasks',
        list: [
          for (final th in data.themes)
            if (prompts.any((p) => asStr(p['theme']) == th.$1)) ...[
              _group(context, th.$2),
              for (final p in prompts.where((p) => asStr(p['theme']) == th.$1)) _entry(context, name(p), '', onTap: () => _go(k, LangRoute.prompt(p))),
            ],
          _group(context, 'Text types'),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 8, runSpacing: 8, children: [for (final t in data.types) PPChip(asStr(t['name']), onTap: () => _go(k, LangRoute.type(t)))]),
          ),
          ...own('w'),
        ],
      );
    }
    if (part == 'p2' && k.isA) {
      final works = store.works, questions = data.questions(k), few = works.length < 2, q = questions.firstOrNull;
      final quotes = works.fold(0, (n, w) => n + asMap(w['quotes']).values.where((x) => !asBool(asMap(x)['x'])).length);
      return _Spread(
        head: 'Comparative essay',
        side: '2 works · 1h 45m',
        kick: few || q == null ? '' : 'Next · 25 min',
        title: few ? 'Add the works you study' : (q?.$1 ?? 'Write on a question from class'),
        text: few || q == null ? '' : q.$2,
        why: few
            ? 'The essay compares two of them. Add them on the website with their global issues and a few quotes; the oral uses them too.'
            : 'With ${works.take(2).map((w) => asStr(w['title'])).join(' and ')}.',
        actions: [if (few) go('Open the website', _website) else if (q != null) go('Plan the essay', () => _go(k, LangRoute.question(q)))],
        listTitle: 'Questions',
        list: [
          for (final x in questions) _entry(context, x.$1, '', onTap: () => _go(k, LangRoute.question(x))),
          if (works.isNotEmpty) _group(context, 'Your works'),
          for (final w in works) _entry(context, asStr(w['title']), asStr(w['author'])),
          ...own('p2'),
        ],
        foot: _foot(context, 'Your works', works.isEmpty ? 'none yet' : '${works.length} · $quotes quote${quotes == 1 ? '' : 's'}', [LinkText('Open the website', strong: false, onTap: _website)]),
      );
    }
    if (part == 'p2') {
      final lit = full.where((t) => t.kind == 'literary').toList();
      return reading('Listening and reading', 'Listening ${hl && !ab ? '1h' : '45m'} · Reading 1h', 'Read and answer', 'Practise with your class texts',
              'There are no reading texts in ${k.language} yet. The words by theme still help.')
          .copy(list: [
        for (final t in full.where((t) => t.kind != 'literary')) text(t),
        if (lit.isNotEmpty) _group(context, 'Literary'),
        for (final t in lit) text(t),
      ], note: 'For listening, practise with the recordings from class.');
    }
    if (part == 'io') {
      final plan = data.oralPlan(k), n = _points(store), days = _oralDays(store), ready = plan.isNotEmpty && n >= plan.length;
      final date = DateTime.tryParse(asStr(store.oral['date']));
      void open() => _go(k, const LangRoute.oral());
      return _Spread(
        head: 'Individual oral',
        side: k.isA ? '10 min + 5 min questions' : (ab ? '7–10 min' : '12–15 min'),
        kick: days == null ? '' : 'Your oral is ${_days(days)}',
        title: ready ? 'Say it once, point by point' : (n > 0 ? 'Finish your plan' : 'Plan what you will say'),
        text: asStr(store.oral['issue']),
        why: ready
            ? 'Read your plan aloud with a timer.'
            : (k.isA ? 'One global issue, two works, ten points. A line for each is enough.' : '${plan.length} points. A few words for each is enough.'),
        actions: [go(ready ? 'Open the plan' : (n > 0 ? 'Continue' : 'Start the plan'), open)],
        listTitle: 'Your points',
        list: [
          for (final (i, p) in plan.indexed)
            _entry(context, p.title, '${p.start ~/ 60}:${(p.start % 60).toString().padLeft(2, '0')}', done: i < store.outline.length && store.outline[i].trim().isNotEmpty, onTap: open),
        ],
        foot: _foot(context, 'Oral date', date == null ? 'not set' : shortDate(date), [LinkText(date == null ? 'Set the date' : 'Change', strong: false, onTap: open)]),
      );
    }
    final drafts = own('hl');
    return _Spread(
      head: 'Higher level essay',
      side: '1,200–1,500 words',
      title: drafts.isEmpty ? 'Choose a line of inquiry' : 'Your essay is on the website',
      why: 'One work, and one question you want to answer about it. The essay is written on the website.',
      actions: [go('Open the website', _website)],
      listTitle: 'Drafts',
      list: drafts,
    );
  }
}

/// The two pages of a part: the next thing to do, and the list of everything there is.
class _Spread {
  final String head, side, kick, title, by, text, why, listTitle, note;
  final List<Widget> actions, list;
  final Widget? foot;
  const _Spread({
    required this.head,
    required this.side,
    this.kick = '',
    required this.title,
    this.by = '',
    this.text = '',
    this.why = '',
    required this.actions,
    required this.listTitle,
    required this.list,
    this.note = '',
    this.foot,
  });
  _Spread copy({required List<Widget> list, String note = ''}) => _Spread(
      head: head, side: side, kick: kick, title: title, by: by, text: text, why: why, actions: actions, listTitle: listTitle, list: list, note: note, foot: foot);
}

class _LeaderDots extends CustomPainter {
  final Color color;
  _LeaderDots(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    for (var x = 1.0; x < size.width; x += 5) {
      canvas.drawCircle(Offset(x, size.height / 2), .9, p);
    }
  }

  @override
  bool shouldRepaint(_LeaderDots old) => old.color != color;
}

/// A language course as a closed book: the greeting, the language's lights on its own colour, and the course. Its
/// cover turns over when it is opened.
class LanguageBook extends StatefulWidget {
  final LangCourse course;
  final LangData data;
  final double width;
  final VoidCallback onOpen;
  const LanguageBook({super.key, required this.course, required this.data, required this.width, required this.onOpen});
  @override
  State<LanguageBook> createState() => _LanguageBookState();
}

class _LanguageBookState extends State<LanguageBook> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(milliseconds: 460));

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_turn.isAnimating) return;
    if (!PPMotion.reduced(context)) {
      await _turn.forward();
      if (!mounted) return;
    }
    widget.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.course, w = widget.width, h = w * 4 / 3;
    final deep = widget.data.deep(k.language);
    Color night(double keep) => Color.lerp(Colors.black, deep, keep)!;
    const ink = Color(0xFFFFF8EC);
    const shape = BorderRadius.horizontal(left: Radius.circular(4), right: Radius.circular(9));
    final sub = switch (k.course) { 'lit' => 'Literature', 'langlit' => 'Language and literature', 'abinitio' => 'ab initio', _ => 'Language acquisition' };
    final name = k.course == 'abinitio' ? k.language : '${k.language} ${k.isA ? 'A' : 'B'}';
    final face = ClipRRect(
      borderRadius: shape,
      child: DecoratedBox(
        decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(.08, -.16), radius: .9, colors: [night(.73), night(.48), night(.3)], stops: const [0, .6, 1])),
        child: Stack(children: [
          Positioned(
            left: w * .04,
            right: 0,
            top: h * .13,
            height: h * .58,
            child: _soft(
              // the lights lie straight on the cover's colour
              Image.asset('assets/lights/lang-${widget.data.code(k.language)}-hn.webp',
                  fit: BoxFit.cover, filterQuality: FilterQuality.medium, errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            ),
          ),
          // the hinge
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.black.withValues(alpha: .34), Colors.black.withValues(alpha: .1), Colors.white.withValues(alpha: .13), Colors.black.withValues(alpha: .16), Colors.black.withValues(alpha: 0)],
                  stops: [0, 13 / w, 16 / w, 20 / w, 30 / w],
                ),
              ),
            ),
          ),
          Positioned(right: 20, top: 22, child: Text(k.level, style: PPType.body(context, size: 14, weight: FontWeight.w600, color: ink.withValues(alpha: .8), height: 1))),
          Positioned(
            left: 34,
            right: 20,
            top: 26,
            child: Text(widget.data.hello(k.language), textAlign: TextAlign.center, maxLines: 1, style: PPType.serif(context, size: 22, weight: FontWeight.w500, color: ink, height: 1.15)),
          ),
          Positioned(
            left: 34,
            right: 20,
            bottom: 26,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              FittedBox(fit: BoxFit.scaleDown, child: Text(name, style: PPType.serif(context, size: 27, weight: FontWeight.w600, color: ink, height: 1.15))),
              const SizedBox(height: 4),
              Text(sub, textAlign: TextAlign.center, maxLines: 2, style: PPType.serif(context, size: 15.5, color: ink.withValues(alpha: .86), height: 1.3)),
            ]),
          ),
        ]),
      ),
    );
    return Semantics(
      button: true,
      label: 'Open ${k.name} ${k.level}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: _open,
        child: PPPressable(
          child: SizedBox(
            width: w + 8,
            height: h + 8,
            child: Stack(clipBehavior: Clip.none, children: [
              // the pages
              Positioned(
                left: 3,
                top: 5,
                width: w + 4,
                height: h + 3,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFFBF8F1),
                    borderRadius: shape,
                    border: Border.all(color: deep, width: 1.5),
                    boxShadow: [BoxShadow(color: const Color(0xFF1E140A).withValues(alpha: .3), blurRadius: 24, offset: const Offset(0, 14), spreadRadius: -8)],
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                width: w,
                height: h,
                child: AnimatedBuilder(
                  animation: _turn,
                  builder: (context, child) {
                    final t = Curves.easeInOutCubic.transform(_turn.value);
                    return Opacity(
                      opacity: t < .8 ? 1 : (1 - t) / .2,
                      child: Transform(
                        alignment: Alignment.centerLeft,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, .0009)
                          ..rotateY(math.pi * .62 * t),
                        child: child,
                      ),
                    );
                  },
                  child: face,
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Fades a picture out at its edges, and leaves only its light on what lies under it.
  Widget _soft(Widget picture) {
    Widget fade(bool across, List<double> stops, Widget child) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => LinearGradient(
            begin: across ? Alignment.centerLeft : Alignment.topCenter,
            end: across ? Alignment.centerRight : Alignment.bottomCenter,
            colors: const [Color(0x00000000), Color(0xFF000000), Color(0xFF000000), Color(0x00000000)],
            stops: stops,
          ).createShader(r),
          child: child,
        );
    return ColorFiltered(
      // black becomes clear: a pixel is as solid as it is bright
      colorFilter: const ColorFilter.matrix([
        1, 0, 0, 0, 0, //
        0, 1, 0, 0, 0, //
        0, 0, 1, 0, 0, //
        1, 1, 1, 0, 0, //
      ]),
      child: fade(false, const [0, .14, .84, 1], fade(true, const [0, .12, .9, 1], picture)),
    );
  }
}

enum LangPageKind { full, question, prompt, type, words, oral }

/// One page inside a course.
@immutable
class LangRoute {
  final LangPageKind kind;
  final Map<String, dynamic> item;
  final (String, String) pair;
  final String? theme;
  final FullText? text;
  const LangRoute._(this.kind, {this.item = const {}, this.pair = ('', ''), this.theme, this.text});
  const LangRoute.full(FullText t) : this._(LangPageKind.full, text: t);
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

  // ---------- Reading, marked like the paper ----------

  TextEditingController _text(int i) => _texts.putIfAbsent(i, TextEditingController.new);

  bool _right(int i, Map<String, dynamic> q) => asStr(q['t']) == 'mc' || asStr(q['t']) == 'tf'
      ? langAnswerRight(q, _answers[i] ?? '', _texts[i]?.text ?? '')
      : langAnswerRight(q, _texts[i]?.text ?? '', '');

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
