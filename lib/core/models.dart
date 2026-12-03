import 'api.dart';

class SubjectPref {
  final String subject;
  final String level;
  SubjectPref(this.subject, this.level);
  Map<String, dynamic> toJson() => {'subject': subject, 'level': level};
}

class User {
  final int id;
  final String username;
  final String displayName;
  final String role;
  final bool isRootOwner;
  final String? avatar;
  final List<SubjectPref> subjects;

  User({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    required this.isRootOwner,
    required this.avatar,
    required this.subjects,
  });

  factory User.fromJson(dynamic j) {
    final m = asMap(j);
    return User(
      id: asInt(m['id']),
      username: asStr(m['username']),
      displayName: asStr(m['display_name']),
      role: asStr(m['role'], 'student'),
      isRootOwner: asBool(m['is_root_owner']),
      avatar: m['avatar'] == null ? null : asStr(m['avatar']),
      subjects: asList(m['my_subjects'])
          .map((e) => SubjectPref(asStr(asMap(e)['subject']), asStr(asMap(e)['level'], 'HL')))
          .where((s) => s.subject.isNotEmpty)
          .toList(),
    );
  }

  String get name => displayName.isNotEmpty ? displayName : username;
  String get initial => name.isEmpty ? 'U' : String.fromCharCode(name.runes.first).toUpperCase();
  bool get isAdmin => role == 'admin' || isRootOwner;
}

/// One past-paper question as the bank returns it.
class Question {
  final Map<String, dynamic> raw;
  Question(this.raw);

  int get id => asInt(raw['db_id']);
  String get sourceId => asStr(raw['source_id']);
  String get title => asStr(raw['title']);
  String get subject => asStr(raw['subject_name']);
  String get level => asStr(raw['level']);
  String get paper => asStr(raw['paper']);
  String get session => asStr(raw['session']);
  String get tz => asStr(raw['tz']);
  int get year => asInt(raw['year']);
  int get marks => asInt(raw['marks']);
  String get difficulty => asStr(raw['difficulty']);
  String get topic => asStr(raw['topic']);
  bool get isMcq => asBool(raw['is_mcq']);
  String get mcqAnswer => asStr(raw['mcq_answer']).trim().toUpperCase();
  String get text => asStr(raw['question_text']);
  String get answer => asStr(raw['answer_text']);
  List<String> get questionImages => asList(raw['question_urls']).map((e) => '$e').where((e) => e.isNotEmpty).toList();
  List<String> get markschemeImages => asList(raw['markscheme_urls']).map((e) => '$e').where((e) => e.isNotEmpty).toList();
  String get status => asStr(raw['mastery_status']);
  set status(String v) => raw['mastery_status'] = v;
  bool get bookmarked => asBool(raw['is_bookmarked']);
  set bookmarked(bool v) => raw['is_bookmarked'] = v;
  String get userNotes => asStr(raw['user_notes']);
  set userNotes(String v) => raw['user_notes'] = v;
  List<String> get errorTags => asList(raw['error_tags']).map((e) => '$e').toList();
  set errorTags(List<String> v) => raw['error_tags'] = v;
  int get attempts => asInt(raw['attempts_count']);

  /// "May 2025 · Paper 1 · TZ2"
  String get sourceLine {
    final parts = <String>[];
    if (session.isNotEmpty) {
      parts.add(session);
    } else if (year > 0) {
      parts.add('$year');
    }
    if (paper.isNotEmpty) parts.add(paper);
    if (tz.isNotEmpty) parts.add(tz);
    return parts.join(' · ');
  }

  String get shortTitle {
    final t = title;
    final i = t.indexOf('—');
    return i > 0 ? t.substring(i + 1).trim() : t;
  }
}

class Note {
  final Map<String, dynamic> raw;
  Note(this.raw);
  int get id => asInt(raw['id']);
  String get subject => asStr(raw['subject_name']);
  String get level => asStr(raw['level']);
  String get unit => asStr(raw['unit_name']);
  String get code => asStr(raw['syllabus_code']);
  String get title => asStr(raw['title']);
  String get topic => asStr(raw['topic']);
  bool get hasPdf => asBool(raw['has_pdf']);
  String get html => asStr(raw['content_html']);
}

class Pack {
  final Map<String, dynamic> raw;
  Pack(this.raw);
  int get id => asInt(raw['id']);
  String get name => asStr(raw['pack_title'], asStr(raw['name'], 'Practice pack'));
  int get count => asInt(raw['question_count'], asInt(raw['q_count']));
  int get marks => asInt(raw['total_marks']);
  List<int> get questionIds => asList(raw['question_ids']).map((e) => asInt(e)).toList();
}

/// Error tags offered after a Partial / Review mark (same list as the website).
const List<String> kErrorTags = [
  'Concept gap',
  'Calculation slip',
  'Misread question',
  'Units / sig figs',
  'Algebra / Sign',
  'Time Pressure',
];
