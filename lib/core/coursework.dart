import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/tokens.dart';
import 'api.dart';

/// IA & EE: examiner-annotated coursework samples, the same schema the website and iOS read
/// (`GET /api/coursework/samples` + bundled fallback `assets/coursework_samples.json`).
///
/// Mirrors iOS `API.swift:269` & `Coursework.swift:166`: live `/api/coursework/*` responses
/// are treated as secret and are kept in memory only — never logged or cached on disk.
class CWCriterion {
  final String k;
  final String name;
  final int max;
  final int colour;
  final String hint;

  const CWCriterion({
    required this.k,
    required this.name,
    required this.max,
    required this.colour,
    required this.hint,
  });
}

class CWScheme {
  final String label;
  final int max;
  final List<CWCriterion> criteria;

  const CWScheme({required this.label, required this.max, required this.criteria});
}

class CWNote {
  final int n;
  final String crit;
  final bool lost;
  final String title;
  final String text;
  final String src;

  const CWNote({
    required this.n,
    required this.crit,
    required this.lost,
    required this.title,
    required this.text,
    required this.src,
  });
}

class CWSection {
  final String heading;
  final List<String> paragraphs;

  const CWSection({required this.heading, required this.paragraphs});
}

class CWSample {
  final String id;
  final String kind;
  final String subject;
  final String scheme;
  final String session;
  final String grade;
  final int words;
  final bool isLearnFrom;
  final bool official;
  final String syllabus;
  final String title;
  final String lede;
  final Map<String, int> scores;
  final String summary;

  /// Sections: a heading, then paragraphs that may hold `[[n|highlighted text]]`.
  final List<CWSection> body;
  final List<CWNote> notes;

  const CWSample({
    required this.id,
    required this.kind,
    required this.subject,
    required this.scheme,
    required this.session,
    required this.grade,
    required this.words,
    required this.isLearnFrom,
    required this.official,
    required this.syllabus,
    required this.title,
    required this.lede,
    required this.scores,
    required this.summary,
    required this.body,
    required this.notes,
  });

  factory CWSample.fromJson(Map<String, dynamic> j) {
    final rawKind = asStr(j['kind']).toUpperCase();
    final kind = (rawKind == 'EE' || rawKind == 'TOK') ? rawKind : 'IA';
    final sc = <String, int>{};
    asMap(j['scores']).forEach((k, v) => sc[k] = asInt(v));
    final sections = <CWSection>[];
    for (final raw in asList(j['body'])) {
      final parts = asList(raw).map((e) => asStr(e)).toList();
      if (parts.isNotEmpty) {
        sections.add(CWSection(heading: parts.first, paragraphs: parts.sublist(1)));
      }
    }
    final notes = asList(j['notes']).map((raw) {
      final n = asMap(raw);
      return CWNote(
        n: asInt(n['n']),
        crit: asStr(n['crit']),
        lost: asStr(n['impact']) == '-',
        title: asStr(n['title']),
        text: asStr(n['text']),
        src: asStr(n['src']),
      );
    }).toList();

    return CWSample(
      id: asStr(j['id']),
      kind: kind,
      subject: asStr(j['subject']),
      scheme: asStr(j['scheme']),
      session: asStr(j['session']),
      grade: asStr(j['grade']),
      words: asInt(j['words']),
      isLearnFrom: asStr(j['tag']) == 'learn',
      official: asBool(j['official']),
      syllabus: asStr(j['syllabus']),
      title: asStr(j['title']),
      lede: asStr(j['lede']),
      scores: sc,
      summary: asStr(j['summary']),
      body: sections,
      notes: notes,
    );
  }

  int get total => scores.values.fold(0, (a, b) => a + b);

  String get kindLabel {
    switch (kind) {
      case 'EE':
        return 'Extended essay';
      case 'TOK':
        return 'Theory of Knowledge';
      default:
        return 'Internal assessment';
    }
  }

  /// Grade bands used by the grade filter, as on the website and iOS.
  String get gradeBand {
    if (grade.isEmpty) return '';
    if (kind == 'EE' || kind == 'TOK') {
      return (grade == 'D' || grade == 'E') ? 'DE' : grade;
    }
    return (int.tryParse(grade) ?? 0) <= 4 ? 'low' : grade;
  }
}

class CWData {
  final bool placeholder;
  final String notice;
  final Map<String, CWScheme> schemes;
  final List<CWSample> samples;

  const CWData({
    required this.placeholder,
    required this.notice,
    required this.schemes,
    required this.samples,
  });

  static CWData? tryParse(Map<String, dynamic> j) {
    final list = asList(j['samples']).map((e) => CWSample.fromJson(asMap(e))).where((s) => s.id.isNotEmpty).toList();
    final out = <String, CWScheme>{};
    asMap(j['schemes']).forEach((key, value) {
      final s = asMap(value);
      out[key] = CWScheme(
        label: asStr(s['label']),
        max: asInt(s['max']),
        criteria: asList(s['criteria']).map((raw) {
          final c = asMap(raw);
          return CWCriterion(
            k: asStr(c['k']),
            name: asStr(c['name']),
            max: asInt(c['max']),
            colour: asInt(c['c'], 1),
            hint: asStr(c['hint']),
          );
        }).toList(),
      );
    });
    if (list.isEmpty && out.isEmpty) return null;
    return CWData(
      placeholder: asBool(j['placeholder']),
      notice: asStr(j['notice']),
      schemes: out,
      samples: list,
    );
  }

  CWScheme scheme(CWSample s) => schemes[s.scheme] ?? const CWScheme(label: '', max: 0, criteria: []);

  CWCriterion criterion(CWSample s, String k) {
    for (final c in scheme(s).criteria) {
      if (c.k == k) return c;
    }
    return CWCriterion(k: k, name: k, max: 0, colour: 1, hint: '');
  }

  static List<(String, String)> gradeOptions(String kind) => (kind == 'EE' || kind == 'TOK')
      ? const [('', 'All grades'), ('A', 'A'), ('B', 'B'), ('C', 'C'), ('DE', 'D – E')]
      : const [('', 'All grades'), ('7', '7'), ('6', '6'), ('5', '5'), ('low', '4 or below')];
}

class CourseworkStore extends ChangeNotifier {
  CourseworkStore._();
  static final CourseworkStore instance = CourseworkStore._();

  static const String bundledAssetPath = 'assets/coursework_samples.json';

  CWData? data;

  /// Criteria of new courses the website's weekly check published, by checklist ("math"). Not private: the last copy is kept for offline.
  Map<String, dynamic> nextCourses = const {};
  static const String _nextKey = 'pp_cw_next_v1';
  bool refreshing = false;
  DateTime _fetchedAt = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<int, Set<String>> _memChecks = {};

  void reset() {
    data = null;
    refreshing = false;
    _fetchedAt = DateTime.fromMillisecondsSinceEpoch(0);
    _memChecks.clear();
    notifyListeners();
  }

  static Future<CWData?> loadBundled() async {
    try {
      final raw = await rootBundle.loadString(bundledAssetPath);
      return CWData.tryParse(asMap(jsonDecode(raw)));
    } catch (_) {
      return null;
    }
  }

  /// Loads published examiner-marked samples from the authenticated API (never cached on disk
  /// because `/api/coursework` is a secret path). Falls back to the bundled asset if offline.
  Future<void> load(Api api, {bool force = false}) async {
    if (refreshing) return;
    if (!force && data != null && DateTime.now().difference(_fetchedAt) < const Duration(minutes: 10)) {
      return;
    }
    refreshing = true;
    notifyListeners();
    if (nextCourses.isEmpty) {
      try {
        nextCourses = asMap(jsonDecode((await SharedPreferences.getInstance()).getString(_nextKey) ?? '{}'));
      } catch (_) {}
    }
    try {
      const path = '/api/coursework/samples';
      assert(Api.isSecretPath(path));
      final json = await api.get(path);
      if (asMap(json)['next_courses'] is Map) {
        nextCourses = asMap(asMap(json)['next_courses']);
        try {
          await (await SharedPreferences.getInstance()).setString(_nextKey, jsonEncode(nextCourses));
        } catch (_) {}
      }
      final fresh = CWData.tryParse(asMap(json));
      if (fresh != null) {
        _fetchedAt = DateTime.now();
        data = fresh;
        return;
      }
    } catch (_) {
      // Fall back to bundled asset below when offline or unavailable.
    } finally {
      refreshing = false;
      notifyListeners();
    }
    if (data == null) {
      data = await loadBundled();
      notifyListeners();
    }
  }

  // ---------- Checklist ticks, kept on this device per account ----------

  static String _checkKey(int userId) => 'pp_cw_check_v1_$userId';

  Future<Set<String>> loadChecks(int userId) async {
    final existing = _memChecks[userId];
    if (existing != null) return existing;
    try {
      final prefs = await SharedPreferences.getInstance();
      final set = (prefs.getStringList(_checkKey(userId)) ?? const <String>[]).toSet();
      _memChecks[userId] = set;
      return set;
    } catch (_) {
      return _memChecks[userId] = <String>{};
    }
  }

  Set<String> checksSync(int userId) => _memChecks[userId] ?? const <String>{};

  Future<void> setCheck(int userId, String key, bool on) async {
    final all = Set<String>.from(await loadChecks(userId));
    if (on) {
      all.add(key);
    } else {
      all.remove(key);
    }
    _memChecks[userId] = all;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_checkKey(userId), all.toList());
    } catch (_) {}
  }
}

/// The five criterion colours and the examiner's pen, per theme (matching iOS `CWLook`).
class CWLook {
  static const List<Color> _light = [
    Color(0xFF2F55C9),
    Color(0xFF0E8A69),
    Color(0xFF8A5A06),
    Color(0xFF7140D6),
    Color(0xFFB83A1F),
  ];

  static const List<Color> _dark = [
    Color(0xFF93ABF6),
    Color(0xFF5ECFAC),
    Color(0xFFE6B65C),
    Color(0xFFBBA2F6),
    Color(0xFFF08A72),
  ];

  static Color criterion(int index, {required bool dark}) {
    final list = dark ? _dark : _light;
    final i = (index - 1).clamp(0, list.length - 1);
    return list[i];
  }

  static Color pen({required bool dark}) => dark ? const Color(0xFFF59079) : const Color(0xFFC23A1E);

  static Color paper(PPColors c, PPTheme theme) {
    if (c.dark) return Color.alphaBlend(Colors.white.withValues(alpha: 0.04), c.paper);
    return theme == PPTheme.ivory ? const Color(0xFFFFFDF7) : const Color(0xFFFFFEFB);
  }
}
