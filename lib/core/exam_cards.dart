import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'offline_store.dart';

/// Exam essentials cards (same as the website and iOS Cards tab).
///
/// Content: `GET /static/exam_cards.json` (built on the server by `scripts/build_exam_cards.py`).
/// Review state: `GET /api/exam-cards/reviews`, `POST /api/exam-cards/{id}/review` (FSRS).
class ExamCardPoint {
  final String label;
  final List<String> matches;

  const ExamCardPoint({required this.label, required this.matches});

  factory ExamCardPoint.fromJson(Map<String, dynamic> j) => ExamCardPoint(
        label: asStr(j['k']),
        matches: asList(j['m']).map((e) => asStr(e)).where((e) => e.isNotEmpty).toList(),
      );
}

class ExamCard {
  final String id;
  final String subjectKey;
  final String cat;
  final String code;
  final String theme;
  final String question;
  final String answer;
  final String slip;
  final String also;
  final int weight;
  final bool hl;

  /// "Write it" is offered for this card (its mark points can be checked).
  final bool write;
  final List<ExamCardPoint> points;

  const ExamCard({
    required this.id,
    required this.subjectKey,
    required this.cat,
    required this.code,
    required this.theme,
    required this.question,
    required this.answer,
    required this.slip,
    required this.also,
    required this.weight,
    required this.hl,
    required this.write,
    required this.points,
  });

  factory ExamCard.fromJson(Map<String, dynamic> j, {required String subjectKey}) => ExamCard(
        id: asStr(j['id']),
        subjectKey: subjectKey,
        cat: asStr(j['cat']),
        code: asStr(j['code']),
        theme: asStr(j['t']),
        question: asStr(j['q']),
        answer: asStr(j['a']),
        slip: asStr(j['slip']),
        also: asStr(j['also']),
        weight: asInt(j['w'], 1),
        hl: asBool(j['hl']),
        write: asBool(j['write']),
        points: asList(j['p']).map((e) => ExamCardPoint.fromJson(asMap(e))).toList(),
      );
}

class ExamCardNamed {
  final String key;
  final String name;

  const ExamCardNamed({required this.key, required this.name});
}

class ExamCardSubject {
  final String key;
  final String name;
  final List<ExamCardNamed> cats;
  final List<ExamCardNamed> themes;

  /// The subject's own cards, then the shared command terms it uses.
  final List<ExamCard> cards;

  const ExamCardSubject({
    required this.key,
    required this.name,
    required this.cats,
    required this.themes,
    required this.cards,
  });

  String catName(String k) {
    for (final c in cats) {
      if (c.key == k) return c.name;
    }
    return k;
  }

  String themeName(String k) {
    for (final t in themes) {
      if (t.key == k) return t.name;
    }
    return '';
  }

  /// "D.1 Fields", or "Command term" for shared cards.
  String codeLabel(ExamCard card) {
    if (card.code.isEmpty) return 'Command term';
    final n = themeName(card.theme);
    if (n.isEmpty) return card.code;
    return card.code == card.theme ? n : '${card.code} $n';
  }
}

class ExamCardReview {
  final String dueAt;
  final int reps;
  final int lapses;
  final String lastRating;
  final String updatedAt;
  final Map<String, String> intervals;

  const ExamCardReview({
    required this.dueAt,
    required this.reps,
    this.lapses = 0,
    required this.lastRating,
    this.updatedAt = '',
    required this.intervals,
  });

  factory ExamCardReview.fromJson(Map<String, dynamic> j) {
    final nextIv = asMap(j['next_intervals']);
    final iv = <String, String>{};
    for (final k in const ['again', 'hard', 'good', 'easy']) {
      iv[k] = asStr(nextIv[k]);
    }
    return ExamCardReview(
      dueAt: asStr(j['due_at']),
      reps: asInt(j['reps']),
      lapses: asInt(j['lapses']),
      lastRating: asStr(j['last_rating']),
      updatedAt: asStr(j['updated_at']),
      intervals: iv,
    );
  }

  Map<String, dynamic> toJson() => {
        'due_at': dueAt,
        'reps': reps,
        'lapses': lapses,
        'last_rating': lastRating,
        'updated_at': updatedAt,
        'next_intervals': intervals,
      };
}

enum ExamCardState { fresh, due, learning, known }

class ExamCards {
  /// New cards added to each day's pile, as on the website and iOS.
  static const int newPerDay = 10;

  static const Map<String, String> defaultNewIntervals = {
    'again': '15m',
    'hard': '12h',
    'good': '1d',
    'easy': '4d',
  };

  static List<ExamCardSubject> parse(Map<String, dynamic> d) {
    final shared = asMap(d['shared']);
    return asList(d['subjects']).map((raw) {
      final s = asMap(raw);
      final key = asStr(s['key']);
      final cards = asList(s['cards']).map((c) => ExamCard.fromJson(asMap(c), subjectKey: key)).toList();
      final set = asStr(s['shared']);
      if (set.isNotEmpty) {
        cards.addAll(asList(shared[set]).map((c) => ExamCard.fromJson(asMap(c), subjectKey: key)));
      }
      return ExamCardSubject(
        key: key,
        name: asStr(s['name']),
        cats: asList(s['cats']).map((c) {
          final m = asMap(c);
          return ExamCardNamed(key: asStr(m['k']), name: asStr(m['name']));
        }).toList(),
        themes: asList(s['themes']).map((t) {
          final m = asMap(t);
          return ExamCardNamed(key: asStr(m['k']), name: asStr(m['name']));
        }).toList(),
        cards: cards.where((c) => c.id.isNotEmpty).toList(),
      );
    }).where((s) => s.key.isNotEmpty).toList();
  }

  /// The card deck for an IB subject name ("Mathematics: Analysis and Approaches" -> maths).
  static String? keyForSubject(String subject) {
    final m = subject.toLowerCase();
    const rules = <(String, List<String>)>[
      ('physics', ['physics']),
      ('chemistry', ['chemistry']),
      ('biology', ['biology']),
      ('maths', ['math', 'analysis']),
      ('politics', ['politic']),
      ('economics', ['econom']),
      ('business', ['business']),
      ('psychology', ['psycholog']),
    ];
    for (final r in rules) {
      if (r.$2.any(m.contains)) return r.$1;
    }
    return null;
  }

  /// UTC ISO-8601 string without fractional seconds (`2026-12-17T10:00:00Z`), matching iOS and web.
  static String iso([DateTime? date]) {
    final utc = (date ?? DateTime.now()).toUtc();
    String p2(int n) => n.toString().padLeft(2, '0');
    String p4(int n) => n.toString().padLeft(4, '0');
    return '${p4(utc.year)}-${p2(utc.month)}-${p2(utc.day)}T${p2(utc.hour)}:${p2(utc.minute)}:${p2(utc.second)}Z';
  }

  static ExamCardState state(ExamCardReview? r, String nowIso) {
    if (r == null || (r.reps <= 0 && r.lastRating.isEmpty)) return ExamCardState.fresh;
    if (r.dueAt.isNotEmpty && r.dueAt.compareTo(nowIso) <= 0) return ExamCardState.due;
    // known = not back for three weeks or more, as in the piles and on the website
    final due = DateTime.tryParse(r.dueAt), now = DateTime.tryParse(nowIso);
    return due != null && now != null && due.difference(now).inDays >= 21 ? ExamCardState.known : ExamCardState.learning;
  }

  static String day(DateTime t) => '${t.year}-${t.month}-${t.day}';

  /// New cards still to come today: the ones first answered today have used up their part of the day's ten.
  /// [begun] is what this phone saw today (card -> was it new); the rest is told from the review.
  static int newLeft(Iterable<ExamCard> cards, Map<String, ExamCardReview> reviews, Map<String, bool> begun, {DateTime? now}) {
    final today = day(now ?? DateTime.now());
    final used = cards.where((c) {
      final here = begun[c.id], r = reviews[c.id];
      if (here != null) return here && r != null; // without a review it was reset since
      final at = DateTime.tryParse(r?.updatedAt ?? '');
      return r != null && r.reps + r.lapses == 1 && at != null && day(at.toLocal()) == today;
    }).length;
    return used >= newPerDay ? 0 : newPerDay - used;
  }

  /// Cards due now by what this phone knows, for these subjects or for all: the number the Cards tab shows.
  static Future<int> dueOnThisPhone(OfflineStore store, List<SubjectPref> mine, {bool all = false}) async {
    final cards = await store.readJson('exam_cards'), revs = await store.readJson('exam_cards_reviews');
    if (cards is! Map || revs is! Map) return 0;
    final reviews = asMap(asMap(revs)['reviews']);
    final keys = mine.map((s) => keyForSubject(s.subject)).whereType<String>().toSet();
    final decks = parse(asMap(cards));
    final own = decks.where((s) => keys.contains(s.key)).toList();
    final nowIso = iso();
    return {
      for (final s in all || own.isEmpty ? decks : own)
        for (final c in s.cards)
          if (reviews[c.id] is Map && state(ExamCardReview.fromJson(asMap(reviews[c.id])), nowIso) == ExamCardState.due) c.id,
    }.length;
  }

  /// Which pile a card is in: `today` (due or new), `learning`, `known` (three weeks or more away).
  static String pile(ExamCardReview? r, [DateTime? now]) {
    final t = now ?? DateTime.now();
    final st = state(r, iso(t));
    if (st == ExamCardState.fresh || st == ExamCardState.due) return 'today';
    if (r != null && r.dueAt.isNotEmpty) {
      final due = DateTime.tryParse(r.dueAt);
      if (due != null && due.difference(t.toUtc()).inSeconds >= 21 * 86400) return 'known';
    }
    return 'learning';
  }

  /// Due first (oldest first), then new cards by how often they are examined, then the rest by due date.
  static List<ExamCard> order(List<ExamCard> cards, Map<String, ExamCardReview> reviews, {DateTime? now}) {
    final nowStr = iso(now);
    (int, String) rank(ExamCard c) {
      final r = reviews[c.id];
      if (r == null || (r.reps <= 0 && r.lastRating.isEmpty)) return (1, '${9 - c.weight}');
      if (r.dueAt.isNotEmpty && r.dueAt.compareTo(nowStr) <= 0) return (0, r.dueAt);
      return (2, r.dueAt);
    }

    final indexed = [for (var i = 0; i < cards.length; i++) (i, cards[i])];
    indexed.sort((a, b) {
      final x = rank(a.$2);
      final y = rank(b.$2);
      if (x.$1 != y.$1) return x.$1.compareTo(y.$1);
      final cmp = x.$2.compareTo(y.$2);
      if (cmp != 0) return cmp;
      return a.$1.compareTo(b.$1);
    });
    return indexed.map((e) => e.$2).toList();
  }

  static const Map<String, String> _supSub = {
    '⁰': '0', '¹': '1', '²': '2', '³': '3', '⁴': '4', '⁵': '5', '⁶': '6', '⁷': '7', '⁸': '8', '⁹': '9', '⁻': '-',
    '₀': '0', '₁': '1', '₂': '2', '₃': '3', '₄': '4',
  };

  /// Text folded the website's and iOS's way before checking mark points.
  static String norm(String s) {
    final buf = StringBuffer();
    for (final rune in s.toLowerCase().runes) {
      final ch = String.fromCharCode(rune);
      buf.write(_supSub[ch] ?? ch);
    }
    var t = buf.toString();
    t = t.replaceAll(RegExp(r"[’']"), '');
    t = t.replaceAll('colour', 'color');
    t = t.replaceAll(RegExp(r'ise\b'), 'ize');
    t = t.replaceAll(RegExp(r'[^a-z0-9α-ωδπ+=<>≤≥≠±≪|/().\- ]+'), ' ');
    t = t.replaceAll(RegExp(r'\s+'), ' ');
    return t.trim();
  }

  /// Does the typed answer contain this mark point (every word of one of its phrasings)?
  static bool hit(String text, ExamCardPoint point) {
    final t = ' ${norm(text)} ';
    return point.matches.any((alt) {
      final words = norm(alt).split(' ').where((w) => w.isNotEmpty).toList();
      return words.isNotEmpty && words.every(t.contains);
    });
  }

  /// Which pile a rating's next interval sends the card to ("15m", "12h", "4d", "3w", "2mo", "1y").
  static String pileForInterval(String iv) {
    final m = RegExp(r'([\d.]+)\s*(mo|y|w|d|h|m|s)', caseSensitive: false).firstMatch(iv);
    if (m == null) return 'learning';
    final numVal = double.tryParse(m.group(1) ?? '') ?? 0;
    final unit = (m.group(2) ?? '').toLowerCase();
    const perDay = <String, double>{
      's': 1.0 / 86400,
      'm': 1.0 / 1440,
      'h': 1.0 / 24,
      'd': 1.0,
      'w': 7.0,
      'mo': 30.0,
      'y': 365.0,
    };
    final days = numVal * (perDay[unit] ?? 1.0);
    if (days < 1) return 'today';
    return days < 21 ? 'learning' : 'known';
  }
}

/// Decks you collect cards into (kept on this device per account, like iOS and the website).
class ExamDeck {
  final String id;
  final String name;
  final String subj;
  final List<String> ids;

  const ExamDeck({required this.id, required this.name, required this.subj, required this.ids});

  factory ExamDeck.fromJson(Map<String, dynamic> j) => ExamDeck(
        id: asStr(j['id']),
        name: asStr(j['name']),
        subj: asStr(j['subj']),
        ids: asList(j['ids']).map((e) => asStr(e)).where((e) => e.isNotEmpty).toList(),
      );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subj': subj, 'ids': ids};
}

class ExamDecks {
  static String _key(int userId) => 'pp_ex_decks_v1_$userId';

  static Future<List<ExamDeck>> all(int userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(userId));
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      return asList(decoded).map((e) => ExamDeck.fromJson(asMap(e))).where((d) => d.id.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> save(List<ExamDeck> decks, int userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final capped = decks.take(30).map((d) => d.toJson()).toList();
      await prefs.setString(_key(userId), jsonEncode(capped));
    } catch (_) {}
  }
}
