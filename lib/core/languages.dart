import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// A language course the student takes: ui_prefs.lang_courses, the same list the website keeps.
@immutable
class LangCourse {
  final String course; // lit, langlit, b or abinitio
  final String language;
  final String level;
  const LangCourse(this.course, this.language, this.level);

  static const kinds = [
    ('lit', 'Group 1 · A: Literature'),
    ('langlit', 'Group 1 · A: Language and literature'),
    ('b', 'Group 2 · Language B'),
    ('abinitio', 'Group 2 · ab initio'),
  ];

  bool get isA => course == 'lit' || course == 'langlit';

  /// The website's course id, used in the names of the saved documents.
  String get id => '$course-$slug';
  String get slug => language.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
  String get short => isA ? 'A' : (course == 'b' ? 'B' : 'ab initio');
  String get name => switch (course) {
        'lit' => '$language A: Literature',
        'langlit' => '$language A: Language and literature',
        'b' => '$language B',
        _ => '$language ab initio',
      };
  String get kicker => '${isA ? 'Group 1 · Language A' : (course == 'abinitio' ? 'Group 2 · ab initio' : 'Group 2 · Language B')} · $level';
  Map<String, dynamic> toJson() => {'course': course, 'language': language, 'level': level};

  static List<LangCourse> list(User? user) => [
        for (final e in asList(user?.uiPrefs['lang_courses']).map(asMap))
          if (asStr(e['course']).isNotEmpty && asStr(e['language']).isNotEmpty) LangCourse(asStr(e['course']), asStr(e['language']), asStr(e['level'], 'SL')),
      ];

  @override
  bool operator ==(Object other) => other is LangCourse && other.course == course && other.language == language && other.level == level;
  @override
  int get hashCode => Object.hash(course, language, level);
}

/// A word or phrase with its Leitner box (0 = never reviewed) and when it is due, in milliseconds.
class LangWord {
  final String id;
  final String theme;
  final String word;
  final String meaning;
  final int box;
  final num due;
  final bool builtIn;
  const LangWord(this.id, this.theme, this.word, this.meaning, {this.box = 0, this.due = 0, this.builtIn = true});
}

/// A complete text with its notes, questions and model answers: the website's lang_texts/<language>.json.
@immutable
class FullText {
  final Map<String, dynamic> raw;
  final int words;
  FullText(this.raw) : words = asList(raw['paras']).fold(0, (n, p) => n + '$p'.trim().split(RegExp(r'\s+')).length);

  String get id => asStr(raw['id']);
  String get title => asStr(raw['title']);
  String get author => asStr(raw['author']);
  String get form => asStr(raw['form']);
  String get kind => asStr(raw['kind']);
  bool get poem => asBool(raw['poem']);
  List<String> get paras => [for (final p in asList(raw['paras'])) '$p'];
  List<String> get about => [for (final p in asList(raw['about'])) '$p'];
  List<String> get talk => [for (final p in asList(raw['talk'])) '$p'];
  List<Map<String, dynamic>> get questions => asList(raw['qs']).map(asMap).toList();
  List<({int para, String quote, String kind, String name, String text})> get notes => [
        for (final n in asList(raw['notes']).map(asMap)) (para: asInt(n['p']), quote: asStr(n['q']), kind: asStr(n['k']), name: asStr(n['n']), text: asStr(n['x'])),
      ];
  List<({String question, String thesis, List<String> points, String model, int? from, int? to})> get guides => [
        for (final g in asList(raw['guides']).map(asMap))
          (
            question: asStr(g['q']),
            thesis: asStr(g['thesis']),
            points: [for (final p in asList(g['points'])) '$p'],
            model: asStr(g['model']),
            from: g['from'] == null ? null : asInt(g['from']),
            to: g['to'] == null ? null : asInt(g['to']),
          ),
      ];

  /// structure, themes or words: what it is, and what about it.
  List<(String, String)> pairs(String key) => [for (final p in asList(raw[key])) ('${p[0]}', '${p[1]}')];

  /// Who wrote it and when, over the text.
  String get by => [author, asStr(raw['years'])].where((x) => x.isNotEmpty).join(', ');
  String get formYear => [form, asStr(raw['year'])].where((x) => x.isNotEmpty).join(', ');
  String get source => 'Public domain. Text from ${asStr(raw['src'])}.';

  /// How many lines of a poem come before paragraph [n].
  int linesBefore(int n) => paras.take(n).fold(0, (sum, p) => sum + '\n'.allMatches(p).length + 1);

  /// The part of the text a question is about.
  String where(int? from, int? to) {
    if (from == null && to == null) return 'Whole text';
    final a = from ?? 0, b = to ?? paras.length - 1;
    return poem ? 'Lines ${linesBefore(a) + 1}–${linesBefore(b + 1)}' : 'Paragraphs ${a + 1}–${b + 1}';
  }
}

/// Course facts and practice material, the website's own (languages.js, exported to assets/languages.json).
class LangData {
  LangData._(this._raw, this._full);
  final Map<String, dynamic> _raw;
  final Map<String, List<FullText>> _full; // by the language's slug

  static LangData? _loaded;
  static LangData? get loaded => _loaded;
  static Future<LangData> load() async {
    if (_loaded != null) return _loaded!;
    final raw = asMap(jsonDecode(await rootBundle.loadString('assets/languages.json')));
    final full = <String, List<FullText>>{};
    for (final lang in const ['turkish', 'english']) {
      try {
        final texts = asList(asMap(jsonDecode(await rootBundle.loadString('assets/lang_texts/$lang.json')))['texts']);
        full[lang] = [for (final t in texts) FullText(asMap(t))];
      } catch (_) {
        // The rest of the page works without the full texts.
      }
    }
    return _loaded ??= LangData._(raw, full);
  }

  List<String> get names => [for (final l in asList(_raw['langs']).map(asMap)) asStr(l['name'])];
  Map<String, dynamic> _info(String language) => asList(_raw['langs']).map(asMap).firstWhere((l) => asStr(l['name']) == language, orElse: () => {});
  String code(String language) => asStr(_info(language)['code'], 'en');
  Color _colour(String language, String key, int or) => Color(0xFF000000 | (int.tryParse(asStr(_info(language)[key]).replaceFirst('#', ''), radix: 16) ?? or));

  /// The language's colour, and the deep end of it: its book's cover.
  Color tone(String language) => _colour(language, 'tone', 0x3B63E0);
  Color deep(String language) => _colour(language, 'deep', 0x1E3A9E);
  String hello(String language) => asStr(_info(language)['hi'], 'Hello');

  List<(String, String)> get themes => [for (final p in asList(_raw['themes'])) ('${p[0]}', '${p[1]}')];
  String theme(String k) => k == 'terms' ? 'Literary terms' : (themes.where((t) => t.$1 == k).firstOrNull?.$2 ?? '');
  List<Map<String, dynamic>> get types => asList(_raw['types']).map(asMap).toList();
  Map<String, dynamic> type(String k) => types.firstWhere((t) => asStr(t['key']) == k, orElse: () => {});

  List<Map<String, dynamic>> _of(String key, LangCourse c) => asList(asMap(_raw[key])[c.slug]).map(asMap).toList();
  List<Map<String, dynamic>> prompts(LangCourse c) => _of('prompts', c);

  /// Full texts for a course: the kind its Paper 1 uses first, then the rest. ab initio has none.
  List<FullText> fullTexts(LangCourse c) {
    if (c.course == 'abinitio') return const [];
    final all = _full[c.slug] ?? const <FullText>[];
    if (!c.isA) return all;
    final first = c.course == 'lit' ? 'literary' : 'non-literary';
    return [...all.where((t) => t.kind == first), ...all.where((t) => t.kind != first)];
  }

  /// Paper 2 questions: (theme, the question).
  List<(String, String)> questions(LangCourse c) => [for (final q in asList(asMap(_raw['questions'])[c.slug])) ('${q[1]}', '${q[2]}')];

  int weight(LangCourse c, String part) {
    final w = asMap(_raw['weight']);
    return asInt((c.isA ? asMap(asMap(w['A'])[c.level]) : asMap(w['B']))[part]);
  }

  List<({String title, int start, String hint})> oralPlan(LangCourse c) {
    final k = c.isA ? 'A' : (c.course == 'abinitio' ? 'ab' : (c.level == 'HL' ? 'lit' : 'stim'));
    return [for (final p in asList(asMap(_raw['oralPlan'])[k])) (title: '${p[0]}', start: asInt(p[1]), hint: '${p[2]}')];
  }

  List<String> oralQuestions(LangCourse c) {
    final k = c.isA ? 'A' : 'B';
    final all = asMap(_raw['oralQuestions']);
    final own = asList(asMap(all[c.slug])[k]);
    return [for (final q in own.isEmpty ? asList(asMap(all['english'])[k]) : own) '$q'];
  }

  List<({String key, String name, int marks, String note})> oralCriteria(LangCourse c) =>
      [for (final k in asList(asMap(_raw['oralCrit'])[c.isA ? 'A' : 'B'])) (key: '${k[0]}', name: '${k[1]}', marks: asInt(k[2]), note: '${k[3]}')];

  /// The course's own list: literary terms for Language A, phrases by theme for Language B.
  List<LangWord> builtIns(LangCourse c) {
    if (c.isA) {
      return [for (final (i, p) in asList(asMap(_raw['terms'])[c.slug]).indexed) LangWord('tm-${c.slug}-$i', 'terms', '${p[0]}', '${p[1]}')];
    }
    final mine = asMap(asMap(_raw['phrases'])[c.slug]);
    return [
      for (final th in themes)
        for (final (i, p) in asList(mine[th.$1]).indexed) LangWord('ph-${c.slug}-${th.$1}-$i', th.$1, '${p[0]}', '${p[1]}'),
    ];
  }
}

/// A course's saved work: works, word boxes, reading scores and the oral plan. The same versioned document the website
/// edits (`/api/languages/doc/<course>:core`): a clash is merged item by item, the newer edit of each item wins, and
/// what could not be sent waits on this device.
class LangStore extends ChangeNotifier {
  LangStore(this._api, this._data);
  final Api _api;
  final LangData _data;

  Map<String, dynamic> core = empty();
  List<Map<String, dynamic>> pieces = [];
  String status = '';
  bool loaded = false;

  /// The saved work could not be read and there is no copy here. Editing now would later replace it, so the page
  /// asks to try again instead.
  bool failed = false;

  LangCourse? _course;
  int _user = 0;
  int _version = 0;
  bool _dirty = false;
  Future<void>? _saving;
  Timer? _timer;
  bool _disposed = false;

  String get _key => '${_course?.id ?? ''}:core';
  String get _slot => 'pp_lang_${_user}_$_key';
  static int now() => DateTime.now().millisecondsSinceEpoch;

  static Map<String, dynamic> empty() => {
        'v': 1,
        'works': <String, dynamic>{},
        'vocab': <String, dynamic>{},
        'reads': <String, dynamic>{},
        'oral': <String, dynamic>{'u': 0, 'issue': '', 'lit': '', 'nonlit': '', 'outline': <dynamic>[], 'runs': <dynamic>[]},
      };

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(flush());
    super.dispose();
  }

  Future<void> open(LangCourse c, {required int user}) async {
    if (_course == c && _user == user && !failed) return;
    await flush();
    _course = c;
    _user = user;
    loaded = false;
    failed = false;
    _version = 0;
    _dirty = false;
    pieces = [];
    status = '';
    core = empty();
    notifyListeners();
    final waiting = await _readLocal();
    if (_course != c || _user != user) return;
    if (waiting != null) {
      core = _whole(waiting);
      _dirty = true;
    }
    try {
      final d = asMap(await _api.get('/api/languages/doc/$_key'));
      if (_course != c || _user != user) return;
      _version = asInt(d['version']);
      if (asBool(d['exists'])) {
        // Edits made while this was on its way are in [core] too.
        core = _dirty ? merge(core, asMap(d['doc'])) : _whole(asMap(d['doc']));
      }
    } catch (_) {
      if (_course != c || _user != user) return;
      status = 'Not connected';
      failed = waiting == null;
    }
    loaded = true;
    notifyListeners();
    if (failed) return;
    try {
      final l = asMap(await _api.get('/api/languages/docs', query: {'prefix': '${c.id}:w:'}));
      if (_course == c && _user == user) pieces = asList(l['docs']).map(asMap).toList();
      notifyListeners();
    } catch (_) {
      // The list of written pieces is extra here.
    }
    if (_dirty && _course == c && _user == user) await _save();
  }

  // ---------- Reading the document ----------

  Map<String, dynamic> get oral => asMap(core['oral']);
  Map<String, dynamic> read(String id) => asMap(asMap(core['reads'])[id]);
  List<Map<String, dynamic>> get works =>
      asMap(core['works']).values.map(asMap).where((w) => !asBool(w['x'])).toList()..sort((a, b) => asInt(a['c']).compareTo(asInt(b['c'])));

  List<LangWord> words(LangCourse c, {String? theme}) {
    final saved = asMap(core['vocab']);
    final out = <LangWord>[];
    final seen = <String>{};
    for (final w in _data.builtIns(c)) {
      seen.add(w.id);
      final v = asMap(saved[w.id]);
      if (asBool(v['x'])) continue;
      out.add(LangWord(w.id, w.theme, w.word, w.meaning, box: asInt(v['b']), due: asDoubleOrNull(v['due']) ?? 0));
    }
    if (!c.isA) {
      saved.forEach((id, any) {
        final v = asMap(any);
        if (seen.contains(id) || asBool(v['x']) || asBool(v['bi'])) return;
        out.add(LangWord(id, asStr(v['th']), asStr(v['w']), asStr(v['m']), box: math.max(1, asInt(v['b'])), due: asDoubleOrNull(v['due']) ?? 0, builtIn: false));
      });
    }
    return theme == null ? out : out.where((w) => w.theme == theme).toList();
  }

  /// Up to 20 that are due again, then up to 10 new ones.
  List<LangWord> review(LangCourse c, {String? theme}) {
    final all = words(c, theme: theme);
    final t = now();
    return [...(all.where((w) => w.box > 0 && w.due <= t).toList()..shuffle()).take(20), ...all.where((w) => w.box == 0).take(10)];
  }

  // ---------- Editing ----------

  void _edit(String map, String id, void Function(Map<String, dynamic> item) change) {
    final all = Map<String, dynamic>.of(asMap(core[map]));
    final item = Map<String, dynamic>.of(asMap(all[id]));
    change(item);
    item['u'] = now();
    all[id] = item;
    core = {...core, map: all};
    _touch();
  }

  void grade(LangWord w, {required bool known}) {
    const days = [0, 1, 2, 4, 8, 16, 32];
    final box = known ? math.min(6, math.max(1, w.box) + 1) : 1;
    _edit('vocab', w.id, (v) {
      if (v['id'] == null) {
        v.addAll({'id': w.id, 'c': now(), 'th': w.theme, 'w': w.word, 'm': w.meaning, 'bi': w.builtIn ? 1 : 0});
      }
      v['b'] = box;
      v['due'] = now() + days[box] * 86400000;
    });
  }

  void addWord(String theme, String word, String meaning) {
    final id = now().toRadixString(36) + (1000 + math.Random().nextInt(98999)).toRadixString(36);
    _edit('vocab', id, (v) => v.addAll({'id': id, 'c': now(), 'th': theme, 'w': word, 'm': meaning, 'b': 1, 'due': 0}));
  }

  void saveRead(String id, int score, int top) {
    _edit('reads', id, (r) {
      r['id'] = id;
      r['score'] = math.max(score, asInt(r['score']));
      r['last'] = score;
      r['max'] = top;
      r['n'] = asInt(r['n']) + 1;
      r['at'] = now();
    });
  }

  /// [part]: what is dated, the field itself or one point of the outline (o0, o1, …). The website merges by these times.
  void setOral(String field, dynamic value, [String? part]) {
    final o = oral;
    core = {
      ...core,
      'oral': {
        ...o,
        field: value,
        't': {...asMap(o['t']), part ?? field: now()},
        if (o['t'] == null) 'tb': _u(o), // the time of everything written before there were such times
        'u': now(),
      },
    };
    _touch();
  }

  List<String> get outline => [for (final p in asList(oral['outline'])) asStr(p)];

  void setPoint(int i, String text) {
    final list = outline;
    while (list.length <= i) {
      list.add('');
    }
    list[i] = text;
    while (list.isNotEmpty && list.last.trim().isEmpty) {
      list.removeLast();
    }
    setOral('outline', list.take(10).toList(), 'o$i');
  }

  // ---------- Saving ----------

  void _touch() {
    _dirty = true;
    status = 'Saving…';
    unawaited(_writeLocal(_slot, core));
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 900), () => unawaited(_save()));
    notifyListeners();
  }

  Future<void> flush() async {
    _timer?.cancel();
    if (_saving != null) await _saving;
    if (_dirty) await _save();
  }

  Future<void> _save() async {
    if (_course == null) return;
    if (_saving != null) return _saving;
    final run = _saveLoop();
    _saving = run;
    try {
      await run;
    } finally {
      _saving = null;
    }
  }

  Future<void> _saveLoop() async {
    final mine = _key;
    final who = _user;
    final slot = _slot;
    final path = '/api/languages/doc/$mine';
    for (var attempt = 0; attempt < 4; attempt++) {
      final sent = core;
      _dirty = false;
      try {
        final r = asMap(await _api.put(path, {'doc': sent, 'expected_version': _version}));
        if (mine != _key || who != _user) return;
        _version = asInt(r['version'], _version + 1);
        if (_dirty) continue; // edited while it was on its way
        await (await SharedPreferences.getInstance()).remove(slot);
        status = 'Saved';
        notifyListeners();
        return;
      } on ApiException catch (e) {
        if (mine != _key || who != _user) return;
        _dirty = true;
        if (e.status != 409) {
          if (e.shouldQueue) {
            _timer?.cancel();
            _timer = Timer(const Duration(seconds: 20), () {
              if (_dirty && mine == _key && who == _user) unawaited(_save());
            });
          }
          break;
        }
        try {
          final d = asMap(await _api.get(path));
          if (mine != _key || who != _user) return;
          _version = asInt(d['version']);
          core = merge(core, asMap(d['doc']));
          await _writeLocal(slot, core);
          notifyListeners();
        } catch (_) {
          break;
        }
      } catch (_) {
        break;
      }
    }
    _dirty = true;
    status = 'Not saved yet: will retry';
    notifyListeners();
  }

  Future<Map<String, dynamic>?> _readLocal() async {
    final raw = (await SharedPreferences.getInstance()).getString(_slot);
    if (raw == null) return null;
    try {
      return asMap(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeLocal(String slot, Map<String, dynamic> doc) async {
    if (Api.tourSandboxActive) return;
    await (await SharedPreferences.getInstance()).setString(slot, jsonEncode(doc));
  }

  // ---------- Merging, the website's mergeCore ----------

  static Map<String, dynamic> _whole(Map<String, dynamic> d) => {...empty(), ...d};

  static num _u(dynamic item) => asDoubleOrNull(asMap(item)['u']) ?? 0;

  static Map<String, dynamic> _mergeItems(dynamic a, dynamic b) {
    final out = Map<String, dynamic>.of(asMap(a));
    asMap(b).forEach((id, item) {
      if (out[id] == null || _u(item) > _u(out[id])) out[id] = item;
    });
    return out;
  }

  /// The website's mergeOral: the newer of each field and of each point, so what two devices wrote stays.
  static Map<String, dynamic> _mergeOral(Map<String, dynamic> a, Map<String, dynamic> b) {
    num when(Map<String, dynamic> o, String name) {
      if (o['t'] == null) return _u(o);
      return asDoubleOrNull(asMap(o['t']).containsKey(name) ? asMap(o['t'])[name] : o['tb']) ?? 0;
    }

    Map<String, dynamic> newer(String name) => when(b, name) > when(a, name) ? b : a;
    final out = {...a, ...b};
    final t = <String, dynamic>{};
    for (final k in {...a.keys, ...b.keys}) {
      if (const {'u', 't', 'tb', 'outline', 'runs'}.contains(k)) continue;
      final o = newer(k);
      t[k] = when(o, k);
      if (o.containsKey(k)) {
        out[k] = o[k];
      } else {
        out.remove(k);
      }
    }
    final points = <String>[];
    for (var i = 0; i < 10; i++) {
      final o = newer('o$i');
      final list = asList(o['outline']);
      points.add(i < list.length ? asStr(list[i]) : '');
      t['o$i'] = when(o, 'o$i');
    }
    while (points.isNotEmpty && points.last.trim().isEmpty) {
      points.removeLast();
    }
    return {...out, 'outline': points, 't': t, 'tb': 0, 'u': math.max(_u(a), _u(b))};
  }

  @visibleForTesting
  static Map<String, dynamic> merge(Map<String, dynamic> a, Map<String, dynamic> b) {
    final works = _mergeItems(a['works'], b['works']);
    for (final id in works.keys.toList()) {
      works[id] = {
        ...asMap(works[id]),
        'quotes': _mergeItems(asMap(asMap(a['works'])[id])['quotes'], asMap(asMap(b['works'])[id])['quotes']),
      };
    }
    final runs = <num, dynamic>{};
    for (final r in [...asList(asMap(a['oral'])['runs']), ...asList(asMap(b['oral'])['runs'])]) {
      runs[asDoubleOrNull(asMap(r)['at']) ?? 0] = r;
    }
    final at = runs.keys.toList()..sort();
    return {
      ..._whole(b),
      'works': works,
      'vocab': _mergeItems(a['vocab'], b['vocab']),
      'reads': _mergeItems(a['reads'], b['reads']),
      'oral': {
        ..._mergeOral(asMap(a['oral']), asMap(b['oral'])),
        'runs': [for (final t in at.skip(math.max(0, at.length - 30))) runs[t]],
      },
    };
  }
}
