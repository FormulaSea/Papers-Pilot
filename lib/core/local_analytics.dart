import 'dart:math' as math;

import 'api.dart';
import 'models.dart';

/// Pure deterministic on-device analytics & study-plan engine (no AI, zero network).
/// Computes mastery percentages, mistake counts, topic priority ("need score"),
/// local streak progression, and a deterministic Flight Path schedule directly from
/// the student's downloaded Offline Vault and local attempt log.
class LocalAnalytics {
  const LocalAnalytics._();

  static String _dayKey(DateTime dt) {
    final l = dt.toLocal();
    return '${l.year.toString().padLeft(4, '0')}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
  }

  /// What one question is worth for the day's streak, by the server's rule: a multiple-choice Paper 1 question is 1 point,
  /// a written one (Paper 2 and 3, Paper 1B, Paper 1 of Maths, Economics and so on) is 3. A Paper 1 question of an unknown
  /// subject counts 1, so a day is never called done too early.
  static int streakPoints({required String paper, String subject = '', bool isMcq = false}) {
    final p = paper.trim().toLowerCase();
    if (p.contains('paper 1b') || RegExp(r'\b1b\d*\b').hasMatch(p) || p == 'p1b') return 3;
    if (p.contains('paper 2') || p.contains('paper 3') || const {'2', '3', 'p2', 'p3', 'paper2', 'paper3'}.contains(p)) return 3;
    if (isMcq) return 1;
    if (!p.contains('paper 1') && !const {'1', 'p1', '1a', 'p1a', 'paper1', 'paper1a', 'mcq'}.contains(p)) return 3;
    final s = subject.trim().toLowerCase();
    return s.isEmpty || const ['biology', 'chemistry', 'physics', 'environmental systems', 'sports, exercise'].any(s.contains) ? 1 : 3;
  }

  static String _canonSubject(String raw) {
    var s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    s = s.replaceAll(RegExp(r'\s+and\s+', caseSensitive: false), ' & ');
    s = s.replaceFirst(RegExp(r'\s*\(First Assessment (?:20[01]\d|202[0-5])\)\s*$', caseSensitive: false), '').trim();
    s = s.replaceFirst(RegExp(r'\s+(?:HL|SL|SL/HL)\s*$', caseSensitive: false), '').trim();
    final l = s.toLowerCase();
    if (l == 'ib mathematics' || l == 'mathematics' || l == 'ib mathematics aa' || l == 'ib math aa') {
      return 'IB Mathematics: Analysis & Approaches';
    }
    if (l == 'ib mathematics ai' || l == 'ib math ai') {
      return 'IB Mathematics: Applications & Interpretation';
    }
    return s;
  }

  /// The student's subjects and the level of each.
  static Map<String, String> _levels(User? user) => {
        for (final sp in user?.subjects ?? const <SubjectPref>[])
          if (_canonSubject(sp.subject).isNotEmpty) _canonSubject(sp.subject).toLowerCase(): sp.level.trim().toUpperCase(),
      };

  /// As on the server: an SL student's numbers leave out questions that are only HL. No level on either side hides nothing.
  static bool _atLevel(Map<String, dynamic> m, String? level) {
    final own = '${m['level'] ?? ''}'.trim().toUpperCase();
    return level == null || level.isEmpty || own.isEmpty || own.contains(level);
  }

  /// Builds a deterministic `/api/analytics`-compatible report from local vault questions.
  static Map<String, dynamic> buildOfflineAnalytics(
    List<Map<String, dynamic>> vaultQuestions, {
    String subjectFilter = '',
    User? user,
    bool mySubjectsOnly = true,
    Map<String, dynamic>? cachedAnalytics,
  }) {
    final subjCanon = subjectFilter.trim().isEmpty ? '' : _canonSubject(subjectFilter).toLowerCase();
    final levels = _levels(user);
    final enrolled = mySubjectsOnly ? levels.keys.toSet() : const <String>{};
    final scoped = vaultQuestions.where((m) {
      final cs = _canonSubject('${m['subject_name'] ?? ''}').toLowerCase();
      if (!_atLevel(m, levels[cs])) return false;
      if (subjCanon.isNotEmpty) return cs == subjCanon;
      if (enrolled.isNotEmpty) return enrolled.contains(cs);
      return true;
    }).toList();

    var correct = 0;
    var partial = 0;
    var wrong = 0;
    var unseen = 0;

    final byTopic = <String, _TopicAgg>{};

    for (final m in scoped) {
      final subj = _canonSubject('${m['subject_name'] ?? 'General'}');
      final topic = '${m['topic'] ?? m['primary_topic'] ?? 'General'}'.trim();
      final st = '${m['mastery_status'] ?? 'unseen'}'.trim().toLowerCase();
      if (st == 'correct') {
        correct++;
      } else if (st == 'partial') {
        partial++;
      } else if (st == 'wrong') {
        wrong++;
      } else {
        unseen++;
      }

      final key = '$subj||$topic';
      final agg = byTopic.putIfAbsent(key, () => _TopicAgg(subject: subj, topic: topic));
      agg.total++;
      if (st == 'correct') {
        agg.correct++;
      } else if (st == 'partial') {
        agg.partial++;
      } else if (st == 'wrong') {
        agg.wrong++;
      } else {
        agg.unseen++;
      }
    }

    final attempted = correct + partial + wrong;
    final mistakes = wrong + partial;
    final accuracyPct = attempted > 0 ? ((correct + partial * 0.5) / attempted * 100.0) : 0.0;

    final topicRows = byTopic.values.map((t) {
      final tAtt = t.correct + t.partial + t.wrong;
      final tMast = tAtt > 0 ? ((t.correct + t.partial * 0.5) / tAtt * 100.0) : null;
      final tMistakes = t.wrong + t.partial;
      // Deterministic priority score: heavier weight on errors, low mastery, and untouched syllabus coverage.
      final double needScore;
      if (tAtt == 0) {
        needScore = 18.0 + math.min(t.unseen, 25) * 0.35;
      } else {
        needScore = (t.wrong * 4.5) + (t.partial * 2.2) + ((100.0 - (tMast ?? 0.0)) * 0.45) + math.min(t.unseen, 20) * 0.15;
      }
      String reason;
      if (t.wrong > 0) {
        reason = '${t.wrong} wrong · ${tMast!.round()}% mastery';
      } else if (t.partial > 0) {
        reason = '${t.partial} partial · tighten markscheme steps';
      } else if (tAtt == 0) {
        reason = '${t.unseen} unseen questions ready';
      } else {
        reason = '${tMast!.round()}% mastery across $tAtt solved';
      }

      return <String, dynamic>{
        'subject_name': t.subject,
        'subject': t.subject,
        'topic': t.topic,
        'total': t.total,
        'attempted': tAtt,
        'attempts': tAtt,
        'correct': t.correct,
        'partial': t.partial,
        'wrong': t.wrong,
        'mistakes': tMistakes,
        'unseen': t.unseen,
        'mastery_pct': tMast == null ? null : double.parse(tMast.toStringAsFixed(1)),
        'accuracy_pct': tMast == null ? null : double.parse(tMast.toStringAsFixed(1)),
        'need_score': double.parse(needScore.toStringAsFixed(2)),
        'reason': reason,
      };
    }).toList();

    // Sort recommendations by highest deterministic need score (mistakes + weakest mastery first).
    final recs = List<Map<String, dynamic>>.from(topicRows)
      ..sort((a, b) => ((b['need_score'] as num?) ?? 0).compareTo((a['need_score'] as num?) ?? 0));

    // Sort topic table by attempted topics first (lowest mastery first), then untouched.
    final sortedTopics = List<Map<String, dynamic>>.from(topicRows)
      ..sort((a, b) {
        final aAtt = asInt(a['attempted']);
        final bAtt = asInt(b['attempted']);
        if (aAtt > 0 && bAtt == 0) return -1;
        if (aAtt == 0 && bAtt > 0) return 1;
        if (aAtt > 0 && bAtt > 0) {
          return ((a['mastery_pct'] as num?) ?? 100).compareTo((b['mastery_pct'] as num?) ?? 100);
        }
        return asInt(b['total']).compareTo(asInt(a['total']));
      });

    final topRec = recs.isNotEmpty ? recs.first : null;
    final topTopic = topRec == null ? '' : asStr(topRec['topic']);
    final topSubj = topRec == null ? '' : asStr(topRec['subject_name']);
    final headline = topTopic.isNotEmpty
        ? (mistakes > 0
            ? 'Focus next on $topTopic ($topSubj) — $mistakes total mistake${mistakes == 1 ? '' : 's'} queued.'
            : 'Start with $topTopic ($topSubj) to build syllabus coverage.')
        : 'Download your offline vault to generate deterministic topic diagnostics.';

    return {
      'is_offline_deterministic': true,
      'kpis': {
        'total_questions': scoped.length,
        'attempted': attempted,
        'correct': correct,
        'partial': partial,
        'wrong': wrong,
        'mistakes': mistakes,
        'accuracy_pct': double.parse(accuracyPct.toStringAsFixed(1)),
        'mastery_pct': attempted > 0 ? double.parse(accuracyPct.toStringAsFixed(1)) : null,
      },
      'facets': {
        'overall_mastery_pct': attempted > 0 ? double.parse(accuracyPct.toStringAsFixed(1)) : null,
        'statuses': {
          'correct': correct,
          'partial': partial,
          'wrong': wrong,
          'unseen': unseen,
        },
      },
      'recommendations': recs.take(8).toList(),
      'analytics': sortedTopics,
      'topics': sortedTopics,
      'sessions': cachedAnalytics == null ? const <Map<String, dynamic>>[] : asList(cachedAnalytics['sessions']),
      'deterministic_summary': {
        'headline': headline,
        'weakest_topic': topTopic,
        'weakest_subject': topSubj,
        'accuracy_pct': double.parse(accuracyPct.toStringAsFixed(1)),
        'attempted': attempted,
        'mistakes': mistakes,
      },
    };
  }

  /// A cached home fetched on an earlier day, without that day's "today" numbers.
  static Map<String, dynamic> homeForToday(Map<String, dynamic> home, DateTime now) {
    final cal = asList(home['calendar']).map(asMap).toList();
    if (!cal.any((e) => asBool(e['is_today']) && asStr(e['date']) != _dayKey(now))) return home;
    return {
      ...home,
      'calendar': [for (final e in cal) {...e, 'is_today': false}],
      'streak': {...asMap(home['streak']), 'today_done': false, 'today_distinct_questions': 0, 'today_attempts': 0},
    };
  }

  /// Builds a deterministic `/api/home`-compatible dashboard (streak, calendar, subject mastery cards).
  static Map<String, dynamic> buildOfflineHome(
    List<Map<String, dynamic>> vaultQuestions,
    List<Map<String, dynamic>> localAttempts, {
    User? user,
    Map<String, dynamic>? cachedHome,
  }) {
    final now = DateTime.now();
    final todayStr = _dayKey(now);

    // Merge cached calendar activity with local offline attempt timestamps (distinct Qs per day).
    final countsByDay = <String, int>{};
    final packDays = <String>{};
    final cachedCal = asList(cachedHome?['calendar']).map(asMap);
    for (final entry in cachedCal) {
      final d = asStr(entry['date']);
      final c = asInt(entry['distinct_questions'], asInt(entry['count']));
      if (d.isNotEmpty && c > 0) countsByDay[d] = math.max(countsByDay[d] ?? 0, c);
      if (d.isNotEmpty && asBool(entry['pack_completed'])) packDays.add(d);
    }

    final savedByQid = <int, Map<String, dynamic>>{};
    for (final m in vaultQuestions) {
      final id = asInt(m['id'], asInt(m['db_id']));
      if (id > 0) savedByQid[id] = m;
    }

    final distinctByDay = <String, Set<int>>{};
    final weightedByDay = <String, int>{};
    final setDays = <String>{};
    for (final a in localAttempts) {
      final dt = DateTime.tryParse('${a['at'] ?? ''}');
      if (dt == null) continue;
      final dk = _dayKey(dt);
      if (asInt(a['set']) >= 3) setDays.add(dk);
      final qid = asInt(a['qid']);
      if (qid <= 0) continue;
      final qset = distinctByDay.putIfAbsent(dk, () => <int>{});
      if (qset.add(qid)) {
        final m = savedByQid[qid];
        weightedByDay[dk] = (weightedByDay[dk] ?? 0) +
            streakPoints(
              paper: m == null ? asStr(a['paper']) : asStr(m['paper']),
              subject: asStr(m?['subject_name'], asStr(a['subject'])),
              isMcq: asBool(m?['is_mcq']),
            );
      }
    }
    for (final e in distinctByDay.entries) {
      countsByDay[e.key] = math.max(countsByDay[e.key] ?? 0, e.value.length);
      if (e.value.length >= 3 && ((weightedByDay[e.key] ?? 0) >= 5 || setDays.contains(e.key))) {
        packDays.add(e.key);
      }
    }
    final todayDistinctQids = distinctByDay[todayStr] ?? const <int>{};
    final todayLocalAttempts = todayDistinctQids.length;

    // Build last 28 days calendar.
    final cal = <Map<String, dynamic>>[];
    for (var i = 27; i >= 0; i--) {
      final d = DateTime(now.year, now.month, now.day - i); // days, not 24 hours: the clock change has a longer one
      final dk = _dayKey(d);
      cal.add({'date': dk, 'count': countsByDay[dk] ?? 0, 'pack_completed': packDays.contains(dk), 'is_today': i == 0});
    }

    final cachedStreak = asMap(cachedHome?['streak']);
    final goal = asInt(cachedStreak['daily_goal_questions'], 5);
    // The cached home's "today" fields are about the day it was fetched: after midnight they are yesterday's.
    final cacheIsToday = cachedCal.any((e) => asBool(e['is_today']) && asStr(e['date']) == todayStr);
    final cachedTodayQ = !cacheIsToday ? 0 : asInt(cachedStreak['today_distinct_questions'], asInt(cachedStreak['today_attempts']));
    final todayQ = math.max(cachedTodayQ, todayDistinctQids.length);
    final todayDone = (cacheIsToday && asBool(cachedStreak['today_done'])) || packDays.contains(todayStr) || (todayQ >= 3 && (weightedByDay[todayStr] ?? 0) >= 5) || todayQ >= goal;
    if (todayDone) packDays.add(todayStr);

    // Count consecutive qualifying days ending today or yesterday (mirrors backend >=3 distinct & >=5 weighted).
    var computedStreak = 0;
    var cursor = DateTime(now.year, now.month, now.day - (todayDone ? 0 : 1));
    for (var i = 0; i < 400; i++) {
      final dk = _dayKey(cursor);
      if (packDays.contains(dk)) {
        computedStreak++;
        cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
      } else {
        break;
      }
    }
    // A gap inside the days we know ends the streak. Only one that runs past them needs the server's number.
    final knownDays = cachedCal.map((e) => asStr(e['date'])).where((d) => d.isNotEmpty).toList()..sort();
    final gapKnown = knownDays.isNotEmpty && _dayKey(cursor).compareTo(knownDays.first) >= 0;
    var currentStreak = gapKnown ? computedStreak : math.max(asInt(cachedStreak['current']), computedStreak);
    if (todayDone && currentStreak == 0) currentStreak = 1;
    final bestStreak = math.max(asInt(cachedStreak['best']), currentStreak);

    const canonSubj = _canonSubject;

    // Subject mastery cards from local vault (canonicalized & scoped to enrolled subjects when set).
    final bySubj = <String, _TopicAgg>{};
    final levelBySubj = <String, String>{};
    final enrolled = <String>{};
    final levels = _levels(user);
    for (final sp in user?.subjects ?? const <SubjectPref>[]) {
      final cs = canonSubj(sp.subject);
      if (cs.isEmpty) continue;
      enrolled.add(cs);
      levelBySubj[cs] = sp.level;
      bySubj.putIfAbsent(cs, () => _TopicAgg(subject: cs, topic: ''));
    }
    for (final m in vaultQuestions) {
      final rawSubj = '${m['subject_name'] ?? ''}'.trim();
      final subj = canonSubj(rawSubj);
      if (subj.isEmpty) continue;
      if (enrolled.isNotEmpty && !enrolled.contains(subj)) continue;
      if (!_atLevel(m, levels[subj.toLowerCase()])) continue;
      final agg = bySubj.putIfAbsent(subj, () => _TopicAgg(subject: subj, topic: ''));
      agg.total++;
      final st = '${m['mastery_status'] ?? 'unseen'}'.trim().toLowerCase();
      if (st == 'correct') {
        agg.correct++;
      } else if (st == 'partial') {
        agg.partial++;
      } else if (st == 'wrong') {
        agg.wrong++;
      } else {
        agg.unseen++;
      }
    }

    final cards = bySubj.values.map((s) {
      final att = s.correct + s.partial + s.wrong;
      final mast = att > 0 ? ((s.correct + s.partial * 0.5) / att * 100.0).round() : 0;
      return <String, dynamic>{
        'subject': s.subject,
        'subject_name': s.subject,
        'level': levelBySubj[s.subject] ?? 'HL',
        'total_questions': s.total,
        'attempted': att,
        'correct': s.correct,
        'mistakes': s.wrong + s.partial,
        'mastery_pct': mast,
        'accuracy_pct': mast,
      };
    }).toList();

    return {
      'is_offline_deterministic': true,
      'streak': {
        'current': currentStreak,
        'best': bestStreak,
        'today_done': todayDone,
        'today_distinct_questions': todayQ,
        'today_attempts': math.max(cacheIsToday ? asInt(cachedStreak['today_attempts']) : 0, todayLocalAttempts),
        'daily_goal_questions': goal,
        'flame_state': todayDone ? 'active' : 'warning',
      },
      'calendar': cal,
      'subject_cards': cards,
      // Same shape as /api/home totals, so Today's quick starts and the Getting
      // started list don't read 0 while offline. Keeps the larger cached value.
      'totals': {
        ...asMap(cachedHome?['totals']),
        'attempted': math.max(asInt(asMap(cachedHome?['totals'])['attempted']), cards.fold<int>(0, (a, c) => a + asInt(c['attempted']))),
        'mistakes': cards.fold<int>(0, (a, c) => a + asInt(c['mistakes'])),
        'total_questions': cards.fold<int>(0, (a, c) => a + asInt(c['total_questions'])),
      },
    };
  }

  /// Builds a deterministic offline Flight Path schedule from local weaknesses + cached exam dates.
  static Map<String, dynamic> buildOfflineStudyPlan(
    List<Map<String, dynamic>> vaultQuestions,
    List<Map<String, dynamic>> localAttempts, {
    User? user,
    Map<String, dynamic>? cachedPlan,
  }) {
    final analytics = buildOfflineAnalytics(vaultQuestions, user: user);
    final recs = asList(analytics['recommendations']).map(asMap).toList();
    final todayStr = _dayKey(DateTime.now());

    // Count how many distinct questions the student already solved today per (subject, topic).
    final solvedTodayByTopic = <String, Set<int>>{};
    for (final a in localAttempts) {
      final dt = DateTime.tryParse('${a['at'] ?? ''}');
      if (dt == null || _dayKey(dt) != todayStr) continue;
      final k = '${a['subject'] ?? ''}||${a['topic'] ?? ''}'.toLowerCase();
      final qid = asInt(a['qid']);
      if (qid > 0) solvedTodayByTopic.putIfAbsent(k, () => <int>{}).add(qid);
    }

    final dailyMinutes = asInt(cachedPlan?['effective_daily_minutes'], asInt(cachedPlan?['daily_minutes_target'], 45));
    final stopsCount = recs.length.clamp(0, 4);
    final minsPerStop = stopsCount > 0 ? math.max(10, (dailyMinutes / stopsCount).round()) : 15;

    final schedule = <Map<String, dynamic>>[];
    for (final r in recs.take(4)) {
      final subj = asStr(r['subject_name']);
      final topic = asStr(r['topic']);
      final mistakes = asInt(r['mistakes']);
      final targetQ = mistakes >= 3 ? 5 : 4;
      final doneQ = solvedTodayByTopic['$subj||$topic'.toLowerCase()]?.length ?? 0;
      schedule.add({
        'subject': subj,
        'subject_name': subj,
        'topic': topic,
        'allocated_minutes': minsPerStop,
        'target_questions': targetQ,
        'done_questions': doneQ,
        'done': doneQ >= targetQ,
        'recommended_action': mistakes > 0 ? 'Drill $mistakes mistake${mistakes == 1 ? '' : 's'}' : 'Practice unseen questions',
        'mode': mistakes > 0 ? 'mistakes' : 'unseen',
      });
    }

    return {
      ...?cachedPlan,
      'enabled': schedule.isNotEmpty || asBool(cachedPlan?['enabled']),
      'is_offline_deterministic': true,
      'effective_daily_minutes': dailyMinutes,
      'today_schedule': schedule,
    };
  }
}

class _TopicAgg {
  final String subject;
  final String topic;
  int total = 0;
  int correct = 0;
  int partial = 0;
  int wrong = 0;
  int unseen = 0;

  _TopicAgg({required this.subject, required this.topic});
}
