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
  final Map<String, dynamic> uiPrefs;
  final Map<String, dynamic> raw;

  User({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    required this.isRootOwner,
    required this.avatar,
    required this.subjects,
    this.uiPrefs = const {},
    this.raw = const {},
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
      uiPrefs: asMap(m['ui_prefs']),
      raw: Map<String, dynamic>.from(m),
    );
  }

  Map<String, dynamic> toJson() => {
        ...raw,
        'id': id,
        'username': username,
        'display_name': displayName,
        'role': role,
        'is_root_owner': isRootOwner,
        'avatar': avatar,
        'my_subjects': subjects.map((s) => s.toJson()).toList(),
        'ui_prefs': uiPrefs,
      };

  User copyWith({
    String? displayName,
    String? username,
    String? avatar,
    bool clearAvatar = false,
    List<SubjectPref>? subjects,
    Map<String, dynamic>? uiPrefs,
  }) {
    final nextAvatar = clearAvatar ? null : (avatar ?? this.avatar);
    final nextUi = uiPrefs ?? this.uiPrefs;
    return User(
      id: id,
      username: username ?? this.username,
      displayName: displayName ?? this.displayName,
      role: role,
      isRootOwner: isRootOwner,
      avatar: nextAvatar,
      subjects: subjects ?? this.subjects,
      uiPrefs: nextUi,
      raw: {
        ...raw,
        'username': username ?? this.username,
        'display_name': displayName ?? this.displayName,
        'avatar': nextAvatar,
        'ui_prefs': nextUi,
      },
    );
  }

  /// Which version of the student's own photo the account has; null when it has none.
  String? get photo => asStr(raw['photo']).isEmpty ? null : asStr(raw['photo']);

  /// The same student with this [photo], or none.
  User withPhoto(String? photo) => User.fromJson({...toJson(), 'photo': photo});

  String get name => displayName.isNotEmpty ? displayName : username;
  String get initial => name.isEmpty ? 'U' : String.fromCharCode(name.runes.first).toUpperCase();
  bool get isAdmin => role == 'admin' || isRootOwner;
}

/// A filter can name several values, comma-joined as the server takes them. None means all.
const pickValues = {
  'paper': ['Paper 1', 'Paper 2', 'Paper 3'],
  'difficulty': ['easy', 'medium', 'hard', 'unrated'],
  'status': ['unseen', 'mistakes', 'correct'],
};

List<String> filterValues(String v) => [for (final x in v.split(',')) if (x.trim().isNotEmpty) x.trim()];

/// [cur] with [val] switched on or off. Every known value on is the same as none.
String pickToggled(String key, String cur, String val) {
  final on = filterValues(cur).toSet();
  if (!on.remove(val)) on.add(val);
  final known = pickValues[key]!;
  if (known.every(on.contains)) on.removeAll(known);
  return [...known.where(on.contains), ...on.where((v) => !known.contains(v))].join(',');
}

/// One past-paper question as the bank returns it.
class Question {
  final Map<String, dynamic> raw;
  Question(this.raw);

  int get id => asInt(raw['db_id'], asInt(raw['id']));
  String get source => asStr(raw['source']);
  String get sourceId => asStr(raw['source_id']);
  String get contentHash => asStr(raw['content_hash']);
  String get title => asStr(raw['title']);

  /// Stable question identity across catalog rebuilds (matches backend `question_key`).
  String get stableKey {
    if (source.isNotEmpty && sourceId.isNotEmpty) return '$source::$sourceId';
    if (contentHash.isNotEmpty) return 'hash::$contentHash';
    if (title.isNotEmpty) return 'title::$title';
    return 'qid:$id';
  }
  String get subject => asStr(raw['subject_name']);
  String get level => asStr(raw['level']);
  String get paper => asStr(raw['paper']);
  String get session => asStr(raw['session']);
  String get tz => asStr(raw['tz']);
  int get year => asInt(raw['year']);
  int get marks => asInt(raw['marks']);

  /// Marks the student gave themselves for Partly in this sitting.
  int? partMarks;
  bool get marksVerified => raw['marks_verified'] == null ? true : asBool(raw['marks_verified']);
  /// From students' results, '' while unrated. Not raw['difficulty']: copies saved by older versions hold a guess there.
  String get difficulty => asStr(raw['rating']);
  double? get difficultyScore => asDoubleOrNull(raw['difficulty_score']);
  String get topic => asStr(raw['topic'])
      .replaceAllMapped(RegExp(r'(\s*\[(?:SL|HL|AHL)\])(?:\s*\[(?:SL|HL|AHL)\])+', caseSensitive: false), (m) => m[1]!)
      .trim();

  /// The name the website shows: its subtopic or topic when the server sent one, else the stored [topic].
  String get topicName {
    final u = asMap(raw['unit']);
    final sub = asStr(u['sub']), main = asStr(u['topic']);
    return sub.isNotEmpty ? sub : (main.isNotEmpty ? main : topic);
  }

  bool get isMcq => asBool(raw['is_mcq']);

  /// Structured content of a Studylantern original (stem, figure, parts, options, markscheme), or null for a
  /// scanned past-paper question. Same test as the website's ppHasRich.
  Map<String, dynamic>? get content {
    final c = raw['content'];
    if (c is Map && c['stem'] is List) return asMap(c);
    return null;
  }

  bool get hasRich => content != null;

  /// "Studylantern original" for questions written for the site; '' for past-paper questions.
  String get origin => asStr(raw['origin']);
  String get mcqAnswer => asStr(raw['mcq_answer']).trim().toUpperCase();
  String get text {
    final q = asStr(raw['question_text']);
    if (q.isNotEmpty) return q;
    return asStr(raw['reconstructed_text']);
  }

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
  int get wrongCount => asInt(raw['wrong_count']);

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
  String get topic => asStr(raw['topic'])
      .replaceAllMapped(RegExp(r'(\s*\[(?:SL|HL|AHL)\])(?:\s*\[(?:SL|HL|AHL)\])+', caseSensitive: false), (m) => m[1]!)
      .trim();
  bool get hasPdf => asBool(raw['has_pdf']);
  String get pdfSha256 => asStr(raw['pdf_sha256']).trim().toLowerCase();
  String get html => asStr(raw['content_html']);
  List<Map<String, dynamic>> get keyTerms => asList(raw['key_terms']).map((e) => asMap(e)).toList();
}

class Pack {
  final Map<String, dynamic> raw;
  Pack(this.raw);
  int get id => asInt(raw['id']);
  String get name => asStr(raw['pack_title'], asStr(raw['name'], 'Practice pack'));
  int get count => asInt(raw['question_count'], asInt(raw['q_count']));
  int get marks => asInt(raw['total_marks']);
  List<int> get questionIds => asList(raw['question_ids']).map((e) => asInt(e)).toList();
  String get theme => asStr(raw['theme'], 'classic');
  String get dotStyle => asStr(raw['dot_style'], 'dot_grid');
  String get studentName => asStr(raw['student_name']);
  bool get includeWorkingSpace => raw['include_working_space'] == null ? true : asBool(raw['include_working_space']);
  bool get linkContinuationPages => raw['link_continuation_pages'] == null ? true : asBool(raw['link_continuation_pages']);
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

/// A note counts as read once its last page was reached; until then it is started.
bool noteFinished(Map<String, dynamic> read) => asInt(read['page_count']) <= 1 || asInt(read['max_page']) >= asInt(read['page_count']);
