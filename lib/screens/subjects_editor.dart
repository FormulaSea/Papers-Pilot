import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/languages.dart';
import '../core/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/subject_art.dart';
import '../widgets/web_ui.dart';
import 'languages_screen.dart';

bool _open = false;

/// Pick the subjects you take and their level, then your language courses.
Future<void> showSubjectsEditor(BuildContext context) async {
  if (_open) return;
  _open = true;
  try {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SubjectsEditor()));
  } finally {
    _open = false;
  }
}

/// Cards with each subject's banner, as on the website.
class SubjectsEditor extends StatefulWidget {
  const SubjectsEditor({super.key});
  @override
  State<SubjectsEditor> createState() => _SubjectsEditorState();
}

class _SubjectsEditorState extends State<SubjectsEditor> {
  static const _families = [
    ('Sciences', {'physics', 'chemistry', 'biology', 'sehs', 'cs', 'ess'}),
    ('Mathematics', {'math'}),
    ('Individuals and societies', {'economics', 'business', 'politics', 'psychology', 'history', 'geography', 'humanities'}),
    ('The arts', {'music', 'arts'}),
  ];

  final _find = TextEditingController();
  List<String> _choices = [];
  final Map<String, String> _levels = {};
  List<LangCourse> _languages = [];
  LangData? _data = LangData.loaded;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = context.read<AppState>();
    final raw = <String>[];
    try {
      final b = asMap(await s.api.get('/api/bootstrap'));
      raw.addAll(asList(b['subject_choices']).map((e) => '$e'));
      if (raw.isEmpty) raw.addAll(asList(asMap(b['facets'])['subjects']).map((e) => asStr(asMap(e)['name'])));
    } catch (_) {
      // Offline: only the subjects already picked are listed.
    }
    final data = await LangData.load();
    // Legacy, "(First Assessment 2025)" and trailing HL/SL duplicates become one clean IB subject each.
    final picked = <String, String>{};
    for (final p in s.user?.subjects ?? const <SubjectPref>[]) {
      final canon = canonicalSubjectName(p.subject);
      if (canon.isEmpty) continue;
      var lvl = p.level.trim().toUpperCase();
      if (lvl != 'HL' && lvl != 'SL') {
        final m = RegExp(r'\s+(HL|SL)\s*$', caseSensitive: false).firstMatch(p.subject.trim());
        lvl = m != null ? m.group(1)!.toUpperCase() : 'HL';
      }
      if (picked[canon] != 'HL') picked[canon] = lvl;
    }
    final choices = dedupeCanonicalSubjects([...raw.where((x) => x.isNotEmpty), ...picked.keys])
      ..sort((a, b) => shortSubject(a).compareTo(shortSubject(b)));
    if (!mounted) return;
    setState(() {
      _data = data;
      _choices = choices;
      _levels
        ..clear()
        ..addAll(picked);
      _languages = LangCourse.list(s.user);
      _loading = false;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final s = context.read<AppState>();
    setState(() => _saving = true);
    try {
      final r = asMap(await s.write(() => s.api.patch('/api/auth/subjects', {
            'subjects': [for (final e in _levels.entries) {'subject': e.key, 'level': e.value}],
          })));
      if (r['user'] != null) s.setUser(User.fromJson(r['user']));
      final before = LangCourse.list(s.user);
      final same = before.length == _languages.length && before.every(_languages.contains);
      if (!same) {
        final list = [for (final l in _languages) l.toJson()];
        final p = asMap(await s.write(() => s.api.patch('/api/auth/profile', {
              'ui_prefs': {'lang_courses': list},
            })));
        if (p['user'] != null) {
          s.setUser(User.fromJson(p['user']));
        } else if (s.user != null) {
          s.setUser(s.user!.copyWith(uiPrefs: {...s.user!.uiPrefs, 'lang_courses': list}));
        }
      }
      if (!mounted) return;
      toast(context, 'Subjects saved');
      Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) {
        toast(context, e.message);
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final q = _find.text.trim().toLowerCase();
    final shown = q.isEmpty ? _choices : _choices.where((x) => shortSubject(x).toLowerCase().contains(q)).toList();
    final known = {for (final f in _families) ...f.$2};
    final rest = shown.where((x) => !known.contains(subjectArtKey(x))).toList();
    final langs = _data == null ? const <String>[] : _data!.names.where((n) => q.isEmpty || n.toLowerCase().contains(q)).toList();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ThemeBackdrop(
          child: Column(children: [
            Expanded(
              child: PageBody(
                maxWidth: 860,
                padding: EdgeInsets.fromLTRB(wide ? 32 : 18, 12, wide ? 32 : 18, 24),
                children: [
                  const BackBar('Back'),
                  const SizedBox(height: 14),
                  const LargeTitle('Subjects'),
                  const SizedBox(height: 4),
                  Text('What Questions, Notes, Cards and Today show you', style: PPType.body(context, size: 15, color: c.muted, height: 1.4)),
                  const SizedBox(height: 14),
                  SearchBox(controller: _find, hint: 'Find a subject', onChanged: (_) => setState(() {})),
                  const SizedBox(height: 18),
                  if (_loading)
                    const LoadingView()
                  else ...[
                    if (_choices.isEmpty)
                      MessageView(title: 'Couldn\'t load subjects', body: 'Check your connection and try again.', actionLabel: 'Try again', onAction: () {
                        setState(() => _loading = true);
                        _load();
                      }),
                    for (final f in _families) ..._section(context, f.$1, [for (final x in shown) if (f.$2.contains(subjectArtKey(x))) _card(context, c, x)]),
                    ..._section(context, 'Other IB subjects', [for (final x in rest) _card(context, c, x)]),
                    ..._section(context, 'Languages · Group 1 and 2', [for (final l in langs) _language(context, c, l)]),
                  ],
                ],
              ),
            ),
            _footer(context, c),
          ]),
        ),
      ),
    );
  }

  List<Widget> _section(BuildContext context, String title, List<Widget> cards) {
    if (cards.isEmpty) return const [];
    return [
      MonoLabel(title, size: 12),
      const SizedBox(height: 10),
      LayoutBuilder(builder: (context, box) {
        final big = MediaQuery.textScalerOf(context).scale(1) > 1.6;
        final n = box.maxWidth >= 640 ? 3 : (big ? 1 : 2);
        final w = (box.maxWidth - 12 * (n - 1)) / n;
        return Wrap(spacing: 12, runSpacing: 12, children: [for (final x in cards) SizedBox(width: w, child: x)]);
      }),
      const SizedBox(height: 22),
    ];
  }

  Widget _tick(PPColors c, bool on) => Positioned(
        top: 7,
        right: 7,
        child: Container(
          width: 24,
          height: 24,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: on ? c.primary : c.paper.withValues(alpha: .75), shape: BoxShape.circle),
          child: on ? PPIcon('check', size: 14, color: c.onPrimary, stroke: 2.6) : null,
        ),
      );

  Widget _picked(PPColors c, bool on, Widget child) => AnimatedContainer(
        duration: PPMotion.of(context, PPMotion.short),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14)),
        foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: on ? c.primary : c.line, width: on ? 2 : 1)),
        clipBehavior: Clip.antiAlias,
        child: Material(color: c.paper, child: child),
      );

  Widget _card(BuildContext context, PPColors c, String name) {
    final on = _levels.containsKey(name);
    final short = shortSubject(name);
    return _picked(
      c,
      on,
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          selected: on,
          label: '$short, ${on ? 'selected' : 'not selected'}',
          excludeSemantics: true,
          child: InkWell(
            onTap: () => setState(() => on ? _levels.remove(name) : _levels[name] = 'HL'),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Stack(children: [
                Opacity(opacity: on ? 1 : .6, child: SubjectBanner(subject: name, height: 56)),
                _tick(c, on),
              ]),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 46),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(children: [
                    SubjectIcon(name, size: 17, color: subjectTone(name, dark: c.dark)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(short, maxLines: 2, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.2))),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        if (on)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            child: WideSegmented<String>(
              options: const [('HL', 'HL'), ('SL', 'SL')],
              value: _levels[name]!,
              onChanged: (v) => setState(() => _levels[name] = v),
            ),
          ),
      ]),
    );
  }

  /// A language card opens a sheet with the courses it can be taken as.
  Widget _language(BuildContext context, PPColors c, String name) {
    final mine = _languages.where((l) => l.language == name).toList();
    final on = mine.isNotEmpty;
    final line = on ? mine.map((l) => '${l.short} ${l.level}').join(', ') : 'Group 1 or 2';
    return _picked(
      c,
      on,
      Semantics(
        button: true,
        selected: on,
        label: '$name, ${on ? line : 'not selected'}',
        excludeSemantics: true,
        child: InkWell(
          onTap: () => _pickLanguage(name),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Stack(children: [
              Opacity(opacity: on ? 1 : .6, child: LanguageBanner(data: _data!, language: name, group: on ? (mine.first.isA ? 'a' : 'b') : 'n', height: 56)),
              _tick(c, on),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.25)),
                Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 13, color: c.muted, height: 1.3)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _pickLanguage(String name) async {
    await PPSheet.show<void>(
      context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final c = PPColors.of(ctx);
        void change(VoidCallback f) {
          setState(f);
          setSheet(() {});
        }

        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.paddingOf(ctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SheetHandle(),
            Text(name, style: PPType.display(ctx, size: 22, weight: FontWeight.w600)),
            for (final kind in LangCourse.kinds) ...[
              const SizedBox(height: 16),
              Text(kind.$2, style: PPType.body(ctx, size: 14, color: c.muted)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, children: [
                for (final lv in kind.$1 == 'abinitio' ? const ['SL'] : const ['SL', 'HL'])
                  Builder(builder: (_) {
                    final course = LangCourse(kind.$1, name, lv);
                    final on = _languages.contains(course);
                    return PPChip(lv, selected: on, onTap: () {
                      change(() {
                        _languages = [
                          for (final l in _languages)
                            if (l.course != kind.$1 || l.language != name) l,
                          if (!on) course,
                        ];
                      });
                    });
                  }),
              ]),
            ],
            const SizedBox(height: 20),
            PPButton('Done', kind: BtnKind.primary, expand: true, height: 48, onPressed: () => Navigator.pop(ctx)),
          ]),
        );
      }),
    );
  }

  Widget _footer(BuildContext context, PPColors c) {
    final hl = _levels.values.where((l) => l == 'HL').length;
    final n = _levels.length;
    final extra = _languages.isEmpty ? '' : ' · ${_languages.length} language${_languages.length == 1 ? '' : 's'}';
    return Container(
      padding: EdgeInsets.fromLTRB(18, 12, 18, 12 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(color: c.paper, border: Border(top: BorderSide(color: c.line))),
      child: Row(children: [
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '$n subject${n == 1 ? '' : 's'}', style: PPType.body(context, size: 14.5, weight: FontWeight.w600, height: 1.35)),
            TextSpan(text: ' · $hl HL, ${n - hl} SL$extra', style: PPType.body(context, size: 14, height: 1.35)),
          ])),
        ),
        const SizedBox(width: 10),
        PPButton('Save subjects', kind: BtnKind.primary, busy: _saving, onPressed: _loading || _choices.isEmpty ? null : _save),
      ]),
    );
  }
}
