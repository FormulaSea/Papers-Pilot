import '../state/nav.dart';
import '../widgets/common.dart';
import '../widgets/topic_map.dart' show syllabusCode;
import 'api.dart';

String _subj(Map<String, dynamic> t) {
  final raw = asStr(t['subject_name'], asStr(t['subject']));
  final canon = canonicalSubjectName(raw);
  return (canon.isEmpty ? raw : canon).toLowerCase();
}

/// Topics of `/api/analytics` with the names of the syllabus, as the website lists them. A server that does not send
/// that list, and a subject with nothing placed on one, keep the topic names stored with the questions.
///
/// A listed topic has a `filter_key` for the question list; its code goes in front of its name ("A.1 Kinematics").
List<Map<String, dynamic>> syllabusTopics(Map<String, dynamic> data) {
  final stored = (asList(data['analytics']).isNotEmpty ? asList(data['analytics']) : asList(data['topics'])).map(asMap).where((t) => asStr(t['topic']).isNotEmpty);
  final units = asList(data['units']).map(asMap).where((t) => asStr(t['topic']).isNotEmpty).toList();
  final placed = {for (final u in units) if (asStr(u['topic']) != 'Other questions') _subj(u)};
  if (placed.isEmpty) return stored.toList();
  return [
    for (final u in units)
      if (placed.contains(_subj(u)))
        // A subject without a list of its own comes under one heading, "Topics": the app's own headings are better
        {...u, 'topic': _named(u), if (_loose(u)) ...{'unit_key': '', 'unit_label': ''}},
    ...stored.where((t) => !placed.contains(_subj(t))),
  ];
}

bool _loose(Map<String, dynamic> u) => asStr(u['unit_key']).endsWith(':all');

String _named(Map<String, dynamic> u) {
  final name = asStr(u['topic']), code = asStr(u['syllabus_code']);
  return code.isNotEmpty && syllabusCode('$code $name').isNotEmpty ? '$code $name' : name;
}

/// A topic of the course as it is now: not of a previous syllabus, and not one of the two catch-all rows.
bool isCourseTopic(Map<String, dynamic> t) =>
    !asBool(t['previous']) && !(asStr(t['filter_key']).isNotEmpty && (asStr(t['topic']) == 'Mixed subtopics' || asStr(t['topic']) == 'Other questions'));

/// What to work on next: the weakest topics practised so far, then those not started, in syllabus order.
List<Map<String, dynamic>> focusTopics(Map<String, dynamic> data) {
  final recs = asList(data['recommendations']).map(asMap).where((t) => asStr(t['topic']).isNotEmpty).toList();
  final listed = [for (final t in syllabusTopics(data)) if (asStr(t['filter_key']).isNotEmpty) t];
  if (listed.isEmpty) return recs;
  final placed = {for (final t in listed) _subj(t)};
  final now = [for (final t in listed) if (!asBool(t['previous']) && asStr(t['topic']) != 'Other questions') t];
  double pct(Map<String, dynamic> t) => asDoubleOrNull(t['mastery_pct']) ?? 100;
  final weak = now.where((t) => asInt(t['attempted']) > 0 && pct(t) < 75).toList()..sort((a, b) => pct(a).compareTo(pct(b)));
  final fresh = now.where((t) => asInt(t['attempted']) == 0 && asStr(t['topic']) != 'Mixed subtopics');
  return [...weak, ...fresh, ...recs.where((t) => !placed.contains(_subj(t)))];
}

/// The question list of a topic row.
BankRequest topicRequest(Map<String, dynamic> t, {String sort = 'weakest'}) {
  final key = asStr(t['filter_key']), name = asStr(t['topic']);
  return BankRequest(subject: asStr(t['subject_name'], asStr(t['subject'])), topic: key.isEmpty ? name : key, topicName: key.isEmpty ? '' : name, sort: sort);
}

/// One heading of the syllabus (A Space, time and motion) with everything under it, for the subject cards.
class SyllabusUnit {
  final String key; // the question list's filter
  final String label;
  final int order;
  int count = 0;
  int attempted = 0;
  int topics = 0;
  int seen = 0;
  double _sum = 0;
  int _weight = 0;
  SyllabusUnit(this.key, this.label, this.order);
  double? get pct => _weight == 0 ? null : _sum / _weight;
}

/// The headings of [subject] on its current syllabus, or on the previous one. Null when the subject has no such list.
List<SyllabusUnit>? syllabusUnits(List<Map<String, dynamic>> units, String subject, {bool previous = false}) {
  final want = _subj({'subject': subject});
  final by = <String, SyllabusUnit>{};
  for (final u in units) {
    final id = asStr(u['unit_key']);
    if (id.isEmpty || asBool(u['previous']) != previous || _subj(u) != want || _loose(u)) continue;
    final g = by.putIfAbsent(
        id, () => SyllabusUnit('u:${id.replaceFirst('prev:', '')}', asStr(u['unit_label']).replaceFirst(' (previous syllabus)', ''), asInt(u['unit_order'])));
    final tried = asInt(u['attempted']);
    if (asStr(u['topic']) != 'Mixed subtopics' && asStr(u['topic']) != 'Other questions') {
      g.topics++;
      if (tried > 0) g.seen++;
    }
    g.count = u['unit_listed'] != null ? asInt(u['unit_listed']) : g.count + asInt(u['total_questions']);
    g.attempted += tried;
    final m = asDoubleOrNull(u['mastery_pct']);
    if (tried > 0 && m != null) {
      g._sum += m * tried;
      g._weight += tried;
    }
  }
  final out = by.values.toList()..sort((a, b) => a.order.compareTo(b.order));
  return out.any((g) => g.label != 'Other questions') ? out : null;
}
