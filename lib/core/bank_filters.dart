import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'offline_store.dart';
import '../widgets/common.dart';

/// Canonical season extracted from a question's `session` text (e.g. "May 2023", "Summer 2020", "November 2021", "Winter 2022").
/// Returns `'may'`, `'november'`, or `''` when the question has no recognizable season.
String questionSeason(String? session) {
  final s = (session ?? '').trim().toLowerCase();
  if (s.isEmpty) return '';
  if (RegExp(r'(?:^|[^a-z])(?:may|summer)(?:$|[^a-z])').hasMatch(s)) return 'may';
  if (RegExp(r'(?:^|[^a-z])(?:november|nov|winter)(?:$|[^a-z])').hasMatch(s)) return 'november';
  return '';
}

/// Normalizes a season filter token to `'may'` or `'november'`, or `''` if unknown.
String normalizeSeasonToken(String raw) {
  final s = raw.trim().toLowerCase();
  if (s == 'may' || s == 'summer') return 'may';
  if (s == 'november' || s == 'nov' || s == 'winter') return 'november';
  return '';
}

/// The ONE model of question-picking choices shared by Questions, Packs, Today, and offline queries.
class BankFilters {
  static const List<String> knownSeasons = ['may', 'november'];
  static const List<String> knownZones = ['TZ1', 'TZ2', 'TZ3', 'TZ0'];
  static const int maxYears = 40;
  static const int maxSeed = 2147483647;
  static const String prefsKeyPrefix = 'pp_bank_filters_';

  static const List<(String, String)> sortChoices = [
    ('year_desc', 'Newest paper'),
    ('year_asc', 'Oldest paper'),
    ('random', 'Shuffled'),
    ('difficulty_desc', 'Hardest → Easiest'),
    ('difficulty_asc', 'Easiest → Hardest'),
    ('weakest', 'Weakest first'),
    ('marks_desc', 'Most marks'),
    ('marks_asc', 'Fewest marks'),
    ('topic', 'Topic'),
    ('newest', 'Recently added'),
  ];

  static String seasonLabel(String s) => switch (s) {
        'may' => 'May',
        'november' => 'November',
        _ => capitalize(s),
      };

  static String zoneLabel(String z) => z == 'TZ0' ? 'No zone' : z;

  static int newSeed([math.Random? rng]) => (rng ?? math.Random()).nextInt(1 << 31);

  static String prefsKeyFor(int userId) => '$prefsKeyPrefix$userId';

  String subject = '';
  Set<String> topics = {};
  String level = '';
  String paper = '';
  String difficulty = '';
  String status = '';
  Set<String> seasons = {};
  Set<String> zones = {};
  Set<int> years = {};
  int? yearMin;
  int? yearMax;
  int? marksMin;
  int? marksMax;
  bool bookmarked = false;
  String search = '';
  String sort = 'year_desc';
  int? seed;
  bool myOnly = true;

  /// Questions of a previous syllabus too. Off, the list is for the exams ahead.
  bool previous = false;

  /// Names of the picked topics that are filter keys of the syllabus list.
  Map<String, String> topicNames = {};
  String topicLabel(String t) => topicNames[t] ?? t;

  /// Saved and answered questions are listed from every syllabus.
  bool get _ownWork => saved || (statusValues.isNotEmpty && !statusValues.contains('unseen'));
  bool get asksPrevious => !_ownWork;

  /// Backwards-compatible comma-joined time zone view over [zones].
  String get tz => tzParam;
  set tz(String v) {
    zones = {
      for (final z in filterValues(v.toUpperCase()))
        if (knownZones.contains(z)) z,
    };
  }

  List<String> get orderedSeasons => [
        for (final s in knownSeasons)
          if (seasons.contains(s)) s,
      ];
  String get seasonParam => orderedSeasons.join(',');

  List<String> get orderedZones => [
        for (final z in knownZones)
          if (zones.contains(z)) z,
      ];
  String get tzParam => orderedZones.join(',');

  List<int> get orderedYears {
    final list = years.where((y) => y > 0).toList()..sort();
    return list.length > maxYears ? list.sublist(0, maxYears) : list;
  }

  String get yearsParam => orderedYears.join(',');

  int get count =>
      (subject.isNotEmpty ? 1 : 0) +
      (topics.isNotEmpty ? 1 : 0) +
      (level.isNotEmpty ? 1 : 0) +
      filterValues(paper).length +
      filterValues(difficulty).length +
      statusValues.length +
      seasons.length +
      zones.length +
      (years.isNotEmpty ? years.length : (yearMin != null || yearMax != null ? 1 : 0)) +
      (marksMin != null || marksMax != null ? 1 : 0) +
      (saved ? 1 : 0) +
      (previous ? 1 : 0);

  bool get isDefault => count == 0 && myOnly && sort == 'year_desc' && seed == null;

  List<String> get statusValues => filterValues(status).where((v) => v != 'bookmarked').toList();
  bool get saved => bookmarked || filterValues(status).contains('bookmarked');

  /// One chip of the status row: '' is All; Saved is its own switch.
  void toggleStatus(String v) {
    if (v == 'bookmarked') {
      final on = !saved;
      status = statusValues.join(',');
      bookmarked = on;
    } else if (v.isEmpty) {
      status = '';
      bookmarked = false;
    } else {
      status = pickToggled('status', status, v);
    }
  }

  void toggleSeason(String v) {
    if (v.isEmpty) {
      seasons.clear();
      return;
    }
    final s = normalizeSeasonToken(v);
    if (s.isEmpty) return;
    if (!seasons.remove(s)) seasons.add(s);
  }

  void toggleZone(String v) {
    if (v.isEmpty) {
      zones.clear();
      return;
    }
    final z = v.trim().toUpperCase();
    if (!knownZones.contains(z)) return;
    if (!zones.remove(z)) zones.add(z);
  }

  /// Toggles a single year. Picking any single year clears the year range.
  void toggleYear(int year) {
    if (year <= 0) return;
    if (!years.remove(year)) {
      if (years.length >= maxYears) return;
      years.add(year);
    }
    if (years.isNotEmpty) {
      yearMin = null;
      yearMax = null;
    }
  }

  /// Sets the year range. Using the range clears any single-year taps.
  void setYearRange(int? min, int? max) {
    years.clear();
    yearMin = min;
    yearMax = max;
  }

  /// Sets the sort order; choosing `'random'` generates a fresh shuffle seed.
  void setSort(String next, {math.Random? rng}) {
    sort = next;
    if (next == 'random') {
      seed = newSeed(rng);
    } else {
      seed = null;
    }
  }

  void reset() {
    subject = '';
    topics = {};
    level = '';
    paper = '';
    difficulty = '';
    status = '';
    seasons = {};
    zones = {};
    years = {};
    yearMin = null;
    yearMax = null;
    marksMin = null;
    marksMax = null;
    bookmarked = false;
    search = '';
    sort = 'year_desc';
    seed = null;
    myOnly = true;
    previous = false;
    topicNames = {};
  }

  BankFilters clone() => BankFilters()..copyFrom(this);

  void copyFrom(BankFilters other) {
    subject = other.subject;
    topics = Set<String>.from(other.topics);
    level = other.level;
    paper = other.paper;
    difficulty = other.difficulty;
    status = other.status;
    seasons = Set<String>.from(other.seasons);
    zones = Set<String>.from(other.zones);
    years = Set<int>.from(other.years);
    yearMin = other.yearMin;
    yearMax = other.yearMax;
    marksMin = other.marksMin;
    marksMax = other.marksMax;
    bookmarked = other.bookmarked;
    search = other.search;
    sort = other.sort;
    seed = other.seed;
    myOnly = other.myOnly;
    previous = other.previous;
    topicNames = Map<String, String>.from(other.topicNames);
  }

  /// Query parameters for `GET /api/bank`.
  Map<String, String> query(int page, int pageSize, bool hasMySubjects, {String myLevel = ''}) {
    final q = <String, String>{};
    if (subject.isNotEmpty) q['subject'] = subject;
    if (myOnly && hasMySubjects && subject.isEmpty) q['my_subjects_only'] = 'true';
    if (topics.length > 1) q['topics'] = topics.join('||');
    if (topics.length == 1) q['topic'] = topics.first;
    final lvl = level.isEmpty && myOnly && subject.isNotEmpty ? myLevel : level;
    if (lvl.isNotEmpty) q['level'] = lvl;
    if (paper.isNotEmpty) q['paper'] = paper;
    if (difficulty.isNotEmpty) q['difficulty'] = difficulty;
    if (statusValues.isNotEmpty) q['status'] = statusValues.join(',');
    if (seasons.isNotEmpty) q['season'] = seasonParam;
    if (zones.isNotEmpty) q['tz'] = tzParam;
    if (years.isNotEmpty) {
      q['years'] = yearsParam;
    } else {
      if (yearMin != null) q['year_min'] = '$yearMin';
      if (yearMax != null) q['year_max'] = '$yearMax';
    }
    if (marksMin != null) q['marks_min'] = '$marksMin';
    if (marksMax != null) q['marks_max'] = '$marksMax';
    if (saved) q['bookmarked'] = 'true';
    if (search.isNotEmpty) q['search'] = search;
    if (!previous) q['syllabus'] = 'current';
    q['sort'] = sort;
    if (sort == 'random' && seed != null) q['seed'] = '${seed!.clamp(0, maxSeed)}';
    q['page'] = '$page';
    q['page_size'] = '$pageSize';
    q['include_facets'] = '1';
    return q;
  }

  /// JSON body for `POST /api/packs/autofill` and `POST /api/packs/autofill-preview`.
  Map<String, dynamic> packBody({
    required Iterable<SubjectPref> mySubjects,
    int maxQuestions = 10,
    int maxMarks = 0,
    bool fillAll = false,
    List<int> excludeIds = const [],
    bool? randomize,
  }) {
    final hasMine = mySubjects.isNotEmpty;
    final useMy = myOnly && subject.isEmpty && hasMine;
    final lvl = level.isEmpty && myOnly && subject.isNotEmpty ? levelTaken(mySubjects, subject) : level;
    final statusAll = [...statusValues, if (saved) 'bookmarked'].join(',');
    final body = <String, dynamic>{
      'subject': useMy ? '' : subject,
      'my_subjects_only': useMy,
      'topic': topics.length == 1 ? topics.first : '',
      'topics': topics.toList(),
      'paper': paper,
      'level': lvl,
      'difficulty': difficulty,
      'year_min': years.isNotEmpty ? null : yearMin,
      'year_max': years.isNotEmpty ? null : yearMax,
      'marks_min': marksMin,
      'marks_max': marksMax,
      'status': statusAll,
      'extension_filter': '',
      'max_marks': maxMarks,
      'max_questions': fillAll ? 0 : maxQuestions,
      'fill_all': fillAll,
      'exclude_ids': excludeIds,
      'randomize': randomize ?? (sort == 'random'),
    };
    if (seasons.isNotEmpty) body['season'] = seasonParam;
    if (zones.isNotEmpty) body['tz'] = tzParam;
    if (years.isNotEmpty) body['years'] = yearsParam;
    // a pack is for the exams ahead, unless it redoes mistakes
    if (!previous && asksPrevious) body['syllabus'] = 'current';
    if (sort.isNotEmpty && sort != 'random') body['sort'] = sort; // a mixed pack is drawn anew each time
    return body;
  }

  /// Runs the same filter choices against the local offline vault.
  Future<Map<String, dynamic>> queryOffline(
    OfflineStore store, {
    required int page,
    required int pageSize,
    List<SubjectPref> mySubjects = const [],
    Set<int> seen = const {},
  }) =>
      store.queryOfflineBank(
        subject: subject,
        topics: topics.toList(),
        topicNames: topicNames,
        level: level,
        paper: paper,
        difficulty: difficulty,
        status: statusValues.join(','),
        season: seasonParam,
        years: orderedYears,
        yearMin: years.isNotEmpty ? null : yearMin,
        yearMax: years.isNotEmpty ? null : yearMax,
        marksMin: marksMin,
        marksMax: marksMax,
        tz: tzParam,
        bookmarked: saved,
        search: search,
        sort: sort,
        seed: sort == 'random' ? seed : null,
        page: page,
        pageSize: pageSize,
        mySubjects: myOnly ? mySubjects : const [],
        seen: seen,
      );

  /// Removable active chips for the current choices.
  List<(String, VoidCallback)> chips(VoidCallback onChanged) {
    final out = <(String, VoidCallback)>[];
    if (subject.isNotEmpty) {
      out.add((shortSubject(subject), () {
        subject = '';
        topics = {};
        onChanged();
      }));
    }
    for (final t in topics.toList()) {
      out.add((topicLabel(t), () {
        topics.remove(t);
        onChanged();
      }));
    }
    if (level.isNotEmpty) {
      out.add((level == 'ALL' ? 'HL and SL' : level, () {
        level = '';
        onChanged();
      }));
    }
    for (final v in filterValues(paper)) {
      out.add((v, () {
        paper = pickToggled('paper', paper, v);
        onChanged();
      }));
    }
    for (final v in filterValues(difficulty)) {
      out.add((capitalize(v), () {
        difficulty = pickToggled('difficulty', difficulty, v);
        onChanged();
      }));
    }
    const names = {'unseen': 'Unseen', 'mistakes': 'Mistakes', 'correct': 'Mastered'};
    for (final v in statusValues) {
      out.add((names[v] ?? v, () {
        toggleStatus(v);
        onChanged();
      }));
    }
    if (saved) {
      out.add(('Saved', () {
        toggleStatus('bookmarked');
        onChanged();
      }));
    }
    for (final s in orderedSeasons) {
      out.add((seasonLabel(s), () {
        seasons.remove(s);
        onChanged();
      }));
    }
    for (final z in orderedZones) {
      out.add((zoneLabel(z), () {
        zones.remove(z);
        onChanged();
      }));
    }
    if (years.isNotEmpty) {
      for (final y in orderedYears) {
        out.add(('$y', () {
          years.remove(y);
          onChanged();
        }));
      }
    } else if (yearMin != null || yearMax != null) {
      out.add((rangeWords(yearMin, yearMax), () {
        yearMin = null;
        yearMax = null;
        onChanged();
      }));
    }
    if (marksMin != null || marksMax != null) {
      out.add((rangeWords(marksMin, marksMax, unit: 'mark'), () {
        marksMin = null;
        marksMax = null;
        onChanged();
      }));
    }
    if (previous) {
      out.add(('With previous syllabus', () {
        previous = false;
        onChanged();
      }));
    }
    if (sort == 'random') {
      out.add(('Shuffled', () {
        sort = 'year_desc';
        seed = null;
        onChanged();
      }));
    }
    return out;
  }

  /// Persisted JSON (intentionally omits [search]).
  Map<String, dynamic> toJson() => {
        'subject': subject,
        'topics': topics.toList()..sort(),
        'level': level,
        'paper': paper,
        'difficulty': difficulty,
        'status': statusValues.join(','),
        'bookmarked': saved,
        'seasons': orderedSeasons,
        'zones': orderedZones,
        'years': orderedYears,
        'year_min': years.isNotEmpty ? null : yearMin,
        'year_max': years.isNotEmpty ? null : yearMax,
        'marks_min': marksMin,
        'marks_max': marksMax,
        'sort': sort,
        'seed': sort == 'random' ? seed : null,
        'my_only': myOnly,
        if (previous) 'previous': true,
        if (topics.any(topicNames.containsKey)) 'topic_names': {for (final t in topics) if (topicNames.containsKey(t)) t: topicNames[t]},
      };

  static BankFilters fromJson(dynamic raw) {
    final m = asMap(raw);
    final f = BankFilters();
    f.subject = asStr(m['subject']);
    f.topics = {for (final t in asList(m['topics'])) if ('$t'.trim().isNotEmpty) '$t'.trim()};
    f.level = asStr(m['level']);
    f.paper = asStr(m['paper']);
    f.difficulty = asStr(m['difficulty']);
    f.status = asStr(m['status']);
    f.bookmarked = asBool(m['bookmarked']);
    f.seasons = {
      for (final s in asList(m['seasons']))
        if (normalizeSeasonToken('$s').isNotEmpty) normalizeSeasonToken('$s'),
    };
    f.zones = {
      for (final z in asList(m['zones']))
        if (knownZones.contains('$z'.trim().toUpperCase())) '$z'.trim().toUpperCase(),
    };
    final parsedYears = <int>{};
    for (final y in asList(m['years'])) {
      final n = y is num ? y.toInt() : int.tryParse('$y');
      if (n != null && n > 0) {
        parsedYears.add(n);
        if (parsedYears.length >= maxYears) break;
      }
    }
    f.years = parsedYears;
    if (f.years.isEmpty) {
      f.yearMin = m['year_min'] is num ? (m['year_min'] as num).toInt() : null;
      f.yearMax = m['year_max'] is num ? (m['year_max'] as num).toInt() : null;
    }
    f.marksMin = m['marks_min'] is num ? (m['marks_min'] as num).toInt() : null;
    f.marksMax = m['marks_max'] is num ? (m['marks_max'] as num).toInt() : null;
    final so = asStr(m['sort'], 'year_desc');
    f.sort = so.isEmpty ? 'year_desc' : so;
    if (f.sort == 'random' && m['seed'] is num) {
      f.seed = (m['seed'] as num).toInt().clamp(0, maxSeed);
    }
    f.previous = asBool(m['previous']);
    f.topicNames = {for (final e in asMap(m['topic_names']).entries) e.key: '${e.value}'};
    f.myOnly = m['my_only'] == null ? true : asBool(m['my_only']);
    return f;
  }

  /// Saves these choices on-device for [userId]. Never saves [search].
  Future<void> saveForUser(int? userId) async {
    if (userId == null || userId <= 0) return;
    final prefs = await SharedPreferences.getInstance();
    final key = prefsKeyFor(userId);
    if (isDefault) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, jsonEncode(toJson()));
    }
  }

  /// Loads the last remembered choices for [userId], or null if none exist.
  static Future<BankFilters?> loadForUser(int? userId) async {
    if (userId == null || userId <= 0) return null;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKeyFor(userId));
    if (raw == null || raw.isEmpty) return null;
    try {
      return BankFilters.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Clears remembered choices for [userId].
  static Future<void> clearForUser(int? userId) async {
    if (userId == null || userId <= 0) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(prefsKeyFor(userId));
  }

  /// Removes all per-student saved filter keys from [prefs] (used on sign-out and account switch).
  static Future<void> clearAllFromPrefs(SharedPreferences prefs) async {
    final keys = prefs.getKeys().where((k) => k.startsWith(prefsKeyPrefix)).toList();
    for (final k in keys) {
      await prefs.remove(k);
    }
  }
}
