import '../widgets/common.dart';
import 'api.dart';

/// The website's topic list (`topic_tree` of `/api/bank` and the pack preview): subjects, their syllabuses (current
/// first), topics in guide order and subtopics, each with a count. Picked by keys such as `u:phys-2025:A.1`, sent in
/// the same `topics` parameter as stored topic names.
class TopicNode {
  final String key, code, name;
  final int count;
  final bool hl, mixed;
  final List<TopicNode> subs;
  const TopicNode({required this.key, this.code = '', this.name = '', this.count = 0, this.hl = false, this.mixed = false, this.subs = const []});

  factory TopicNode.from(Map<String, dynamic> m) => TopicNode(
        key: asStr(m['key']),
        code: asStr(m['code']),
        name: asStr(m['name']),
        count: asInt(m['count']),
        hl: asBool(m['hl']),
        mixed: asBool(m['mixed']),
        subs: [for (final s in asList(m['subs'])) TopicNode.from(asMap(s))],
      );

  String get title => code.isEmpty ? name : '$code $name';

  /// A single subtopic holding every question of its topic adds nothing: the topic row is enough.
  List<TopicNode> shownSubs(Set<String> selected) =>
      subs.length == 1 && !subs.first.mixed && subs.first.count == count && !selected.contains(subs.first.key) ? const [] : subs;
}

class Syllabus {
  final String key, label, note;
  final bool current;
  final int count;
  final List<TopicNode> topics;
  const Syllabus({required this.key, this.label = '', this.note = '', this.current = true, this.count = 0, this.topics = const []});
}

class TopicSubject {
  final String subject;
  final List<Syllabus> syllabi;
  const TopicSubject(this.subject, this.syllabi);
}

bool isTopicKey(String v) => v.startsWith('u:') && v.length > 2;

/// Empty from a server without the list, and offline.
List<TopicSubject> readTopicTree(dynamic raw) => [
      for (final s in asList(raw).map(asMap))
        TopicSubject(asStr(s['subject']), [
          for (final y in asList(s['syllabi']).map(asMap))
            Syllabus(
              key: asStr(y['key']),
              label: asStr(y['label']),
              note: asStr(y['note']),
              current: y['current'] == null || asBool(y['current']),
              count: asInt(y['count']),
              topics: [for (final t in asList(y['topics'])) TopicNode.from(asMap(t))],
            ),
        ]),
    ];

/// What each key reads as, the same words as on the website.
Map<String, String> topicTreeLabels(List<TopicSubject> tree) {
  final out = <String, String>{};
  for (final s in tree) {
    for (final y in s.syllabi) {
      out[y.key] = '${shortSubject(s.subject)} · ${y.label.toLowerCase()}';
      for (final t in y.topics) {
        out[t.key] = y.current ? t.title : '${t.name} (previous syllabus)';
        for (final x in t.subs) {
          out[x.key] = x.mixed ? '${t.title}: mixed subtopics' : x.title;
        }
      }
    }
  }
  return out;
}

/// Picks or unpicks one key. A topic and its own subtopics, or a whole syllabus and its topics, are never both picked.
Set<String> toggleTopic(Set<String> selected, String key, List<TopicSubject> tree) {
  final out = {...selected};
  if (out.remove(key)) return out;
  out.add(key);
  for (final s in tree) {
    for (final y in s.syllabi) {
      if (key != y.key && !key.startsWith('${y.key}:')) continue;
      if (key != y.key) out.remove(y.key);
      for (final t in y.topics) {
        if (key == y.key) out.remove(t.key);
        if (key == y.key || key == t.key) {
          for (final x in t.subs) {
            out.remove(x.key);
          }
        } else if (t.subs.any((x) => x.key == key)) {
          out.remove(t.key);
        }
      }
    }
  }
  return out;
}

String _plain(String name) =>
    name.replaceAll(RegExp(r'\s*[\[(](?:SL|HL|AHL)[\])]', caseSensitive: false), '').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

/// Topic names saved before the fixed list, for those that name exactly one topic of a current syllabus.
/// The others are left out of the result and stay as they are.
Map<String, String> savedTopicKeys(Iterable<String> picked, List<TopicSubject> tree) {
  final out = <String, String>{};
  for (final raw in picked) {
    if (isTopicKey(raw)) continue;
    final want = _plain(raw);
    bool same(TopicNode n) => !n.mixed && n.name != 'Other questions' && (_plain(n.name) == want || _plain(n.title) == want);
    final topics = <String>{}, subs = <String>{};
    for (final s in tree) {
      for (final y in s.syllabi.where((y) => y.current)) {
        for (final t in y.topics) {
          if (same(t)) topics.add(t.key);
          // a subtopic named like its topic is the topic
          if (!same(t)) subs.addAll(t.subs.where(same).map((x) => x.key));
        }
      }
    }
    final found = {...topics, ...subs};
    if (found.length == 1) out[raw] = found.first;
  }
  return out;
}

/// Offline: whether a downloaded question belongs to a picked key. [label] is what the key reads as. Questions
/// downloaded before the fixed list carry only stored [names] (lower case).
bool questionHasTopicKey(Map<String, dynamic> q, String key, String label, Set<String> names) {
  final unit = asMap(q['unit']);
  final at = asStr(unit['key']), sub = asStr(unit['sub_key']);
  var name = label.replaceFirst(RegExp(r'(?: \(previous syllabus\)|: mixed subtopics)$'), '').trim();
  if (at.isNotEmpty) {
    if (key == at || key == sub) return true;
    if (key.split(':').length == 2) return at.startsWith('$key:');
    if (key.endsWith('~')) return at == key.substring(0, key.length - 1) && sub.isEmpty;
    return asList(unit['more']).contains(name);
  }
  if (names.contains(name.toLowerCase())) return true;
  final space = name.indexOf(' ');
  return space > 0 && name.substring(0, space).contains(RegExp(r'\d')) && names.contains(name.substring(space + 1).toLowerCase());
}
