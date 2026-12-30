import 'dart:async';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:pdfx/pdfx.dart';
import 'package:provider/provider.dart';

import '../core/api.dart';
import '../core/bank_filters.dart';
import '../core/models.dart';
import '../core/offline_store.dart';
import '../core/pack_pdf_engine.dart';
import '../core/topic_tree.dart';
import '../widgets/topic_tree.dart';
import '../state/app_state.dart';
import '../state/nav.dart';
import '../theme/app_theme.dart';
import '../theme/motion.dart';
import '../theme/tokens.dart';
import '../widgets/app_tour.dart';
import '../widgets/web_ui.dart';
import '../widgets/bank_filter_sheet.dart';
import '../widgets/common.dart';
import '../widgets/icons.dart';
import '../widgets/lanterns.dart';
import 'class_screen.dart';
import 'practice_session.dart';
import 'questions_screen.dart' show readFacets;

/// Practice pack in three steps: choose questions -> review -> build 100% on-device PDF.
class PacksScreen extends StatefulWidget {
  const PacksScreen({super.key});
  @override
  State<PacksScreen> createState() => _PacksScreenState();
}

class _PacksScreenState extends State<PacksScreen> {
  int step = 1;
  int _prevStep = 1;
  int _seenVisit = -1;

  // Step 1: Auto-Fill + live preview (same BankFilters model as Questions)
  final BankFilters f = BankFilters();
  List<String> subjects = [];
  List<String> topicOptions = [];
  Map<String, dynamic> _facets = {};
  bool anyRated = false;
  int count = 10;
  bool fillAll = false;
  bool excludeCurrent = false;
  bool moreFilters = false;
  bool filling = false;
  bool _filtersLoaded = false;

  int? previewTotal;
  Map<String, int> previewTopicCounts = {};
  Timer? _previewDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _restoreSavedFilters();
    });
    f.setSort('random');
  }

  /// The order of the question list, which is remembered with the choices. A pack is mixed unless another order is
  /// picked here, and that stays here.
  String _listSort = 'year_desc';
  int? _listSeed;

  BankFilters get _kept => BankFilters()
    ..copyFrom(f)
    ..sort = _listSort
    ..seed = _listSeed;

  void _saveFilters() => unawaited(_kept.saveForUser(context.read<AppState>().user?.id));

  Future<void>? _filtersFuture;

  Future<void> _restoreSavedFilters() {
    if (_filtersLoaded) return _filtersFuture ?? Future.value();
    _filtersLoaded = true;
    final fut = () async {
      final uid = context.read<AppState>().user?.id;
      final savedFilters = await BankFilters.loadForUser(uid);
      if (savedFilters != null && mounted) {
        _listSort = savedFilters.sort;
        _listSeed = savedFilters.seed;
        setState(() => f
          ..copyFrom(savedFilters)
          ..setSort('random'));
        if (f.subject.isNotEmpty) {
          await _loadTopics();
        } else {
          _schedulePreview();
        }
      }
    }();
    _filtersFuture = fut;
    return fut;
  }

  // Step 3: On-device PDF options (6 palettes)
  final _title = TextEditingController(text: 'Practice pack');
  final _subtitle = TextEditingController(text: 'Past-Paper Practice Pack');
  final _student = TextEditingController();
  String palette = 'classic';
  String dotStyle = 'grid_5mm';
  bool workingSpace = true;
  bool links = true;
  bool coverOptions = true;
  bool building = false;
  double buildProgress = 0;
  String buildStage = '';

  List<Pack> saved = [];

  @override
  void dispose() {
    _previewDebounce?.cancel();
    _title.dispose();
    _subtitle.dispose();
    _student.dispose();
    super.dispose();
  }

  Future<void> _loadBasics() async {
    await _restoreSavedFilters();
    if (!mounted) return;
    final s = context.read<AppState>();
    unawaited(s.refreshLocalPdfs());
    try {
      final b = asMap(await s.api.get('/api/bootstrap'));
      if (!mounted) return;
      final parsedFacets = readFacets(b['facets']);
      setState(() {
        _facets = parsedFacets;
        anyRated = asInt(parsedFacets['rated_questions']) > 0;
        subjects = asList(parsedFacets['subjects']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
        if (subjects.isEmpty) subjects = asList(b['subject_choices']).map((e) => '$e').toList();
        saved = asList(b['packs']).map((e) => Pack(asMap(e))).toList();
        if (f.subject.isEmpty && topicOptions.isEmpty) {
          topicOptions = asList(parsedFacets['topics']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
        }
      });
      if (f.subject.isNotEmpty) {
        unawaited(_loadTopics());
      } else {
        _schedulePreview();
      }
      // Hydrate cached pack items so status/marks stay fresh.
      if (s.packItems.isNotEmpty) {
        unawaited(_hydratePackItems());
      }
    } catch (_) {}
  }

  Future<void> _hydratePackItems() async {
    final s = context.read<AppState>();
    final ids = s.packItems.map((q) => q.id).where((id) => id > 0).toList();
    if (ids.isEmpty) return;
    try {
      final r = asMap(await s.api.post('/api/packs/hydrate-ids', {'question_ids': ids}));
      final hydrated = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      if (mounted && hydrated.isNotEmpty) s.setPack(hydrated);
    } catch (_) {}
  }

  /// The website's topic list from the last preview; empty from an older server, then [topicOptions] is used.
  List<TopicSubject> topicTree = const [];

  int _topicsGen = 0;
  int _previewGen = 0;

  Iterable<SubjectPref> get _levelSubjects =>
      f.myOnly ? context.read<AppState>().user?.subjects ?? const <SubjectPref>[] : const <SubjectPref>[];

  List<String> _facetTopicsFor(String subj) {
    final canon = canonicalSubjectName(subj).toLowerCase();
    if (canon.isNotEmpty) {
      final out = <String>{};
      for (final sj in asList(_facets['subjects']).map(asMap)) {
        if (canonicalSubjectName(asStr(sj['name'])).toLowerCase() != canon) continue;
        for (final t in asList(sj['topics']).map(asMap)) {
          final tn = asStr(t['name']);
          if (tn.isNotEmpty) out.add(tn);
        }
      }
      if (out.isNotEmpty) return out.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    }
    return asList(_facets['topics']).map((e) => asStr(asMap(e)['name'])).where((e) => e.isNotEmpty).toList();
  }

  Future<void> _loadTopics() async {
    f.level = levelIn(_levelSubjects, f.subject, f.level);
    topicTree = const []; // of the subject before
    final myGen = ++_topicsGen;
    final s = context.read<AppState>();
    if (f.subject.isEmpty) {
      topicOptions = _facetTopicsFor('');
      setState(() {});
      _schedulePreview();
      return;
    }
    topicOptions = _facetTopicsFor(f.subject);
    try {
      final r = asMap(await s.api.get('/api/topics', query: {'subject': f.subject}));
      if (mounted && myGen == _topicsGen) {
        final remote = asList(r['topics']).map((e) => e is Map ? asStr(e['name']) : '$e').where((e) => e.isNotEmpty).toList();
        setState(() => topicOptions = remote.isNotEmpty ? remote : _facetTopicsFor(f.subject));
      }
    } catch (_) {
      if (mounted && myGen == _topicsGen) setState(() {});
    }
    if (mounted && myGen == _topicsGen) _schedulePreview();
  }

  Map<String, dynamic> _autofillBody(AppState s) => f.packBody(
        mySubjects: s.user?.subjects ?? const <SubjectPref>[],
        maxQuestions: count,
        fillAll: fillAll,
        excludeIds: excludeCurrent ? s.packItems.map((q) => q.id).toList() : const [],
      );

  void _schedulePreview() {
    _previewDebounce?.cancel();
    _previewDebounce = Timer(const Duration(milliseconds: 260), _fetchPreview);
  }

  Future<void> _fetchPreview() async {
    if (!mounted) return;
    final myGen = ++_previewGen;
    final s = context.read<AppState>();
    try {
      final r = asMap(await s.api.post('/api/packs/autofill-preview', _autofillBody(s)));
      if (!mounted || myGen != _previewGen) return;
      final tc = <String, int>{};
      final rawTc = asMap(r['topic_counts']);
      rawTc.forEach((k, v) => tc[k] = asInt(v));
      if (tc.isEmpty) {
        for (final item in asList(r['topics'])) {
          final m = asMap(item);
          final name = asStr(m['name']);
          if (name.isNotEmpty) tc[name] = asInt(m['count']);
        }
      }
      final tree = readTopicTree(r['topic_tree']);
      final keys = savedTopicKeys(f.topics, tree);
      if (keys.isNotEmpty) f.topics = {for (final t in f.topics) keys[t] ?? t};
      final labels = topicTreeLabels(tree);
      for (final t in f.topics) {
        final name = labels[t];
        if (name != null) f.topicNames[t] = name;
      }
      if (keys.isNotEmpty) {
        _saveFilters();
        _schedulePreview();
      }
      setState(() {
        topicTree = tree;
        previewTotal = asInt(excludeCurrent ? r['new_matching'] : null, asInt(r['matched_count'], asInt(r['total_matching'])));
        previewTopicCounts = tc;
      });
    } catch (_) {
      // the number shown belongs to the filters before
      if (mounted && myGen == _previewGen) setState(() => previewTotal = null);
    }
  }

  Future<void> _fill() async {
    final s = context.read<AppState>();
    setState(() => filling = true);
    try {
      final r = asMap(await s.api.post('/api/packs/autofill', _autofillBody(s)));
      final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      if (!mounted) return;
      if (qs.isEmpty) {
        toast(context, asBool(r['all_already_in_pack']) ? 'All of these are in your pack already.' : 'No questions match. Clear some filters.');
      } else {
        _addToPack(s, qs);
      }
    } on ApiException catch (e) {
      if (e.offline) {
        if (f.sort == 'random') f.setSort('random'); // other questions than last time
        final local = await f.queryOffline(
          s.store,
          page: 1,
          pageSize: 2000,
          mySubjects: s.user?.subjects ?? const [],
        );
        final pool = asList(local['questions']).map((x) => Question(asMap(x))).toList();
        final picked = <Question>[];
        final cap = fillAll ? 2000 : count.clamp(1, 50);
        for (final q in pool) {
          if (excludeCurrent && s.inPack(q.id)) continue;
          picked.add(q);
          if (picked.length >= cap) break;
        }
        if (mounted) {
          if (picked.isEmpty) {
            toast(context, 'No downloaded questions match. Check Offline downloads in Settings.');
          } else {
            _addToPack(s, picked);
          }
        }
      } else if (mounted) {
        toast(context, e.message);
      }
    } finally {
      if (mounted) setState(() => filling = false);
    }
  }

  /// Like the website: what is found goes behind what is there, each question once. "Clear" empties the pack.
  void _addToPack(AppState s, List<Question> found) {
    final fresh = found.where((q) => !s.inPack(q.id)).toList();
    if (fresh.isEmpty) {
      toast(context, 'All of these are in your pack already.');
    } else {
      s.setPack([...s.packItems, ...fresh]);
      toast(context, 'Added ${fresh.length} question${fresh.length == 1 ? '' : 's'}');
    }
    _goStep(2);
  }

  String _packSubject(List<Question> items) {
    final all = {for (final q in items) canonicalSubjectName(q.subject)}..remove('');
    return all.length == 1 ? items.first.subject : 'IB Diploma';
  }

  Map<String, dynamic> _meta() => {
        'pack_title': _title.text.trim().isEmpty ? 'IB Practice Pack' : _title.text.trim(),
        'pack_subtitle': _subtitle.text.trim(),
        'subject_header': _packSubject(context.read<AppState>().packItems),
        'student_name': _student.text.trim(),
        'theme': palette,
        'dot_style': dotStyle,
        'include_working_space': workingSpace,
        'link_continuation_pages': links,
        'sort_by_topic': true,
      };

  Future<void> _buildPdf() async {
    final s = context.read<AppState>();
    if (s.packItems.isEmpty || building) return;
    final n = s.packItems.length;
    if (n > 120) {
      // As on the website
      final go = await ppAsk(context,
          title: '$n questions in one PDF?', text: 'That takes a while and a lot of memory on a phone. Smaller packs are safer.', yes: 'Build it');
      if (!go || !mounted) return;
    }
    setState(() {
      building = true;
      buildProgress = 0.02;
      buildStage = 'Starting on-device build…';
    });
    s.setPdfBuilding(true);
    var missing = const <int>[];
    try {
      final savedPdf = await PackPdfEngine.buildAndSave(
        api: s.api,
        store: s.store,
        questionIds: s.packItems.map((q) => q.id).toList(),
        meta: _meta(),
        fallbackQuestions: s.packItems.map((q) => q.raw).toList(),
        onMissing: (qs) => missing = qs,
        onProgress: (p, st) {
          if (!mounted) return;
          setState(() {
            buildProgress = p;
            buildStage = st;
          });
        },
      );
      await s.refreshLocalPdfs();
      s.setOnboarding({'pack': true});
      if (!mounted) return;
      if (missing.isEmpty) {
        toast(context, 'Built "${savedPdf.title}" on-device');
      } else {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: PPColors.of(ctx).bg,
            surfaceTintColor: Colors.transparent,
            title: const Text('Pictures are missing'),
            content: Text('Question ${missing.join(', ')} ${missing.length == 1 ? 'has' : 'have'} a picture that did not load. '
                'Do not hand this pack out. Build it again with a good connection.'),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Open the PDF'))],
          ),
        );
        if (!mounted) return;
      }
      await _openLocalPdf(savedPdf);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'PDF build failed: $e');
    } finally {
      s.setPdfBuilding(false);
      if (mounted) {
        setState(() {
          building = false;
          buildStage = '';
        });
      }
    }
  }

  Future<void> _openLocalPdf(LocalPackPdf pdf) async {
    try {
      final res = await OpenFilex.open(pdf.filePath, type: 'application/pdf');
      if (res.type != ResultType.done && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => LocalPdfViewerScreen(title: pdf.title, path: pdf.filePath)),
        );
      }
    } catch (_) {
      if (mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => LocalPdfViewerScreen(title: pdf.title, path: pdf.filePath)),
        );
      }
    }
  }

  Future<void> _deleteLocalPdf(LocalPackPdf pdf) async {
    final s = context.read<AppState>();
    await s.store.deleteLocalPdf(pdf.id);
    await s.refreshLocalPdfs();
    if (mounted) setState(() {});
  }

  Future<void> _savePack() async {
    final s = context.read<AppState>();
    final name = _title.text.trim().isEmpty ? 'Practice pack' : _title.text.trim();
    final sentIds = s.packIds;
    try {
      final r = asMap(await s.write(() => s.api.post('/api/packs/save', {
            'name': name,
            'question_ids': s.packItems.map((q) => q.id).toList(),
            'meta': _meta(),
          })));
      s.savedPackIds = sentIds;
      if (mounted) {
        setState(() => saved = asList(r['packs']).map((e) => Pack(asMap(e))).toList());
        s.setOnboarding({'pack': true});
        toast(context, 'Saved "$name"');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  @visibleForTesting
  Future<void> saveForTest() => _savePack();

  Future<void> _openSaved(Pack p) async {
    final s = context.read<AppState>();
    if (s.packUnsaved) {
      final n = s.packItems.length;
      final ok = await ppAsk(context, title: 'Replace your current pack?', text: 'Its $n question${n == 1 ? ' is' : 's are'} not saved.', yes: 'Replace pack');
      if (!ok) return;
    }
    try {
      final r = asMap(await s.api.get('/api/packs/${p.id}'));
      final qs = asList(r['questions']).map((e) => Question(asMap(e))).toList();
      final meta = asMap(r['meta'] ?? r['pack'] ?? r); // the server sends the pack itself
      s.setPack(qs);
      s.savedPackIds = s.packIds;
      if (!mounted) return;
      setState(() {
        _title.text = asStr(meta['pack_title'], p.name);
        if (asStr(meta['pack_subtitle']).isNotEmpty) _subtitle.text = asStr(meta['pack_subtitle']);
        _student.text = asStr(meta['student_name'], p.studentName);
        palette = pdfPaletteById(asStr(meta['theme'], p.theme)).id;
        final ds = asStr(meta['dot_style'], p.dotStyle);
        dotStyle = const {'lined': 'lined_7mm', 'lined_7mm': 'lined_7mm', 'squared': 'squared_5mm', 'squared_5mm': 'squared_5mm', 'blank': 'blank'}[ds] ?? 'grid_5mm';
        if (meta['include_working_space'] != null) workingSpace = asBool(meta['include_working_space']);
        if (meta['link_continuation_pages'] != null) links = asBool(meta['link_continuation_pages']);
        _prevStep = step;
        step = 2;
      });
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  void _clearPack(AppState s) {
    final had = [...s.packItems];
    final owner = s.user?.id;
    s.setPack([]);
    toastUndo(context, 'Pack cleared', () {
      // what was added meanwhile stays, after the ones that come back
      if (s.user?.id == owner) s.setPack([...had, ...s.packItems.where((q) => !had.any((h) => h.id == q.id))]);
    });
  }

  Future<void> _deleteSaved(Pack p) async {
    final s = context.read<AppState>();
    final ok = await ppAsk(context, title: 'Delete ${p.name}?', text: 'The questions stay in the bank.', yes: 'Delete pack', danger: true);
    if (!ok) return;
    try {
      final r = asMap(await s.api.delete('/api/packs/${p.id}'));
      if (mounted) setState(() => saved = asList(r['packs']).map((e) => Pack(asMap(e))).toList());
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    final s = context.watch<AppState>();
    final nav = context.watch<NavController>();
    if (nav.index == 1 && nav.practiceTab == 2 && nav.visit != _seenVisit) {
      final first = _seenVisit == -1;
      _seenVisit = nav.visit;
      final requested = nav.packStep;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        nav.packStep = 0;
        if (first) _loadBasics();
        if (mounted && requested > 0) _goStep(requested);
      });
    }
    final wide = MediaQuery.of(context).size.width >= 700;
    final hp = wide ? 40.0 : 20.0;

    String ctaLabel;
    VoidCallback? cta;
    var busy = false;
    if (step == 1) {
      ctaLabel = s.packItems.isEmpty
          ? 'Pack is empty'
          : 'Review ${s.packItems.length} question${s.packItems.length == 1 ? '' : 's'}';
      cta = s.packItems.isEmpty ? null : () => _goStep(2);
    } else if (step == 2) {
      ctaLabel = 'Make the PDF';
      cta = s.packItems.isEmpty ? null : () => _goStep(3);
    } else {
      ctaLabel = building ? 'Building… ${(buildProgress * 100).round()}%' : 'Build PDF on device';
      busy = building;
      cta = s.packItems.isEmpty ? null : _buildPdf;
    }

    return Column(key: AppTourTargets.packsBuilder, children: [
      Expanded(
        child: ListView(
          padding: EdgeInsets.fromLTRB(hp, 16, hp, 28 + MediaQuery.paddingOf(context).bottom),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _steps(context, c, s),
                  const SizedBox(height: 18),
                  if (s.classInfo.teaches && s.packItems.isNotEmpty) ...[
                    Align(alignment: Alignment.centerLeft, child: PPButton('Set as homework', height: 40, onPressed: () => openClass(context, setHomework: true))),
                    const SizedBox(height: 14),
                  ],
                  // Steps slide in from the direction of travel.
                  AnimatedSwitcher(
                    duration: PPMotion.of(context, PPMotion.medium),
                    switchInCurve: PPMotion.easeOut,
                    switchOutCurve: PPMotion.easeOut,
                    transitionBuilder: (child, anim) {
                      final forward = step >= _prevStep;
                      final isIn = child.key == ValueKey(step);
                      final dx = (isIn ? 1 : -1) * (forward ? 1 : -1) * 0.12;
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(anim), child: child),
                      );
                    },
                    layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, if (current != null) current]),
                    child: Column(
                      key: ValueKey(step),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (step == 1) ..._step1(context, c, s),
                        if (step == 2) ..._step2(context, c, s),
                        if (step == 3) ..._step3(context, c, s),
                      ],
                    ),
                  ),
                ]),
              ),
            ),
          ],
        ),
      ),
      ActionBar(border: true, children: [
        if (step > 1) ...[
          PPIconButton('chev-left', tooltip: 'Back a step', size: 44, onPressed: () => _goStep(step - 1)),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: PPButton(
            ctaLabel,
            kind: BtnKind.primary,
            expand: true,
            height: 44,
            busy: busy,
            onPressed: cta,
          ),
        ),
      ]),
    ]);
  }

  void _goStep(int to) {
    if (to == step) return;
    setState(() {
      _prevStep = step;
      step = to;
    });
  }

  /// Route rail: three waypoints, a plane at the current step, and a
  /// "Ready to print" stamp once the pack has questions.
  Widget _steps(BuildContext context, PPColors c, AppState s) {
    final labels = ['Pick', 'Review ${s.packItems.length}', 'Print'];
    final codes = ['PCK', 'REV', 'PRT'];
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.2);
    final railH = 34.0 + 30.0 * scale;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          if (w < 48) return const SizedBox.shrink();
          final slotW = w / 3;
          double xOf(int i) => slotW * (i + 0.5);
          return SizedBox(
            height: railH,
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned(
                left: slotW / 2,
                right: slotW / 2,
                top: 15,
                child: CustomPaint(size: const Size(double.infinity, 2), painter: _RailPainter(c.line2, c.ink, (step - 1) / 2)),
              ),
              for (var i = 0; i < 3; i++)
                Positioned(
                  left: slotW * i,
                  width: slotW,
                  top: 0,
                  child: Semantics(
                    button: true,
                    selected: step == i + 1,
                    label: 'Step ${i + 1}: ${labels[i]}',
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _goStep(i + 1),
                      child: SizedBox(
                        height: railH,
                        child: Column(children: [
                          const SizedBox(height: 10),
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: i + 1 <= step ? c.ink : c.paper,
                              border: Border.all(color: i + 1 <= step ? c.ink : c.line2, width: 2),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(codes[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.mono(context, size: 10, color: c.muted)),
                          Text(labels[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: PPType.body(context, size: 12, weight: step == i + 1 ? FontWeight.w600 : FontWeight.w400, color: i + 1 <= step ? c.ink : c.muted, height: 1.2)),
                        ]),
                      ),
                    ),
                  ),
                ),
              TweenAnimationBuilder<double>(
                tween: Tween(end: xOf(step - 1)),
                duration: PPMotion.of(context, PPMotion.hero),
                curve: PPMotion.easeInOut,
                // an ember marks the current step (the paper plane before the lanterns)
                builder: (_, x, __) => Positioned(
                  left: x - 8,
                  top: -6,
                  child: const IgnorePointer(child: RepaintBoundary(child: EmberDot(size: 16))),
                ),
              ),
            ]),
          );
        }),
      ),
      if (s.packItems.isNotEmpty) ...[
        const SizedBox(width: 10),
        Transform.rotate(
          angle: -0.12,
          child: Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(border: Border.all(color: c.accent, width: 1.6), borderRadius: BorderRadius.circular(5)),
            child: Text('READY TO\nPRINT', textAlign: TextAlign.center, style: PPType.mono(context, size: 10, weight: FontWeight.w700, color: c.accent)),
          ),
        ),
      ],
    ]);
  }

  Widget _label(BuildContext context, String t) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 8), child: MonoLabel(t));

  List<Widget> _step1(BuildContext context, PPColors c, AppState s) {
    final mine = (s.user?.subjects ?? []).map((e) => canonicalSubjectName(e.subject)).where((e) => e.isNotEmpty).toList();
    final subjOptions = dedupeCanonicalSubjects(subjects, preferred: mine);
    final activeSubjCanon = canonicalSubjectName(f.subject);
    final inlineSubjs = (mine.isNotEmpty ? mine.where(subjOptions.contains).toList() : subjOptions.take(5).toList());
    if (inlineSubjs.isEmpty) inlineSubjs.addAll(subjOptions.take(5));
    if (activeSubjCanon.isNotEmpty && !inlineSubjs.contains(activeSubjCanon)) {
      inlineSubjs.add(activeSubjCanon);
    }
    final hasOtherSubjs = subjOptions.length > inlineSubjs.length;
    final ready = s.localPdfs;
    final currentYear = DateTime.now().year;
    final levelSubjects = _levelSubjects;
    return [
      PPCard(
        radius: 20,
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Auto-Fill', style: PPType.display(context, size: 18, weight: FontWeight.w600))),
            if (previewTotal != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(99)),
                child: Text(
                  '$previewTotal match${previewTotal == 1 ? '' : 'es'}',
                  style: PPType.mono(context, size: 11, color: c.accent, weight: FontWeight.w600),
                ),
              ),
          ]),
          _label(context, 'Subject'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            PPChip('My subjects', selected: activeSubjCanon.isEmpty && f.myOnly, onTap: () {
              setState(() {
                f.myOnly = true;
                f.subject = '';
                f.topics.clear();
              });
              _saveFilters();
              _loadTopics();
            }),
            for (final sj in inlineSubjs)
              PPChip(shortSubject(sj), icon: subjectIconKey(sj), selected: activeSubjCanon == sj, onTap: () {
                setState(() {
                  f.subject = sj;
                  f.topics.clear();
                });
                _saveFilters();
                _loadTopics();
              }),
            if (hasOtherSubjs)
              PPChip('Other…', onTap: () async {
                final picked = await showSearchablePickerSheet(
                  context: context,
                  title: 'Subject',
                  searchHint: 'Search IB subjects…',
                  multiSelect: false,
                  allOptionLabel: 'My subjects',
                  initialSelected: activeSubjCanon.isEmpty ? {} : {activeSubjCanon},
                  options: [
                    for (final sj in subjOptions)
                      PPPickerOption(id: sj, label: shortSubject(sj), icon: subjectIconKey(sj)),
                  ],
                );
                if (picked != null && mounted) {
                  setState(() {
                    f.subject = picked.isEmpty ? '' : picked.first;
                    if (f.subject.isEmpty) f.myOnly = true;
                    f.topics.clear();
                  });
                  _saveFilters();
                  _loadTopics();
                }
              }),
          ]),
          if (topicTree.isNotEmpty || topicOptions.isNotEmpty || f.topics.isNotEmpty) ...[
            _label(context, 'Topics'),
            PPPickerField(
              label: f.topics.length == 1 ? f.topicLabel(f.topics.first) : '${f.topics.length} topics selected',
              placeholder: topicTree.isNotEmpty ? 'All topics · tap to choose' : 'All topics (${topicOptions.length}) · tap to choose',
              selectedCount: f.topics.length,
              onClear: f.topics.isEmpty
                  ? null
                  : () {
                      setState(() => f.topics.clear());
                      _saveFilters();
                      _schedulePreview();
                    },
              onTap: () async {
                final title = activeSubjCanon.isEmpty ? 'Topics' : '${shortSubject(activeSubjCanon)} topics';
                final picked = topicTree.isNotEmpty
                    ? await showTopicTreeSheet(context: context, title: title, tree: topicTree, initialSelected: f.topics)
                    : await showSearchablePickerSheet(
                        context: context,
                        title: title,
                        searchHint: 'Search topics…',
                        multiSelect: true,
                        initialSelected: f.topics,
                        options: [
                          for (final t in topicOptions)
                            PPPickerOption(id: t, label: t, count: previewTopicCounts[t]),
                        ],
                      );
                if (picked != null && mounted) {
                  setState(() {
                    f.topics
                      ..clear()
                      ..addAll(picked);
                  });
                  _saveFilters();
                  _schedulePreview();
                }
              },
            ),
            if (f.topics.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in f.topics)
                  PPChip(
                    '${previewTopicCounts.containsKey(t) ? '$t (${previewTopicCounts[t]})' : f.topicLabel(t)} ×',
                    selected: true,
                    onTap: () {
                      setState(() => f.topics.remove(t));
                      _saveFilters();
                      _schedulePreview();
                    },
                  ),
              ]),
            ],
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: PPButton(
              moreFilters ? 'Fewer options' : 'More options',
              kind: BtnKind.ghost,
              trailingIcon: moreFilters ? 'chev-down' : 'chev-right',
              onPressed: () => setState(() => moreFilters = !moreFilters),
            ),
          ),
          if (moreFilters) ...[
            _label(context, 'Level'),
            WideSegmented<String>(
              options: levelChoices(levelSubjects, f.subject),
              value: levelIn(levelSubjects, f.subject, f.level),
              onChanged: (v) {
                setState(() => f.level = v);
                _saveFilters();
                _schedulePreview();
              },
            ),
            _label(context, 'Paper'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final p in const [('', 'Any'), ('Paper 1', 'P1'), ('Paper 2', 'P2'), ('Paper 3', 'P3')])
                PPChip(p.$2, selected: p.$1.isEmpty ? f.paper.isEmpty : filterValues(f.paper).contains(p.$1), onTap: () {
                  setState(() => f.paper = p.$1.isEmpty ? '' : pickToggled('paper', f.paper, p.$1));
                  _saveFilters();
                  _schedulePreview();
                }),
            ]),
            if (anyRated || f.difficulty.isNotEmpty) ...[
              _label(context, 'Difficulty'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final d in difficultyChoices)
                  PPChip(d.$2, selected: d.$1.isEmpty ? f.difficulty.isEmpty : filterValues(f.difficulty).contains(d.$1), onTap: () {
                    setState(() => f.difficulty = d.$1.isEmpty ? '' : pickToggled('difficulty', f.difficulty, d.$1));
                    _saveFilters();
                    _schedulePreview();
                  }),
              ]),
            ],
            _label(context, 'Season'),
            SeasonChips(
              selected: f.seasons,
              onToggle: (v) {
                setState(() => f.toggleSeason(v));
                _saveFilters();
                _schedulePreview();
              },
            ),
            _label(context, 'Time zone'),
            ZoneChips(
              selected: f.zones,
              onToggle: (v) {
                setState(() => f.toggleZone(v));
                _saveFilters();
                _schedulePreview();
              },
            ),
            const SizedBox(height: 18),
            SpanSlider(
              title: 'Exam years',
              min: 1999,
              max: currentYear,
              from: f.years.isNotEmpty ? null : f.yearMin,
              to: f.years.isNotEmpty ? null : f.yearMax,
              onChanged: (a, b) {
                setState(() => f.setYearRange(a, b));
                _saveFilters();
                _schedulePreview();
              },
            ),
            YearPickerChips(
              minYear: 1999,
              maxYear: currentYear,
              selected: f.years,
              onToggle: (y) {
                setState(() => f.toggleYear(y));
                _saveFilters();
                _schedulePreview();
              },
            ),
            const SizedBox(height: 16),
            SpanSlider(
              title: 'Marks per question',
              unit: 'mark',
              min: 1,
              max: 25,
              from: f.marksMin,
              to: f.marksMax,
              onChanged: (a, b) {
                setState(() {
                  f.marksMin = a;
                  f.marksMax = b;
                });
                _saveFilters();
                _schedulePreview();
              },
            ),
            _label(context, 'Study status'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final st in const [('', 'Any'), ('unseen', 'Unseen'), ('mistakes', 'My mistakes'), ('correct', 'Mastered'), ('bookmarked', 'Saved')])
                PPChip(
                  st.$2,
                  selected: switch (st.$1) {
                    '' => f.statusValues.isEmpty && !f.saved,
                    'bookmarked' => f.saved,
                    _ => f.statusValues.contains(st.$1),
                  },
                  onTap: () {
                    setState(() => f.toggleStatus(st.$1));
                    _saveFilters();
                    _schedulePreview();
                  },
                ),
            ]),
            _label(context, 'Sort'),
            SortChips(
              selected: f.sort,
              onSelect: (so) {
                setState(() => f.setSort(so));
                _saveFilters();
                _schedulePreview();
              },
            ),
            const SizedBox(height: 8),
            SwitchRow('All available matching', value: fillAll, onChanged: (v) => setState(() => fillAll = v)),
            if (s.packItems.isNotEmpty)
              SwitchRow('Exclude questions already in pack', value: excludeCurrent, onChanged: (v) {
                setState(() => excludeCurrent = v);
                _schedulePreview();
              }),
            if (!_kept.isDefault || f.sort != 'random')
              Align(
                alignment: Alignment.centerLeft,
                child: PPButton('Reset filters', kind: BtnKind.ghost, onPressed: () {
                  _listSort = 'year_desc';
                  _listSeed = null;
                  setState(() => f
                    ..reset()
                    ..setSort('random'));
                  unawaited(BankFilters.clearForUser(s.user?.id));
                  _loadTopics();
                }),
              ),
          ],
          const SizedBox(height: 14),
          Row(children: [
            if (!fillAll) ...[
              Container(
                constraints: const BoxConstraints(minHeight: 40),
                decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(14)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    tooltip: 'Fewer questions',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 38, height: 38),
                    style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap, minimumSize: const Size(38, 38), padding: EdgeInsets.zero),
                    onPressed: count > 1 ? () => setState(() => count--) : null,
                    icon: Text('−', style: PPType.body(context, size: 20, height: 1, color: count > 1 ? c.ink : c.muted)),
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 28),
                    child: Text('$count', textAlign: TextAlign.center, style: PPType.body(context, size: 15, height: 1, weight: FontWeight.w600)),
                  ),
                  IconButton(
                    tooltip: 'More questions',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 38, height: 38),
                    style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap, minimumSize: const Size(38, 38), padding: EdgeInsets.zero),
                    onPressed: count < 40 ? () => setState(() => count++) : null,
                    icon: Text('+', style: PPType.body(context, size: 20, height: 1, color: count < 40 ? c.ink : c.muted)),
                  ),
                ]),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: PPButton(
                fillAll ? 'Fill with all matching' : 'Fill with $count',
                expand: true,
                height: 40,
                busy: filling,
                onPressed: _fill,
              ),
            ),
          ]),
        ]),
      ),
      const SizedBox(height: 22),
      const MonoLabel('Your PDFs on this device'),
      const SizedBox(height: 4),
      if (ready.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text('No PDFs yet.', style: PPType.body(context, size: 14, color: c.muted)),
        ),
      for (final pdf in ready) _pdfRow(context, c, pdf),
      if (saved.isNotEmpty) ...[
        const SizedBox(height: 22),
        const MonoLabel('Saved packs'),
        const SizedBox(height: 4),
        for (final p in saved)
          Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
            child: Row(children: [
              Expanded(
                child: InkWell(
                  onTap: () => _openSaved(p),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(children: [
                      PPIcon('pack', size: 22, color: c.ink),
                      const SizedBox(width: 12),
                      Expanded(child: Text(p.name, style: PPType.body(context, size: 15, height: 1.3))),
                      Text('${p.count} questions', style: PPType.body(context, size: 13, color: c.muted)),
                    ]),
                  ),
                ),
              ),
              IconButton(tooltip: 'Delete pack', onPressed: () => _deleteSaved(p), icon: PPIcon('trash', size: 17, color: c.muted)),
            ]),
          ),
      ],
    ];
  }

  Widget _pdfRow(BuildContext context, PPColors c, LocalPackPdf pdf) {
    final pal = pdfPaletteById(pdf.palette);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: pal.swatch,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.line2),
          ),
          alignment: Alignment.center,
          child: Text(
            'PDF',
            style: PPType.body(
              context,
              size: 10,
              weight: FontWeight.w700,
              color: pal.isDark ? Colors.white : const Color(0xFF1F1D1A),
              height: 1,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(pdf.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600, height: 1.3)),
            Text(
              '${pal.label} · ${pdf.questionCount} q · ${(pdf.sizeBytes / 1048576).toStringAsFixed(1)} MB',
              style: PPType.body(context, size: 13, color: c.accent, height: 1.3),
            ),
          ]),
        ),
        PPIconButton('download', tooltip: 'Open PDF', onPressed: () => _openLocalPdf(pdf)),
        IconButton(tooltip: 'Delete PDF', onPressed: () => _deleteLocalPdf(pdf), icon: PPIcon('trash', size: 17, color: c.muted)),
      ]),
    );
  }

  List<Widget> _step2(BuildContext context, PPColors c, AppState s) {
    final items = s.packItems;
    final marks = '${items.every((q) => q.marksVerified) ? '' : 'about '}${items.fold<int>(0, (a, q) => a + q.marks)}';
    return [
      HeadRow(Text('${items.length} questions · $marks marks', style: PPType.display(context, size: 18, weight: FontWeight.w600)), [
        if (items.isNotEmpty) PPButton('Clear pack', kind: BtnKind.ghost, color: c.bad, onPressed: () => _clearPack(s)),
      ]),
      if (items.isEmpty) ...[
        const SizedBox(height: 2),
        Text('Fill in step 1 or tap + on any question.', style: PPType.body(context, size: 13, color: c.muted)),
      ],
      const SizedBox(height: 12),
      if (items.isNotEmpty)
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (oldIndex, newIndex) {
            final list = List<Question>.from(items);
            final q = list.removeAt(oldIndex);
            list.insert(newIndex, q);
            s.setPack(list);
          },
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                key: ValueKey(items[i].id),
                padding: const EdgeInsets.only(bottom: 8),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
                  decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.line)),
                  child: Row(children: [
                    ReorderableDragStartListener(
                      index: i,
                      child: Padding(padding: const EdgeInsets.all(8), child: PPIcon('grip', size: 18, color: c.muted, stroke: 2.4)),
                    ),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        MonoLabel(items[i].sourceLine, size: 10),
                        Text(
                          items[i].shortTitle.isNotEmpty ? items[i].shortTitle : items[i].topic,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PPType.body(context, size: 14, height: 1.3),
                        ),
                      ]),
                    ),
                    IconButton(
                      tooltip: 'Remove from pack',
                      onPressed: () => s.removeFromPack(items[i].id),
                      icon: PPIcon('close', size: 17, color: c.muted),
                    ),
                  ]),
                ),
              ),
          ],
        ),
      if (items.isNotEmpty) ...[
        const SizedBox(height: 8),
        PPButton(
          'Practise these in the app',
          icon: 'bank',
          expand: true,
          height: 40,
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PracticeSession(
              title: _title.text.trim().isEmpty ? 'Practice pack' : _title.text.trim(),
              questions: List.of(items),
            ),
          )),
        ),
      ],
    ];
  }

  List<Widget> _step3(BuildContext context, PPColors c, AppState s) {
    final pal = pdfPaletteById(palette);
    final coverBg = Color.fromARGB(
      255,
      (pal.coverBg.red * 255).round(),
      (pal.coverBg.green * 255).round(),
      (pal.coverBg.blue * 255).round(),
    );
    final coverAccent = Color.fromARGB(
      255,
      (pal.coverAccent.red * 255).round(),
      (pal.coverAccent.green * 255).round(),
      (pal.coverAccent.blue * 255).round(),
    );

    return [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 118,
          height: 162,
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
          decoration: BoxDecoration(
            color: coverBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: c.line),
            boxShadow: [BoxShadow(color: c.line, offset: const Offset(4, 4))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Row(children: [
              Container(width: 24, height: 3, color: coverAccent),
              const Spacer(),
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: pal.swatch,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white54, width: 1),
                ),
              ),
            ]),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                _title.text.isEmpty ? 'Practice pack' : _title.text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: 'InterTight', fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white, height: 1.2),
              ),
              const SizedBox(height: 4),
              Text(
                '${s.packItems.length} q · ${pal.label}',
                style: TextStyle(fontFamily: 'JetBrainsMono', fontSize: 9, color: coverAccent),
              ),
              if (_student.text.trim().isNotEmpty)
                Text(
                  _student.text.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'Inter', fontSize: 9, color: Color(0xFFB5B9C4)),
                ),
            ]),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _title, decoration: ppInput(context, label: 'Title'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 10),
            PPButton(
              'Customize cover & paper',
              trailingIcon: coverOptions ? 'chev-down' : 'chev-right',
              expand: true,
              onPressed: () => setState(() => coverOptions = !coverOptions),
            ),
          ]),
        ),
      ]),
      if (coverOptions) ...[
        const SizedBox(height: 14),
        PPCard(
          radius: 16,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _subtitle, decoration: ppInput(context, label: 'Subtitle')),
            const SizedBox(height: 10),
            TextField(controller: _student, decoration: ppInput(context, label: 'Student name (optional)'), onChanged: (_) => setState(() {})),
            _label(context, 'PDF Paper Palette'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final p in kPdfPalettes)
                  Semantics(
                    button: true,
                    selected: palette == p.id,
                    child: Material(
                      color: palette == p.id ? c.primary : Colors.transparent,
                      shape: StadiumBorder(side: BorderSide(color: palette == p.id ? c.primary : c.line2)),
                      child: InkWell(
                        customBorder: const StadiumBorder(),
                        onTap: () => setState(() => palette = p.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Container(
                              width: 15,
                              height: 15,
                              decoration: BoxDecoration(
                                color: p.swatch,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: palette == p.id ? c.onPrimary.withValues(alpha: 0.7) : c.line2,
                                  width: 1.2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              p.label,
                              style: PPType.body(
                                context,
                                size: 13,
                                weight: palette == p.id ? FontWeight.w600 : FontWeight.w500,
                                color: palette == p.id ? c.onPrimary : c.ink,
                                height: 1.1,
                              ),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            _label(context, 'Paper grid'),
            WideSegmented<String>(
              options: const [('grid_5mm', 'Dotted'), ('squared_5mm', 'Squared'), ('lined_7mm', 'Lined'), ('blank', 'Blank')],
              value: dotStyle,
              onChanged: (v) => setState(() => dotStyle = v),
            ),
            const SizedBox(height: 10),
            SwitchRow('Extra working space', value: workingSpace, onChanged: (v) => setState(() => workingSpace = v)),
            SwitchRow('Markscheme links', value: links, onChanged: (v) => setState(() => links = v)),
          ]),
        ),
      ],
      const SizedBox(height: 14),
      if (building) ...[
        AccentBar(buildProgress),
        const SizedBox(height: 6),
        Text(buildStage, style: PPType.body(context, size: 13, color: c.accent)),
        const SizedBox(height: 12),
      ],
      PPButton('Save pack', expand: true, height: 40, onPressed: s.packItems.isEmpty ? null : _savePack),
    ];
  }
}

/// Built-in crisp pinch-zoom PDF viewer fallback so generated Practice Pack PDFs
/// ALWAYS open smoothly even on devices without a third-party PDF viewer app.
class LocalPdfViewerScreen extends StatefulWidget {
  final String title;
  final String path;
  const LocalPdfViewerScreen({super.key, required this.title, required this.path});

  @override
  State<LocalPdfViewerScreen> createState() => _LocalPdfViewerScreenState();
}

class _LocalPdfViewerScreenState extends State<LocalPdfViewerScreen> {
  PdfControllerPinch? _controller;
  String? _err;
  int _page = 1;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    try {
      _controller = PdfControllerPinch(
        document: PdfDocument.openFile(widget.path),
      );
    } catch (e) {
      _err = 'Couldn\'t open PDF: $e';
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = PPColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
            child: Row(children: [
              IconButton(tooltip: 'Back', onPressed: () => Navigator.pop(context), icon: PPIcon('arrow-left', size: 22, color: c.ink)),
              Expanded(
                child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PPType.body(context, size: 15, weight: FontWeight.w600)),
              ),
              if (_total > 0) MonoLabel('$_page / $_total'),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Open externally',
                onPressed: () => OpenFilex.open(widget.path, type: 'application/pdf'),
                icon: Icon(Icons.open_in_new_rounded, size: 20, color: c.ink),
              ),
            ]),
          ),
          Divider(height: 1, color: c.line),
          Expanded(
            child: _err != null
                ? MessageView(title: 'Couldn\'t open PDF', body: _err)
                : PdfViewPinch(
                    controller: _controller!,
                    onDocumentLoaded: (d) {
                      if (mounted) setState(() => _total = d.pagesCount);
                    },
                    onPageChanged: (p) {
                      if (mounted) setState(() => _page = p);
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}

class _RailPainter extends CustomPainter {
  final Color line;
  final Color done;
  final double t;
  _RailPainter(this.line, this.done, this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = line
      ..strokeWidth = 1.6;
    for (var x = 0.0; x < size.width; x += 9) {
      canvas.drawLine(Offset(x, 1), Offset(x + 5 > size.width ? size.width : x + 5, 1), p);
    }
    canvas.drawLine(const Offset(0, 1), Offset(size.width * t, 1), Paint()
      ..color = done
      ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_RailPainter old) => old.t != t || old.line != line || old.done != done;
}

