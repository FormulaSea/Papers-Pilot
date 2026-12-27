import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

/// The Class page's data: homework from the question bank and files, for a teacher and their students.
/// Server: /api/classes (class_space.py and class_work.py of the website).

/// Whether there is a class page to offer, and how much waits on it.
class ClassInfo {
  final bool show;
  final bool teaches;
  final int todo;
  final List<String> names;
  const ClassInfo({this.show = false, this.teaches = false, this.todo = 0, this.names = const []});

  static ClassInfo of(List<Map<String, dynamic>> classes, List<Map<String, dynamic>> rooms, {required bool mayMake, DateTime? now}) => ClassInfo(
        show: classes.isNotEmpty || mayMake,
        teaches: classes.any((c) => c['role'] == 'teacher'),
        todo: rooms.fold(0, (n, r) => n + waitingIn(r, now: now)),
        names: [for (final c in classes) asStr(c['name'])],
      );

  /// Homework to do, or for a teacher homework with answers to mark.
  static int waitingIn(Map<String, dynamic> room, {DateTime? now}) {
    final since = (now ?? DateTime.now()).subtract(const Duration(days: 21));
    return asList(room['homework']).map(asMap).fold(0, (n, h) {
      if (room['role'] == 'teacher') return n + asInt(h['to_mark']);
      final due = DateTime.tryParse(asStr(h['due']));
      return n + (asStr(h['handed']).isEmpty && due != null && due.isAfter(since) ? 1 : 0);
    });
  }

  static Future<ClassInfo> load(Api api) async {
    final d = asMap(await api.get('/api/classes'));
    final classes = asList(d['classes']).map(asMap).toList();
    final rooms = await Future.wait([for (final c in classes) api.get('/api/classes/${c['id']}/room').then(asMap)]);
    return of(classes, rooms, mayMake: asBool(d['may_make']));
  }
}

String many(int n, String one, [String? more]) => '$n ${n == 1 ? one : more ?? '${one}s'}';

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Mon 4 Jan" on this phone's clock.
String classDay(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? '' : '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
}

String classDayTime(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? '' : '${classDay(iso)}, ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

bool classDue(String iso) {
  final d = DateTime.tryParse(iso);
  return d != null && !DateTime.now().isBefore(d);
}

String dueLine(String iso) => classDue(iso) ? 'Was due ${classDay(iso)}' : 'Due ${classDayTime(iso)}';

/// The marks of a question when the site is sure of them, else 0: the teacher types what is printed.
int knownMarks(Question q) =>
    q.isMcq || q.paper.toLowerCase().contains('paper 1a') ? 1 : (q.marksVerified && q.marks > 0 ? q.marks : 0);

/// Mean marks for question [n] among those who handed in and were marked.
double? averageMarks(List<Map<String, dynamic>> people, int n) {
  final got = [
    for (final p in people)
      if (asStr(p['handed']).isNotEmpty && asList(p['marks']).length > n && asList(p['marks'])[n] != null) asInt(asList(p['marks'])[n])
  ];
  return got.isEmpty ? null : got.reduce((a, b) => a + b) / got.length;
}

typedef Answers = Map<String, Map<String, dynamic>>;

Answers readAnswers(dynamic raw) => {
      if (raw is Map)
        for (final e in raw.entries)
          if (e.value is Map) '${e.key}': Map<String, dynamic>.from(e.value as Map)
    };

/// The same answers, whatever their order and however the server trimmed them.
bool sameAnswers(Answers a, Answers b) {
  String line(Map<String, dynamic> x) => '${asStr(x['pick'])}|${asBool(x['paper'])}|${asStr(x['text']).trim()}';
  return a.length == b.length && a.entries.every((e) => b[e.key] != null && line(b[e.key]!) == line(e.value));
}

/// Homework written on this phone that the server does not have yet, one entry per homework and account.
class HomeworkDrafts {
  static String _prefix(int user) => 'pp_homework_u${user}_';

  static Future<Map<String, dynamic>?> read(int user, String wid) async {
    final raw = (await SharedPreferences.getInstance()).getString('${_prefix(user)}$wid');
    if (raw == null) return null;
    try {
      return asMap(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<void> keep(int user, String cid, String wid, int version, Answers answers) async =>
      (await SharedPreferences.getInstance())
          .setString('${_prefix(user)}$wid', jsonEncode({'class': cid, 'version': version, 'answers': answers}));

  static Future<void> drop(int user, String wid) async => (await SharedPreferences.getInstance()).remove('${_prefix(user)}$wid');

  static Future<void> forget(int user) async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith(_prefix(user))).toList()) {
      await p.remove(k);
    }
  }

  static Future<int> count(int user) async =>
      (await SharedPreferences.getInstance()).getKeys().where((k) => k.startsWith(_prefix(user))).length;

  /// Sends what waits. What the server refuses stays here until the homework is opened.
  static Future<void> send(Api api, int user) async {
    final p = await SharedPreferences.getInstance();
    for (final k in p.getKeys().where((k) => k.startsWith(_prefix(user))).toList()) {
      final wid = k.substring(_prefix(user).length);
      final d = await read(user, wid);
      if (d == null) continue;
      final sent = p.getString(k);
      try {
        await api.put('/api/classes/${d['class']}/homework/$wid/answers', {'answers': d['answers'], 'version': asInt(d['version'])});
        if (p.getString(k) == sent) await p.remove(k);
      } catch (_) {}
    }
  }
}

/// One homework while its student writes it: kept on this phone until the server has it.
class HomeworkWork extends ChangeNotifier {
  final Api api;
  final int user;
  final String cid;
  final String wid;
  int version;
  Answers answers;

  /// The answers on the server are not the ones this phone started from.
  final Future<void> Function(HomeworkWork work) onChangedElsewhere;

  HomeworkWork({
    required this.api,
    required this.user,
    required this.cid,
    required this.wid,
    required this.version,
    required Answers answers,
    required this.onChangedElsewhere,
  }) : answers = {...answers};

  static const pause = Duration(milliseconds: 900);
  static const again = Duration(seconds: 15);

  bool dirty = false;
  bool closed = false;
  String state = '';
  Timer? _timer;
  Future<void>? _saving;

  String get _path => '/api/classes/$cid/homework/$wid/answers';

  void _say(String s) {
    state = s;
    if (!closed) notifyListeners();
  }

  /// [value] null takes the answer away.
  void set(int n, Map<String, dynamic>? value) {
    if (value == null) {
      answers.remove('$n');
    } else {
      answers['$n'] = value;
    }
    changed();
  }

  void changed() {
    dirty = true;
    unawaited(HomeworkDrafts.keep(user, cid, wid, version, answers));
    _say('Saving…');
    _timer?.cancel();
    if (!closed) _timer = Timer(pause, save);
  }

  Future<void> save() async {
    _timer?.cancel();
    while (_saving != null) {
      await _saving;
    }
    if (!dirty) return;
    final done = _saving = _send();
    try {
      await done;
    } finally {
      _saving = null;
    }
  }

  Future<void> _send() async {
    dirty = false;
    _conflicted = false;
    try {
      final r = asMap(await api.put(_path, {'answers': answers, 'version': version}));
      version = asInt(r['version'], version);
      if (dirty) {
        await HomeworkDrafts.keep(user, cid, wid, version, answers);
      } else {
        await HomeworkDrafts.drop(user, wid);
        _say('Saved');
      }
    } on ApiException catch (e) {
      dirty = true; // it is still on this phone and comes back when the homework is opened
      if (closed) return;
      if (e.status == 409) {
        _conflicted = true;
        unawaited(onChangedElsewhere(this));
        return;
      }
      _say(e.offline ? 'Offline. Kept on this phone.' : 'Not saved yet. Kept on this phone.');
      if (e.status != 400 && e.status != 403 && e.status != 404) _timer = Timer(again, save);
    }
  }

  bool _conflicted = false;

  /// Hands in what is written now. The draft goes only once the server has it.
  Future<int> handIn() async {
    _timer?.cancel();
    while (_saving != null) {
      await _saving;
    }
    _timer?.cancel();
    if (_conflicted) {
      throw ApiException(409, 'This homework was changed on another device.');
    }
    try {
      final r = asMap(await api.put(_path, {'answers': answers, 'version': version, 'hand_in': true}));
      version = asInt(r['version'], version + 1);
    } catch (_) {
      dirty = true;
      rethrow;
    }
    dirty = false;
    await HomeworkDrafts.drop(user, wid);
    return version;
  }

  /// The page closes: one more try, and otherwise the draft stays.
  void close() {
    if (closed) return;
    closed = true;
    _timer?.cancel();
    if (dirty) unawaited(save());
    dispose();
  }
}
