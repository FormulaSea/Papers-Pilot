import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:path_provider/path_provider.dart';

import '../config.dart';
import 'api.dart';
import 'bank_filters.dart';
import 'models.dart';
import 'topic_tree.dart';

const int _kLargeJsonChars = 32768;
dynamic _decodeJsonString(String raw) => jsonDecode(raw);

Future<dynamic> _decodeJsonOffMain(String raw) =>
    raw.length >= _kLargeJsonChars ? compute(_decodeJsonString, raw) : Future<dynamic>.value(jsonDecode(raw));

/// Metadata for a Practice Pack PDF generated on-device.
class LocalPackPdf {
  final String id;
  final String title;
  final String palette;
  final int questionCount;
  final int totalMarks;
  final int sizeBytes;
  final DateTime createdAt;
  final String filePath;

  const LocalPackPdf({
    required this.id,
    required this.title,
    required this.palette,
    required this.questionCount,
    required this.totalMarks,
    required this.sizeBytes,
    required this.createdAt,
    required this.filePath,
  });

  factory LocalPackPdf.fromJson(Map<String, dynamic> m) => LocalPackPdf(
        id: '${m['id'] ?? ''}',
        title: '${m['title'] ?? 'Practice Pack'}',
        palette: '${m['palette'] ?? 'classic'}',
        questionCount: (m['question_count'] as num?)?.toInt() ?? 0,
        totalMarks: (m['total_marks'] as num?)?.toInt() ?? 0,
        sizeBytes: (m['size_bytes'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.tryParse('${m['created_at'] ?? ''}') ?? DateTime.now(),
        filePath: '${m['file_path'] ?? ''}',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'palette': palette,
        'question_count': questionCount,
        'total_marks': totalMarks,
        'size_bytes': sizeBytes,
        'created_at': createdAt.toIso8601String(),
        'file_path': filePath,
      };
}

/// Queued mutation waiting to sync when connectivity returns.
///
/// `attempts`, `firstFailedAt` and `retryAt` track server-side failures (5xx/408/429) of this entry only.
/// They are optional in the JSON so outbox files written by older builds still load.
class OutboxEntry {
  final String id;
  final String method; // POST | PUT | PATCH | DELETE
  final String path;
  final Map<String, dynamic>? body;
  final String dedupeKey;
  final DateTime createdAt;
  final int attempts;
  final DateTime? firstFailedAt;
  final DateTime? retryAt;

  /// Bumped when a queued fresh attempt absorbs a later update, so a drain that already sent the old body can tell.
  final int rev;

  /// Sent as the `Idempotency-Key` header on every replay, so a retry after a timeout cannot write twice.
  /// Null on entries queued before this existed (they replay without it).
  final String? idempotencyKey;

  const OutboxEntry({
    required this.id,
    required this.method,
    required this.path,
    this.body,
    required this.dedupeKey,
    required this.createdAt,
    this.attempts = 0,
    this.firstFailedAt,
    this.retryAt,
    this.rev = 0,
    this.idempotencyKey,
  });

  /// Requests that target the same resource; a failing entry blocks later ones for the same target.
  String get target => '${method.toUpperCase()} $path';

  bool isDue(DateTime now) => retryAt == null || !retryAt!.isAfter(now);

  OutboxEntry copyWith({Map<String, dynamic>? body, int? attempts, DateTime? firstFailedAt, DateTime? retryAt, int? rev}) => OutboxEntry(
        id: id,
        method: method,
        path: path,
        body: body ?? this.body,
        dedupeKey: dedupeKey,
        createdAt: createdAt,
        attempts: attempts ?? this.attempts,
        firstFailedAt: firstFailedAt ?? this.firstFailedAt,
        retryAt: retryAt ?? this.retryAt,
        rev: rev ?? this.rev,
        idempotencyKey: idempotencyKey,
      );

  /// Same request with fresh retry counters (used when the user retries dead-lettered changes).
  OutboxEntry resetCounters() => OutboxEntry(
        id: id,
        method: method,
        path: path,
        body: body,
        dedupeKey: dedupeKey,
        createdAt: createdAt,
        rev: rev,
        idempotencyKey: idempotencyKey,
      );

  factory OutboxEntry.fromJson(Map<String, dynamic> m) => OutboxEntry(
        id: '${m['id'] ?? ''}',
        method: '${m['method'] ?? 'POST'}',
        path: '${m['path'] ?? ''}',
        body: m['body'] is Map ? Map<String, dynamic>.from(m['body'] as Map) : null,
        dedupeKey: '${m['dedupe_key'] ?? ''}',
        createdAt: DateTime.tryParse('${m['created_at'] ?? ''}') ?? DateTime.now(),
        attempts: (m['attempts'] as num?)?.toInt() ?? 0,
        firstFailedAt: DateTime.tryParse('${m['first_failed_at'] ?? ''}'),
        retryAt: DateTime.tryParse('${m['retry_at'] ?? ''}'),
        rev: (m['rev'] as num?)?.toInt() ?? 0,
        idempotencyKey: (m['idem_key'] is String && (m['idem_key'] as String).isNotEmpty) ? m['idem_key'] as String : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'method': method,
        'path': path,
        'body': body,
        'dedupe_key': dedupeKey,
        'created_at': createdAt.toUtc().toIso8601String(),
        if (attempts > 0) 'attempts': attempts,
        // UTC with offset so a timezone or DST change cannot shift the age of a change, back-off or the 24 h rule. Old values without an
        // offset parse as local time, which is what they were written in.
        if (firstFailedAt != null) 'first_failed_at': firstFailedAt!.toUtc().toIso8601String(),
        if (retryAt != null) 'retry_at': retryAt!.toUtc().toIso8601String(),
        if (rev > 0) 'rev': rev,
        if (idempotencyKey != null) 'idem_key': idempotencyKey,
      };
}

/// Metadata describing the user's downloaded offline content.
class OfflineVaultMeta {
  final DateTime? downloadedAt;
  final List<String> subjects;
  final List<String> pinnedSubjects;
  final int questionCount;
  final int noteCount;
  final int pdfCount;
  final int conceptCount;
  final int mediaCount;
  final bool complete;
  final String downloadTier; // '', 'quick', 'full'

  const OfflineVaultMeta({
    this.downloadedAt,
    this.subjects = const [],
    this.pinnedSubjects = const [],
    this.questionCount = 0,
    this.noteCount = 0,
    this.pdfCount = 0,
    this.conceptCount = 0,
    this.mediaCount = 0,
    this.complete = false,
    this.downloadTier = '',
  });

  bool get hasData => questionCount > 0 || noteCount > 0 || conceptCount > 0 || pdfCount > 0;
  bool get hasQuickOrFull => downloadTier == 'quick' || downloadTier == 'full' || complete || hasData;

  factory OfflineVaultMeta.fromJson(Map<String, dynamic> m) {
    final comp = m['complete'] == true;
    final qCnt = (m['question_count'] as num?)?.toInt() ?? 0;
    final nCnt = (m['note_count'] as num?)?.toInt() ?? 0;
    final pCnt = (m['pdf_count'] as num?)?.toInt() ?? 0;
    final cCnt = (m['concept_count'] as num?)?.toInt() ?? 0;
    final rawTier = '${m['download_tier'] ?? ''}'.trim().toLowerCase();
    final tier = rawTier.isNotEmpty
        ? rawTier
        : (comp ? 'full' : ((qCnt > 0 || nCnt > 0 || pCnt > 0 || cCnt > 0) ? 'quick' : ''));
    return OfflineVaultMeta(
      downloadedAt: DateTime.tryParse('${m['downloaded_at'] ?? ''}'),
      subjects: (m['subjects'] is List) ? (m['subjects'] as List).map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [],
      pinnedSubjects:
          (m['pinned_subjects'] is List) ? (m['pinned_subjects'] as List).map((e) => '$e').where((e) => e.isNotEmpty).toList() : const [],
      questionCount: qCnt,
      noteCount: nCnt,
      pdfCount: pCnt,
      conceptCount: cCnt,
      mediaCount: (m['media_count'] as num?)?.toInt() ?? 0,
      complete: comp,
      downloadTier: tier,
    );
  }

  Map<String, dynamic> toJson() => {
        'downloaded_at': downloadedAt?.toIso8601String(),
        'subjects': subjects,
        'pinned_subjects': pinnedSubjects,
        'question_count': questionCount,
        'note_count': noteCount,
        'pdf_count': pdfCount,
        'concept_count': conceptCount,
        'media_count': mediaCount,
        'complete': complete,
        'download_tier': downloadTier,
      };
}

/// User-isolated offline storage:
/// - Per-user JSON SWR cache (`pp_cache/<uid>/...`)
/// - Per-user persistent Full Offline Study Vault (`pp_vault/<uid>/...`)
/// - Per-user offline write outbox (`pp_outbox/<uid>.json`)
/// - Per-user locally generated Practice Pack PDFs (`pp_packs/<uid>/...`)
/// - Bounded disk cache for immutable question/note images (`pp_img_cache/`)
class OfflineStore {
  OfflineStore._();
  static final OfflineStore instance = OfflineStore._();

  /// 'attempt' after an answered question is recorded, 'home' after a fresh /api/home is saved.
  /// The notification service listens, to stop today's streak alerts once the streak is locked.
  final StreamController<String> _progress = StreamController<String>.broadcast();
  Stream<String> get progressEvents => _progress.stream;

  String _scope = 'anon';
  String get userScope => _scope;
  Directory? _supportDir;
  Directory? _docDir;
  Directory? _tempDir;
  final Map<String, dynamic> _memJson = {};
  List<Map<String, dynamic>>? _memVaultQuestions;
  List<Map<String, dynamic>>? _memVaultConcepts;
  List<Map<String, dynamic>>? _memVaultNotes;
  List<Map<String, dynamic>>? _memLocalAttempts;
  OfflineVaultMeta? _memVaultMeta;

  /// Optional test hook so unit tests can run without platform channels.
  void configureTestDirectories(Directory base) {
    _outboxLock = Future.value(); // the last test's lock belongs to its own (stopped) clock
    _supportDir = Directory('${base.path}/support')..createSync(recursive: true);
    _docDir = Directory('${base.path}/docs')..createSync(recursive: true);
    _tempDir = Directory('${base.path}/temp')..createSync(recursive: true);
  }

  /// User ids that own data already on disk, read from the `u_<id>` scope names used by the
  /// cache, outbox, vault and downloaded packs. Lets sign-in detect a previous owner even when
  /// no preference marker survived (devices hit by the pre-fix sign-out bug).
  Future<Set<int>> diskOwnerIds() async {
    final ids = <int>{};
    void add(String name) {
      final m = RegExp(r'^u_(\d+)(?:\.dead)?(?:\.json)?$').firstMatch(name);
      final id = m == null ? null : int.tryParse(m.group(1)!);
      if (id != null && id > 0) ids.add(id);
    }

    try {
      final sup = (await _support()).path;
      final docs = (await _docs()).path;
      for (final base in ['$sup/pp_cache', '$sup/pp_vault', '$sup/pp_outbox', '$docs/pp_packs']) {
        final d = Directory(base);
        if (!await d.exists()) continue;
        await for (final e in d.list()) {
          // Empty scope dirs carry no data (only created on access); ignore them.
          if (e is Directory && await e.list().isEmpty) continue;
          if (e is File && await e.length() <= 2) continue; // "[]"
          add(e.uri.pathSegments.where((x) => x.isNotEmpty).last);
        }
      }
    } catch (_) {}
    return ids;
  }

  /// The student whose sign-in just ended by itself. What they were still doing is kept for their next sign-in.
  String _endedScope = 'anon';

  void sessionEnded() {
    if (_scope == 'anon') return; // said once already
    final last = _scope;
    setUserScope(null);
    _endedScope = last;
  }

  void setUserScope(int? userId) {
    _endedScope = 'anon';
    final next = (userId != null && userId > 0) ? 'u_$userId' : 'anon';
    if (_scope != next) {
      _scope = next;
      _memJson.clear();
      _memVaultQuestions = null;
      _memVaultConcepts = null;
      _memVaultNotes = null;
      _memLocalAttempts = null;
      _memVaultMeta = null;
    }
  }

  Future<Directory> _support() async => _supportDir ??= await getApplicationSupportDirectory();
  Future<Directory> _docs() async => _docDir ??= await getApplicationDocumentsDirectory();
  Future<Directory> _temp() async => _tempDir ??= await getTemporaryDirectory();

  static String _hashKey(String raw) => sha256.convert(utf8.encode(raw)).toString().substring(0, 32);

  /// Crash-safe POSIX atomic file write (write temp + flush + atomic rename).
  /// Prevents 0-byte or half-written JSON/outbox/vault files if the OS kills the app or battery dies.
  static Future<void> _atomicWriteBytes(File target, Uint8List bytes) async {
    final parent = target.parent;
    if (!await parent.exists()) await parent.create(recursive: true);
    final tmp = File('${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static Future<void> _atomicWriteString(File target, String content) =>
      _atomicWriteBytes(target, Uint8List.fromList(utf8.encode(content)));

  // ---------- Per-user JSON SWR Cache ----------
  Future<File> _jsonFile(String key) async {
    final dir = Directory('${(await _support()).path}/pp_cache/$_scope');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/${_hashKey(key)}.json');
  }

  Future<dynamic> readJson(String key) async {
    if (_scope == 'anon') return null;
    if (_memJson.containsKey(key)) return _memJson[key];
    try {
      final f = await _jsonFile(key);
      if (!await f.exists()) return null;
      final rawStr = await f.readAsString();
      final decoded = await _decodeJsonOffMain(rawStr);
      _memJson[key] = decoded;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeJson(String key, dynamic value) async {
    if (_scope == 'anon') return;
    _memJson[key] = value;
    try {
      final f = await _jsonFile(key);
      await _atomicWriteString(f, jsonEncode(value));
    } catch (_) {}
    if (key == 'home') _progress.add('home');
  }

  /// Where a PDF of a class is kept once it was opened. Its id never gets other contents.
  Future<File> classFile(String id) async {
    final dir = Directory('${(await _support()).path}/pp_cache/class_files_$_scope');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/$id.pdf');
  }

  // ---------- Per-user Write Outbox ----------
  Future<File> _outboxFile([String? scope]) async {
    final dir = Directory('${(await _support()).path}/pp_outbox');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/${scope ?? _scope}.json');
  }

  Future<void> _outboxLock = Future.value();

  /// Changes to the waiting list, one after another. [fn] gets the student it was asked for: by the time it runs, or
  /// while it reads, somebody else may have signed in.
  Future<T> _withOutboxLock<T>(Future<T> Function(String sc) fn) {
    final asked = _scope;
    final completer = Completer<T>();
    _outboxLock = _outboxLock.then((_) async {
      try {
        completer.complete(await fn(asked));
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<List<OutboxEntry>> readOutbox({String? scope}) async {
    if ((scope ?? _scope) == 'anon') return const [];
    final held = _unstoredOutbox[scope ?? _scope];
    if (held != null) return List.of(held);
    try {
      final f = await _outboxFile(scope);
      if (!await f.exists()) return const [];
      final raw = await _decodeJsonOffMain(await f.readAsString());
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => OutboxEntry.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Changes the phone had no room to store. They are still sent while the app is open.
  final Map<String, List<OutboxEntry>> _unstoredOutbox = {};
  bool get outboxUnstored => _unstoredOutbox.containsKey(_scope);

  /// False when the phone could not store the list; it is then kept in memory.
  Future<bool> _saveOutbox(List<OutboxEntry> entries, {String? scope}) async {
    final sc = scope ?? _scope;
    if (sc == 'anon') return true;
    try {
      final f = await _outboxFile(sc);
      await _atomicWriteString(f, jsonEncode(entries.map((e) => e.toJson()).toList()));
      _unstoredOutbox.remove(sc);
      return true;
    } catch (_) {
      _unstoredOutbox[sc] = List.of(entries);
      return false;
    }
  }

  /// Attempt writes are history, not state: several can be queued for one question and must replay in order.
  static bool _isAttemptPath(String path) => path.endsWith('/attempt');

  Future<int> enqueueWrite({
    required String method,
    required String path,
    Map<String, dynamic>? body,
    String? dedupeKey,
    String? idempotencyKey,
  }) {
    final scope = _scope == 'anon' ? _endedScope : _scope; // whose change it is, however long the queue takes
    return _withOutboxLock((_) async {
      if (scope == 'anon') return 0;
      final list = List<OutboxEntry>.from(await readOutbox(scope: scope));
      final key = dedupeKey ?? '$method:$path';
      if (_isAttemptPath(path)) {
        final isUpdate = body?['update_latest'] == true;
        if (isUpdate) {
          // A re-mark / error-tag on an attempt that is still queued belongs to that attempt: fold it in
          // and keep it a fresh attempt. (The server's update_latest rewrites the user's LATEST attempt,
          // which would be the previous pass's, and the new attempt would never be recorded.)
          // Not into an entry with an idempotency key: it may already have reached the server (reply lost), and
          // its replay returns the first stored answer, so a change folded into it would be lost. The re-mark is
          // queued after it instead; the drain blocks it while the attempt has not gone through.
          final i = list.lastIndexWhere((e) =>
              e.dedupeKey == key && _isAttemptPath(e.path) && e.body?['update_latest'] != true && e.idempotencyKey == null);
          if (i >= 0) {
            final merged = Map<String, dynamic>.from(list[i].body ?? const {});
            body!.forEach((k, v) {
              // A tag tap sends duration 0; keep the time the real attempt recorded.
              if (k == 'duration_sec' && (v == null || v == 0) && merged[k] != null) return;
              merged[k] = v;
            });
            merged['update_latest'] = false;
            list[i] = list[i].copyWith(body: merged, rev: list[i].rev + 1);
            await _saveOutbox(list, scope: scope);
            return scope == _scope ? list.length : 0;
          }
        }
        // Otherwise append in order; never collapse attempt writes.
      } else if (idempotencyKey == null) {
        // Unkeyed writes are state (the latest one wins). A keyed write is its own action (a card review, a
        // session): it never replaces, and is never replaced by, another queued write.
        list.removeWhere((e) => e.dedupeKey == key && e.idempotencyKey == null);
      }
      list.add(OutboxEntry(
        id: '${DateTime.now().microsecondsSinceEpoch}',
        method: method,
        path: path,
        body: body,
        dedupeKey: key,
        createdAt: DateTime.now(),
        idempotencyKey: idempotencyKey,
      ));
      await _saveOutbox(list, scope: scope);
      return scope == _scope ? list.length : 0;
    });
  }

  /// After "Reset study stats": the attempts, marks and copies kept on this phone go too, and answers that still wait
  /// to be sent, which would bring the old ones back. Returns how many other changes are waiting.
  Future<int> forgetProgress() async {
    if (_scope == 'anon') return 0;
    final left = await _withOutboxLock((mine) async {
      final list = List<OutboxEntry>.from(await readOutbox(scope: mine));
      final before = list.length;
      bool progress(OutboxEntry e) =>
          RegExp(r'/attempt$|^/api/sessions$|^/api/(exam-cards|concept-cards|concepts|flashcards)/.*review').hasMatch(e.path);
      list.removeWhere(progress);
      final refused = await readDeadLetters(scope: mine);
      if (refused.any(progress)) await _saveDeadLetters([for (final e in refused) if (!progress(e)) e], scope: mine);
      if (list.length != before) await _saveOutbox(list, scope: mine);
      return list.length;
    });
    _memLocalAttempts = [];
    try {
      await _atomicWriteString(File('${(await _vaultDir()).path}/attempts_log.json'), '[]');
    } catch (_) {}
    final all = await readVaultQuestions();
    if (all.isNotEmpty) {
      await writeVaultQuestions([
        for (final m in all) {...m, 'mastery_status': '', 'error_tags': const [], 'attempts_count': 0, 'wrong_count': 0},
      ]);
    }
    for (final k in const ['home', 'analytics', 'analytics_my', 'study_plan', 'exam_cards_reviews', 'exam_cards_begun']) {
      await writeJson(k, null);
    }
    _progress.add('attempt');
    return left;
  }

  Future<int> removeOutboxByKey(String dedupeKey) => _withOutboxLock((mine) async {
        if (mine == 'anon' || dedupeKey.isEmpty) return 0;
        final list = List<OutboxEntry>.from(await readOutbox(scope: mine));
        final before = list.length;
        list.removeWhere((e) => e.dedupeKey == dedupeKey);
        if (list.length != before) await _saveOutbox(list, scope: mine);
        // An older version that was refused is out of date now: "Retry" would bring it back over the new one
        final refused = await readDeadLetters(scope: mine);
        final old = [for (final e in refused) if (e.dedupeKey == dedupeKey) e];
        if (old.isNotEmpty && await _keepAside(old, mine)) {
          await _saveDeadLetters([for (final e in refused) if (e.dedupeKey != dedupeKey) e], scope: mine);
        }
        return list.length;
      });

  /// Called after the server accepted entry [id] (sent at revision [sentRev]); [scope] is the user it belongs to,
  /// which may no longer be the active one. Removes it, unless a later update was folded into it while the send
  /// was in flight: then the fresh attempt exists server-side, so the stored entry becomes an `update_latest`
  /// write carrying the merged fields (same position, fresh counters). Returns the new outbox size.
  /// Never creates a file: after a purge the entry is simply gone.
  Future<int> completeOutboxEntry(String id, int sentRev, {String? scope}) => _withOutboxLock((mine) async {
        final sc = scope ?? mine;
        if (sc == 'anon') return 0;
        final list = List<OutboxEntry>.from(await readOutbox(scope: sc));
        final i = list.indexWhere((e) => e.id == id);
        if (i < 0) return list.length;
        if (list[i].rev == sentRev) {
          list.removeAt(i);
        } else {
          final e = list[i];
          list[i] = OutboxEntry(
            id: e.id,
            method: e.method,
            path: e.path,
            body: {...?e.body, 'update_latest': true},
            dedupeKey: e.dedupeKey,
            createdAt: e.createdAt,
            rev: e.rev,
          );
        }
        await _saveOutbox(list, scope: sc);
        return list.length;
      });

  /// Removes one entry whose target is gone (404/410), keeping entries enqueued meanwhile.
  Future<int> removeOutboxById(String id) => _withOutboxLock((mine) async {
        if (mine == 'anon') return 0;
        final list = List<OutboxEntry>.from(await readOutbox(scope: mine));
        final before = list.length;
        list.removeWhere((e) => e.id == id);
        if (list.length != before) await _saveOutbox(list, scope: mine);
        return list.length;
      });

  /// Outbox policy constants shared with the iOS app.
  static const int outboxMaxAttempts = 10;
  static const Duration outboxDeadAfter = Duration(hours: 24);

  /// Back-off before an entry that failed [attempts] times is retried: 5 s, doubling, capped at 15 min.
  static Duration outboxBackoff(int attempts) {
    final secs = 5 * (1 << (attempts - 1).clamp(0, 20));
    return Duration(seconds: secs > 900 ? 900 : secs);
  }

  /// Counts a server-side failure on one entry. Returns true when it moved to the dead-letter list:
  /// at once when [permanent], otherwise only after [outboxMaxAttempts] failures AND 24 h since the first.
  Future<bool> recordOutboxFailure(String id, {bool permanent = false, DateTime? now}) => _withOutboxLock((mine) async {
        if (mine == 'anon') return false;
        final at = now ?? DateTime.now();
        final list = List<OutboxEntry>.from(await readOutbox(scope: mine));
        final i = list.indexWhere((e) => e.id == id);
        if (i < 0) return false;
        final attempts = list[i].attempts + 1;
        final first = list[i].firstFailedAt ?? at;
        final dead = permanent || (attempts >= outboxMaxAttempts && at.difference(first) >= outboxDeadAfter);
        if (dead) {
          final entry = list.removeAt(i).copyWith(attempts: attempts, firstFailedAt: first);
          final deadList = List<OutboxEntry>.from(await readDeadLetters(scope: mine))..add(entry);
          if (_isAttemptPath(entry.path) && entry.body?['update_latest'] != true) {
            // Later re-marks/tags for this attempt would rewrite the previous pass's attempt: dead-letter them too.
            final dependents = list.where((e) => e.dedupeKey == entry.dedupeKey && _isAttemptPath(e.path) && e.body?['update_latest'] == true).toList();
            for (final d in dependents) {
              list.remove(d);
              deadList.add(d);
            }
          }
          // Write the dead-letter list first so a crash in between duplicates rather than loses the change.
          if (await _saveDeadLetters(deadList, scope: mine)) {
            await _saveOutbox(list, scope: mine);
            return true;
          }
          // No room for the refused list: the change stays in the outbox and is tried again later.
          await _saveOutbox(await readOutbox(scope: mine).then((l) => [
                for (final e in l)
                  e.id == id ? e.copyWith(attempts: attempts, firstFailedAt: first, retryAt: at.add(outboxBackoff(attempts))) : e,
              ]), scope: mine);
          return false;
        }
        list[i] = list[i].copyWith(attempts: attempts, firstFailedAt: first, retryAt: at.add(outboxBackoff(attempts)));
        await _saveOutbox(list, scope: mine);
        return false;
      });

  // ---------- Dead letters (changes the server refused; kept until retried) ----------
  Future<File> _deadFile([String? scope]) async {
    final dir = Directory('${(await _support()).path}/pp_outbox');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/${scope ?? _scope}.dead.json');
  }

  Future<List<OutboxEntry>> readDeadLetters({String? scope}) async {
    if ((scope ?? _scope) == 'anon') return const [];
    try {
      final f = await _deadFile(scope);
      if (!await f.exists()) return const [];
      final raw = await _decodeJsonOffMain(await f.readAsString());
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => OutboxEntry.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return const [];
    }
  }

  // ---------- Superseded (a newer version is already in the account; kept aside, never retried or nagged) ----------
  Future<File> _supersededFile([String? scope]) async {
    final dir = Directory('${(await _support()).path}/pp_outbox');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/${scope ?? _scope}.superseded.json');
  }

  Future<List<OutboxEntry>> readSuperseded({String? scope}) async {
    if ((scope ?? _scope) == 'anon') return const [];
    try {
      final f = await _supersededFile(scope);
      if (!await f.exists()) return const [];
      final raw = await _decodeJsonOffMain(await f.readAsString());
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => OutboxEntry.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Moves entry [id] out of the outbox into the superseded list (written first, so a crash duplicates, never loses).
  /// Returns the new outbox size.
  Future<int> setAsideSuperseded(String id) => _withOutboxLock((mine) async {
        if (mine == 'anon') return 0;
        final list = List<OutboxEntry>.from(await readOutbox(scope: mine));
        final i = list.indexWhere((e) => e.id == id);
        if (i < 0) return list.length;
        if (!await _keepAside([list[i]], mine)) return list.length; // no room to keep it aside: it stays where it is
        list.removeAt(i);
        await _saveOutbox(list, scope: mine);
        return list.length;
      });

  Future<bool> _keepAside(List<OutboxEntry> entries, String scope) async {
    final kept = [...await readSuperseded(scope: scope), ...entries];
    try {
      await _atomicWriteString(await _supersededFile(scope), jsonEncode(kept.map((e) => e.toJson()).toList()));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _saveDeadLetters(List<OutboxEntry> entries, {String? scope}) async {
    if ((scope ?? _scope) == 'anon') return true;
    try {
      final f = await _deadFile(scope);
      await _atomicWriteString(f, jsonEncode(entries.map((e) => e.toJson()).toList()));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Puts every dead-lettered change back in the outbox with fresh counters. Returns the new outbox size.
  Future<int> retryDeadLetters() => _withOutboxLock((mine) async {
        if (mine == 'anon') return 0;
        final dead = await readDeadLetters(scope: mine);
        final list = List<OutboxEntry>.from(await readOutbox(scope: mine));
        if (dead.isEmpty) return list.length;
        final before = List<OutboxEntry>.of(list);
        list.addAll(dead.map((e) => e.resetCounters()));
        if (!await _saveOutbox(list, scope: mine)) {
          // No room: leave them in the refused list, which is stored, instead of only in memory
          await _saveOutbox(before, scope: mine);
          return before.length;
        }
        await _saveDeadLetters(const [], scope: mine);
        return list.length;
      });

  Future<void> replaceOutbox(List<OutboxEntry> remaining) => _withOutboxLock((mine) => _saveOutbox(remaining, scope: mine));

  // ---------- Per-user On-Device Generated Pack PDFs ----------
  Future<Directory> _packsDir() async {
    final dir = Directory('${(await _docs()).path}/pp_packs/$_scope');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _packsIndexFile() async => File('${(await _packsDir()).path}/index.json');

  Future<List<LocalPackPdf>> listLocalPdfs() async {
    if (_scope == 'anon') return const [];
    try {
      final idx = await _packsIndexFile();
      if (!await idx.exists()) return const [];
      final raw = await _decodeJsonOffMain(await idx.readAsString());
      if (raw is! List) return const [];
      final list = <LocalPackPdf>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final pdf = LocalPackPdf.fromJson(Map<String, dynamic>.from(item));
        if (pdf.filePath.isNotEmpty && await File(pdf.filePath).exists()) {
          list.add(pdf);
        }
      }
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return const [];
    }
  }

  Future<LocalPackPdf> saveLocalPdf({
    required String title,
    required String palette,
    required int questionCount,
    required int totalMarks,
    required Uint8List bytes,
  }) async {
    final dir = await _packsDir();
    final id = 'pack_${DateTime.now().millisecondsSinceEpoch}';
    final safeName = title.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_').replaceAll(RegExp(r'_+'), '_');
    final trimmed = safeName.isEmpty ? 'Studylantern_Pack' : (safeName.length > 48 ? safeName.substring(0, 48) : safeName);
    final file = File('${dir.path}/${trimmed}_$id.pdf');
    await _atomicWriteBytes(file, bytes);

    final entry = LocalPackPdf(
      id: id,
      title: title,
      palette: palette,
      questionCount: questionCount,
      totalMarks: totalMarks,
      sizeBytes: bytes.length,
      createdAt: DateTime.now(),
      filePath: file.path,
    );
    final list = List<LocalPackPdf>.from(await listLocalPdfs());
    list.insert(0, entry);
    // Keep up to 25 recent local PDFs per student to keep storage tidy.
    while (list.length > 25) {
      final old = list.removeLast();
      try {
        final f = File(old.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    final idx = await _packsIndexFile();
    await _atomicWriteString(idx, jsonEncode(list.map((e) => e.toJson()).toList()));
    return entry;
  }

  Future<void> deleteLocalPdf(String id) async {
    final list = List<LocalPackPdf>.from(await listLocalPdfs());
    final i = list.indexWhere((e) => e.id == id);
    if (i >= 0) {
      final target = list.removeAt(i);
      try {
        final f = File(target.filePath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      final idx = await _packsIndexFile();
      await _atomicWriteString(idx, jsonEncode(list.map((e) => e.toJson()).toList()));
    }
  }

  // ---------- Persistent Full Offline Study Vault (`pp_vault/<uid>/`) ----------
  Future<Directory> _vaultDir() async {
    final dir = Directory('${(await _support()).path}/pp_vault/$_scope');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> _vaultMediaDir() async {
    final dir = Directory('${(await _vaultDir()).path}/media');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<OfflineVaultMeta> readVaultMeta() async {
    if (_scope == 'anon') return const OfflineVaultMeta();
    if (_memVaultMeta != null) return _memVaultMeta!;
    try {
      final f = File('${(await _vaultDir()).path}/meta.json');
      if (!await f.exists()) return const OfflineVaultMeta();
      final raw = await _decodeJsonOffMain(await f.readAsString());
      if (raw is Map) {
        _memVaultMeta = OfflineVaultMeta.fromJson(Map<String, dynamic>.from(raw));
        return _memVaultMeta!;
      }
    } catch (_) {}
    return const OfflineVaultMeta();
  }

  Future<void> writeVaultMeta(OfflineVaultMeta meta) async {
    if (_scope == 'anon') return;
    _memVaultMeta = meta;
    try {
      final f = File('${(await _vaultDir()).path}/meta.json');
      await _atomicWriteString(f, jsonEncode(meta.toJson()));
    } catch (_) {}
  }

  Future<List<Map<String, dynamic>>> readVaultQuestions() async {
    if (_scope == 'anon') return const [];
    if (_memVaultQuestions != null) return _memVaultQuestions!;
    try {
      final f = File('${(await _vaultDir()).path}/questions.json');
      if (!await f.exists()) return const [];
      final rawStr = await f.readAsString();
      final raw = rawStr.length >= _kLargeJsonChars ? await compute(_decodeJsonString, rawStr) : jsonDecode(rawStr);
      if (raw is List) {
        _memVaultQuestions = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _memVaultQuestions!;
      }
    } catch (_) {}
    return const [];
  }

  Future<void> writeVaultQuestions(List<Map<String, dynamic>> items) async {
    if (_scope == 'anon') return;
    _memVaultQuestions = items.map((e) => Map<String, dynamic>.from(e)).toList();
    try {
      final f = File('${(await _vaultDir()).path}/questions.json');
      await _atomicWriteString(f, jsonEncode(_memVaultQuestions));
    } catch (_) {}
  }

  /// Updates a single question inside the local Offline Vault immediately so offline
  /// progress, bookmarks, notes, error tags, and deterministic reports stay in sync.
  Future<void> updateOfflineQuestion(int qid, Map<String, dynamic> patch) async {
    if (Api.tourSandboxActive) return;
    if (_scope == 'anon' || qid <= 0) return;
    final list = List<Map<String, dynamic>>.from(await readVaultQuestions());
    if (list.isEmpty) return;
    final idx = list.indexWhere((m) => ((m['db_id'] ?? m['id']) as num?)?.toInt() == qid);
    if (idx < 0) return;
    final next = Map<String, dynamic>.from(list[idx]);
    next.addAll(patch);
    list[idx] = next;
    await writeVaultQuestions(list);
  }

  Future<List<Map<String, dynamic>>> readVaultConcepts() async {
    if (_scope == 'anon') return const [];
    if (_memVaultConcepts != null) return _memVaultConcepts!;
    try {
      final f = File('${(await _vaultDir()).path}/concepts.json');
      if (!await f.exists()) return const [];
      final rawStr = await f.readAsString();
      final raw = rawStr.length >= _kLargeJsonChars ? await compute(_decodeJsonString, rawStr) : jsonDecode(rawStr);
      if (raw is List) {
        _memVaultConcepts = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _memVaultConcepts!;
      }
    } catch (_) {}
    return const [];
  }

  Future<void> writeVaultConcepts(List<Map<String, dynamic>> cards) async {
    if (_scope == 'anon') return;
    _memVaultConcepts = cards.map((e) => Map<String, dynamic>.from(e)).toList();
    try {
      final f = File('${(await _vaultDir()).path}/concepts.json');
      await _atomicWriteString(f, jsonEncode(_memVaultConcepts));
    } catch (_) {}
  }

  /// Deterministic offline FSRS-like review scheduler when reviewing concept cards offline.
  Future<void> updateOfflineConceptReview(String cardId, int rating) async {
    if (Api.tourSandboxActive) return;
    if (_scope == 'anon' || cardId.trim().isEmpty) return;
    final list = List<Map<String, dynamic>>.from(await readVaultConcepts());
    if (list.isEmpty) return;
    final target = cardId.trim();
    final idx = list.indexWhere((m) => '${m['card_id'] ?? m['id'] ?? ''}'.trim() == target);
    if (idx < 0) return;
    final next = Map<String, dynamic>.from(list[idx]);
    final prevReps = ((next['reps'] ?? 0) as num).toInt();
    final now = DateTime.now().toUtc();
    final Duration delta;
    if (rating <= 1) {
      delta = const Duration(minutes: 10);
      next['reps'] = 0;
    } else if (rating == 2) {
      delta = Duration(days: (prevReps <= 0 ? 1 : (prevReps + 1)).clamp(1, 14));
      next['reps'] = prevReps + 1;
    } else if (rating == 3) {
      delta = Duration(days: (prevReps <= 0 ? 4 : (prevReps * 3 + 2)).clamp(3, 45));
      next['reps'] = prevReps + 1;
    } else {
      delta = Duration(days: (prevReps <= 0 ? 10 : (prevReps * 5 + 5)).clamp(7, 90));
      next['reps'] = prevReps + 1;
    }
    next['due_at'] = now.add(delta).toIso8601String();
    next['last_reviewed_at'] = now.toIso8601String();
    list[idx] = next;
    await writeVaultConcepts(list);
  }

  Future<List<Map<String, dynamic>>> readVaultNotes() async {
    if (_scope == 'anon') return const [];
    if (_memVaultNotes != null) return _memVaultNotes!;
    try {
      final f = File('${(await _vaultDir()).path}/notes_index.json');
      if (!await f.exists()) return const [];
      final rawStr = await f.readAsString();
      final raw = rawStr.length >= _kLargeJsonChars ? await compute(_decodeJsonString, rawStr) : jsonDecode(rawStr);
      if (raw is List) {
        _memVaultNotes = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _memVaultNotes!;
      }
    } catch (_) {}
    return const [];
  }

  Future<void> writeVaultNotes(List<Map<String, dynamic>> notes) async {
    if (_scope == 'anon') return;
    _memVaultNotes = notes.map((e) => Map<String, dynamic>.from(e)).toList();
    try {
      final f = File('${(await _vaultDir()).path}/notes_index.json');
      await _atomicWriteString(f, jsonEncode(_memVaultNotes));
    } catch (_) {}
  }

  // ---------- Lightweight Local Attempt Log (for Offline Deterministic Reports) ----------
  Future<List<Map<String, dynamic>>> readLocalAttempts() async {
    if (_scope == 'anon') return const [];
    if (_memLocalAttempts != null) return _memLocalAttempts!;
    try {
      final f = File('${(await _vaultDir()).path}/attempts_log.json');
      if (!await f.exists()) return const [];
      final rawStr = await f.readAsString();
      final raw = rawStr.length >= _kLargeJsonChars ? await compute(_decodeJsonString, rawStr) : jsonDecode(rawStr);
      if (raw is List) {
        _memLocalAttempts = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        return _memLocalAttempts!;
      }
    } catch (_) {}
    return const [];
  }

  /// Appends an attempt to the local log and returns its timestamp key (null when nothing was recorded),
  /// so a definitively rejected attempt can be taken back with [removeLocalAttempt].
  Future<String?> recordLocalAttempt({
    required int qid,
    required String subject,
    required String topic,
    required String status,
    String paper = '',
    int? marksAwarded,
    int? maxMarks,
  }) async {
    if (Api.tourSandboxActive) return null;
    if (_scope == 'anon' || qid <= 0) return null;
    final list = List<Map<String, dynamic>>.from(await readLocalAttempts());
    final at = DateTime.now().toIso8601String();
    final trimmedPaper = paper.trim();
    list.add({
      'qid': qid,
      'subject': subject,
      'topic': topic,
      'status': status,
      if (trimmedPaper.isNotEmpty) 'paper': trimmedPaper,
      if (marksAwarded != null) 'marks_awarded': marksAwarded,
      if (maxMarks != null) 'max_marks': maxMarks,
      'at': at,
    });
    if (list.length > 2000) {
      list.removeRange(0, list.length - 2000);
    }
    _memLocalAttempts = list;
    try {
      final f = File('${(await _vaultDir()).path}/attempts_log.json');
      await _atomicWriteString(f, jsonEncode(list));
    } catch (_) {}
    _progress.add('attempt');
    return at;
  }

  /// A finished timed set of three or more questions counts for the day's streak, as on the server.
  Future<void> recordLocalSet(int questions) async {
    if (Api.tourSandboxActive || _scope == 'anon' || questions < 3) return;
    final list = List<Map<String, dynamic>>.from(await readLocalAttempts())
      ..add({'qid': 0, 'set': questions, 'at': DateTime.now().toIso8601String()});
    _memLocalAttempts = list;
    try {
      await _atomicWriteString(File('${(await _vaultDir()).path}/attempts_log.json'), jsonEncode(list));
    } catch (_) {}
  }

  /// Removes the attempt recorded by [recordLocalAttempt] (matched by qid + timestamp).
  Future<void> removeLocalAttempt(int qid, String at) async {
    if (_scope == 'anon' || qid <= 0) return;
    final list = List<Map<String, dynamic>>.from(await readLocalAttempts());
    final idx = list.lastIndexWhere((m) => m['qid'] == qid && m['at'] == at);
    if (idx < 0) return;
    list.removeAt(idx);
    _memLocalAttempts = list;
    try {
      final f = File('${(await _vaultDir()).path}/attempts_log.json');
      await _atomicWriteString(f, jsonEncode(list));
    } catch (_) {}
  }

  /// Undo of an optimistic local attempt after the server definitively rejected it: drops the
  /// attempt-log entry and restores the vault question fields captured before the attempt.
  /// If the same question was attempted again after this one, the vault already holds the newer
  /// attempt's values, so only the log entry is removed and the vault is left alone.
  Future<void> rollbackLocalAttempt({
    required int qid,
    String? attemptAt,
    required Map<String, dynamic> previousVaultFields,
  }) async {
    var superseded = false;
    if (attemptAt != null) {
      superseded = (await readLocalAttempts()).any((m) => m['qid'] == qid && '${m['at']}'.compareTo(attemptAt) > 0);
      await removeLocalAttempt(qid, attemptAt);
    }
    if (superseded) return;
    if (previousVaultFields.isNotEmpty) await updateOfflineQuestion(qid, previousVaultFields);
  }

  static int _mix32(int x) {
    var h = x & 0xFFFFFFFF;
    h = ((h ^ (h >> 16)) * 0x85EBCA6B) & 0xFFFFFFFF;
    h = ((h ^ (h >> 13)) * 0xC2B2AE35) & 0xFFFFFFFF;
    return (h ^ (h >> 16)) & 0xFFFFFFFF;
  }

  static int _seededRank(int seed, int id) => _mix32(_mix32(seed) ^ ((id * 0x9E3779B1) & 0xFFFFFFFF));

  // ---------- Offline Local Query Engines (Same Contract as FastAPI Server) ----------
  Future<Map<String, dynamic>> queryOfflineBank({
    String subject = '',
    List<String> topics = const [], // stored topic names, or keys of the website's list
    Map<String, String> topicNames = const {}, // what those keys read as
    String level = '',
    String paper = '',
    String difficulty = '',
    String status = '',
    String season = '',
    List<int> years = const [],
    int? yearMin,
    int? yearMax,
    int? marksMin,
    int? marksMax,
    String tz = '',
    bool bookmarked = false,
    String search = '',
    String sort = 'year_desc',
    int? seed,
    int page = 1,
    int pageSize = 25,
    List<SubjectPref> mySubjects = const [],
    Set<int> seen = const {}, // ids of the pages before: some may have left this list since (now marked, unsaved)
  }) async {
    // Paper, difficulty and status may each name several values; a question needs one of them.
    final statusPicks = filterValues(status.toLowerCase());
    if (statusPicks.remove('bookmarked')) bookmarked = true;
    final statuses = <String>{
      for (final v in statusPicks)
        ...switch (v) { 'mistakes' => const ['wrong', 'partial'], 'unseen' => const ['unseen', ''], _ => [v] },
    };
    final all = await readVaultQuestions();
    if (all.isEmpty) {
      return {
        'questions': const <Map<String, dynamic>>[],
        'items': const <Map<String, dynamic>>[],
        'total': 0,
        'total_matching': 0,
        'total_pages': 1,
        'page': page,
        'page_size': pageSize,
        'facets': <String, dynamic>{},
        'offline': true,
      };
    }

    final subjLow = subject.trim().toLowerCase();
    final picked = level.trim().toUpperCase();
    final papers = filterValues(paper.toLowerCase());
    final diffs = filterValues(difficulty.toLowerCase()).toSet();
    final wantedSeasons = <String>{
      for (final raw in filterValues(season))
        if (normalizeSeasonToken(raw).isNotEmpty) normalizeSeasonToken(raw),
    };
    final wantedZones = filterValues(tz.toUpperCase()).toSet();
    final wantedYears = <int>{};
    for (final y in years) {
      if (y > 0) {
        wantedYears.add(y);
        if (wantedYears.length >= BankFilters.maxYears) break;
      }
    }
    final qSearch = search.trim().toLowerCase();
    final pickedKeys = [for (final t in topics) if (isTopicKey(t)) t];
    final topicSet = topics.where((e) => !isTopicKey(e)).map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toSet();

    // Facets over subject-scoped subset (mirrors server behavior).
    final topicCounts = <String, int>{};
    final statusCounts = <String, int>{};
    final paperSet = <String>{};
    final subjectCounts = <String, int>{};
    final subjectTopics = <String, Map<String, int>>{};
    var ratedCount = 0;

    String canonSubj(String raw) {
      var s = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
      s = s.replaceFirst(RegExp(r'\s*\(First Assessment (?:20[01]\d|202[0-5])\)\s*$', caseSensitive: false), '').trim();
      s = s.replaceFirst(RegExp(r'\s+(?:HL|SL|SL/HL)\s*$', caseSensitive: false), '').trim();
      final l = s.toLowerCase();
      if (l == 'ib mathematics' || l == 'mathematics' || l == 'ib mathematics aa' || l == 'ib math aa') {
        return 'ib mathematics: analysis & approaches';
      }
      if (l == 'ib mathematics ai' || l == 'ib math ai') {
        return 'ib mathematics: applications & interpretation';
      }
      return l;
    }

    // Like the server: with one subject open and no level picked, the level the student takes it at
    var lvlUp = picked == 'ALL' ? '' : picked;
    if (picked.isEmpty && subjLow.isNotEmpty) {
      for (final p in mySubjects) {
        if (canonSubj(p.subject) == canonSubj(subjLow)) lvlUp = p.level.trim().toUpperCase();
      }
    }

    final filtered = <Map<String, dynamic>>[];
    for (final m in all) {
      final mSubj = '${m['subject_name'] ?? ''}'.trim();
      final mTopic = '${m['topic'] ?? m['primary_topic'] ?? ''}'.trim();
      final mLevel = '${m['level'] ?? ''}'.trim().toUpperCase();
      final mPaper = '${m['paper'] ?? ''}'.trim();
      final mDiff = '${m['rating'] ?? ''}'.trim().toLowerCase();
      final mStatus = '${m['mastery_status'] ?? 'unseen'}'.trim().toLowerCase();
      final mYear = (m['year'] as num?)?.toInt() ?? int.tryParse('${m['year'] ?? ''}'.trim()) ?? 0;
      final mMarks = (m['marks'] as num?)?.toInt() ?? 0;
      final mSession = '${m['session'] ?? ''}'.trim();
      final mTz = '${m['tz'] ?? ''}'.trim().toUpperCase();
      final mBm = m['is_bookmarked'] == true || m['is_bookmarked'] == 1;
      // Every topic the question belongs to, each once
      final mTopics = <String>{
        if (mTopic.isNotEmpty) mTopic,
        if (m['topics'] is List) for (final t in m['topics'] as List) if ('$t'.trim().isNotEmpty) '$t'.trim(),
      };

      if (mSubj.isNotEmpty) {
        subjectCounts[mSubj] = (subjectCounts[mSubj] ?? 0) + 1;
        final own = subjectTopics.putIfAbsent(mSubj, () => {});
        for (final t in mTopics) {
          own[t] = (own[t] ?? 0) + 1;
        }
      }

      if (subjLow.isNotEmpty && canonSubj(mSubj) != canonSubj(subjLow)) continue;
      if (subjLow.isEmpty && mySubjects.isNotEmpty) {
        final cs = canonSubj(mSubj);
        final ok = mySubjects.any((p) =>
            canonSubj(p.subject) == cs &&
            (picked.isNotEmpty || p.level.isEmpty || mLevel.isEmpty || mLevel.contains(p.level.toUpperCase())));
        if (!ok) continue;
      }

      if (lvlUp.isNotEmpty && mLevel.isNotEmpty && mLevel != lvlUp && !mLevel.contains(lvlUp)) continue;

      for (final t in mTopics) {
        topicCounts[t] = (topicCounts[t] ?? 0) + 1;
      }
      statusCounts[mStatus.isEmpty ? 'unseen' : mStatus] = (statusCounts[mStatus.isEmpty ? 'unseen' : mStatus] ?? 0) + 1;
      if (mPaper.isNotEmpty) paperSet.add(mPaper);
      if (mDiff.isNotEmpty) ratedCount++;

      if (topicSet.isNotEmpty || pickedKeys.isNotEmpty) {
        final names = {for (final t in mTopics) t.toLowerCase()};
        if (!names.any(topicSet.contains) && !pickedKeys.any((k) => questionHasTopicKey(m, k, topicNames[k] ?? k, names))) continue;
      }
      if (papers.isNotEmpty && !papers.any(mPaper.toLowerCase().contains)) continue;
      if (diffs.isNotEmpty && !diffs.contains(mDiff.isEmpty ? 'unrated' : mDiff)) continue;
      if (statuses.isNotEmpty && !statuses.contains(mStatus)) continue;
      if (wantedSeasons.isNotEmpty) {
        final qs = questionSeason(mSession);
        if (qs.isEmpty || !wantedSeasons.contains(qs)) continue;
      }
      if (wantedYears.isNotEmpty) {
        if (mYear <= 0 || !wantedYears.contains(mYear)) continue;
      } else {
        if (yearMin != null && mYear > 0 && mYear < yearMin) continue;
        if (yearMax != null && mYear > yearMax) continue;
      }
      // Marks that are only a guess hide nothing, as on the server
      final marksKnown = m['marks_verified'] != false && mMarks > 0;
      if (marksKnown && marksMin != null && mMarks < marksMin) continue;
      if (marksKnown && marksMax != null && mMarks > marksMax) continue;
      if (wantedZones.isNotEmpty) {
        final mTokens = mTz.isEmpty ? const <String>[] : mTz.split(RegExp(r'[/,\s]+'));
        final ok = wantedZones.any((z) => z == 'TZ0' ? (mTz.isEmpty || mTokens.contains('TZ0')) : mTokens.contains(z));
        if (!ok) continue;
      }
      if (bookmarked && !mBm) continue;
      if (qSearch.isNotEmpty) {
        final hay = '${m['title'] ?? ''} ${m['question_text'] ?? ''} ${m['reconstructed_text'] ?? ''} $mTopic $mSubj ${m['source_id'] ?? ''}'.toLowerCase();
        if (!hay.contains(qSearch)) continue;
      }
      filtered.add(m);
    }

    // Unrated questions come last in both directions.
    int diffRank(String d, int unrated) => switch (d.toLowerCase()) { 'hard' => 3, 'medium' => 2, 'easy' => 1, _ => unrated };
    int weakRank(String s) => switch (s.toLowerCase()) { 'wrong' => 0, 'partial' => 1, 'unseen' => 2, '' => 2, 'correct' => 3, _ => 2 };

    switch (sort) {
      case 'year_asc':
        filtered.sort((a, b) => ((a['year'] as num?)?.toInt() ?? 0).compareTo((b['year'] as num?)?.toInt() ?? 0));
      case 'difficulty_desc':
        filtered.sort((a, b) => diffRank('${b['rating'] ?? ''}', 0).compareTo(diffRank('${a['rating'] ?? ''}', 0)));
      case 'difficulty_asc':
        filtered.sort((a, b) => diffRank('${a['rating'] ?? ''}', 4).compareTo(diffRank('${b['rating'] ?? ''}', 4)));
      case 'marks_desc':
        filtered.sort((a, b) => ((b['marks'] as num?)?.toInt() ?? 0).compareTo((a['marks'] as num?)?.toInt() ?? 0));
      case 'marks_asc':
        filtered.sort((a, b) => ((a['marks'] as num?)?.toInt() ?? 0).compareTo((b['marks'] as num?)?.toInt() ?? 0));
      case 'topic':
        filtered.sort((a, b) => '${a['topic'] ?? ''}'.compareTo('${b['topic'] ?? ''}'));
      case 'weakest':
        filtered.sort((a, b) {
          final cmp = weakRank('${a['mastery_status'] ?? ''}').compareTo(weakRank('${b['mastery_status'] ?? ''}'));
          if (cmp != 0) return cmp;
          return ((b['wrong_count'] as num?)?.toInt() ?? 0).compareTo((a['wrong_count'] as num?)?.toInt() ?? 0);
        });
      case 'random':
        if (seed != null) {
          final clampedSeed = seed.clamp(0, BankFilters.maxSeed);
          int qidOf(Map<String, dynamic> m) => ((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0;
          filtered.sort((a, b) {
            final idA = qidOf(a);
            final idB = qidOf(b);
            final cmp = _seededRank(clampedSeed, idA).compareTo(_seededRank(clampedSeed, idB));
            return cmp != 0 ? cmp : idA.compareTo(idB);
          });
        } else {
          filtered.sort((a, b) => ((b['year'] as num?)?.toInt() ?? 0).compareTo((a['year'] as num?)?.toInt() ?? 0));
        }
      case 'newest':
        filtered.sort((a, b) => (((b['db_id'] ?? b['id']) as num?)?.toInt() ?? 0)
            .compareTo((((a['db_id'] ?? a['id']) as num?)?.toInt() ?? 0)));
      case 'year_desc':
      default:
        filtered.sort((a, b) => ((b['year'] as num?)?.toInt() ?? 0).compareTo((a['year'] as num?)?.toInt() ?? 0));
    }

    final total = filtered.length;
    final totalPages = total == 0 ? 1 : ((total + pageSize - 1) ~/ pageSize);
    final still = seen.isEmpty ? 0 : filtered.where((m) => seen.contains(((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0)).length;
    final gone = page > 1 ? seen.length - still : 0;
    final start = ((page - 1) * pageSize - gone).clamp(0, total);
    final end = (start + pageSize).clamp(start, total);
    final slice = filtered.sublist(start, end);

    final sortedTopics = topicCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final sortedPapers = paperSet.toList()..sort();

    return {
      'questions': slice,
      'items': slice,
      'total': total,
      'total_matching': total,
      'total_pages': totalPages,
      'page': page,
      'page_size': pageSize,
      'offline': true,
      'facets': {
        'rated_questions': ratedCount,
        'topics': sortedTopics.map((e) => {'name': e.key, 'count': e.value}).toList(),
        'statuses': statusCounts,
        'papers': [for (final p in sortedPapers) {'name': p}],
        'subjects': [
          for (final e in subjectCounts.entries)
            {
              'name': e.key,
              'count': e.value,
              'topics': [for (final t in subjectTopics[e.key]!.entries) {'name': t.key, 'count': t.value}],
            },
        ],
      },
    };
  }

  Future<List<Map<String, dynamic>>> queryOfflinePaper1({
    String subject = '',
    String status = '',
    bool bookmarked = false,
    int limit = 120,
  }) async {
    final all = await readVaultQuestions();
    if (all.isEmpty) return const [];
    final subjLow = subject.trim().toLowerCase();
    final stLow = status.trim().toLowerCase();
    final out = <Map<String, dynamic>>[];
    for (final m in all) {
      final isMcq = m['is_mcq'] == true || m['is_mcq'] == 1;
      final mcqAns = '${m['mcq_answer'] ?? ''}'.trim().toUpperCase();
      final hasValidAns = mcqAns == 'A' || mcqAns == 'B' || mcqAns == 'C' || mcqAns == 'D';
      final paper = '${m['paper'] ?? ''}'.toLowerCase();
      final isP1b = paper.contains('paper 1b') || paper == '1b';
      if (isP1b || (!isMcq && !hasValidAns)) continue;
      if (subjLow.isNotEmpty && '${m['subject_name'] ?? ''}'.trim().toLowerCase() != subjLow) continue;
      final mSt = '${m['mastery_status'] ?? 'unseen'}'.trim().toLowerCase();
      if (stLow == 'mistakes' && mSt != 'wrong' && mSt != 'partial') continue;
      if (stLow == 'unseen' && mSt.isNotEmpty && mSt != 'unseen') continue;
      if (stLow.isNotEmpty && stLow != 'mistakes' && stLow != 'unseen' && mSt != stLow) continue;
      if (bookmarked && !(m['is_bookmarked'] == true || m['is_bookmarked'] == 1)) continue;
      out.add(m);
      if (out.length >= limit) break;
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> queryOfflineConcepts({
    String subject = '',
    String level = '',
    String noteKey = '',
    bool dueOnly = true,
  }) async {
    final all = await readVaultConcepts();
    if (all.isEmpty) return const [];
    final now = DateTime.now().toUtc();
    final subjLow = subject.trim().toLowerCase();
    final lvlUp = level.trim().toUpperCase();
    final nk = noteKey.trim();
    final out = <Map<String, dynamic>>[];
    for (final raw in all) {
      if (subjLow.isNotEmpty && '${raw['subject_name'] ?? ''}'.trim().toLowerCase() != subjLow) continue;
      final mLvl = '${raw['level'] ?? ''}'.trim().toUpperCase();
      if (lvlUp.isNotEmpty && mLvl.isNotEmpty && mLvl != lvlUp) continue;
      if (nk.isNotEmpty && '${raw['note_key'] ?? ''}'.trim() != nk) continue;
      if (dueOnly) {
        final dueStr = '${raw['due_at'] ?? ''}'.trim();
        final dueDt = DateTime.tryParse(dueStr)?.toUtc();
        if (dueDt != null && dueDt.isAfter(now)) continue;
      }
      final copy = Map<String, dynamic>.from(raw);
      copy['next_intervals'] ??= const {'again': '10m', 'hard': '1d', 'good': '4d', 'easy': '10d'};
      out.add(copy);
    }
    return out;
  }

  // ---------- Persistent Offline Vault Media + Bounded Temp Cache ----------
  Future<bool> hasVaultMedia(String url) async {
    if (_scope == 'anon') return false;
    try {
      final dir = (await _vaultMediaDir()).path;
      for (final candidate in _imageUrlCandidates(url)) {
        if (await File('$dir/${_hashKey(candidate)}.bin').exists()) return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<void> writeVaultMedia(String url, Uint8List bytes) async {
    if (_scope == 'anon' || bytes.isEmpty || bytes.length > 10 * 1024 * 1024) return;
    try {
      final f = File('${(await _vaultMediaDir()).path}/${_hashKey(url)}.bin');
      await _atomicWriteBytes(f, bytes);
    } catch (_) {}
  }

  Future<Directory> _imgCacheDir() async {
    final dir = Directory('${(await _temp()).path}/pp_img_cache/$_scope');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Candidate cache URLs for [url]: tries the exact URL first, then equivalent PaperPilot hosts
  /// (`www.paperpilot.page` <-> `ibpaperpilot.onrender.com`) so cached offline media survives domain migration.
  static List<String> _imageUrlCandidates(String url) {
    final trimmed = url.trim();
    final out = <String>[trimmed];
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.host.isEmpty) return out;
    final host = parsed.host.toLowerCase();
    final primaryHost = Uri.tryParse(kDefaultServer)?.host.toLowerCase() ?? '';
    final fallbackHost = Uri.tryParse(kFallbackServer)?.host.toLowerCase() ?? '';
    const knownHosts = {
      'www.paperpilot.page',
      'paperpilot.page',
      'www.studylantern.net',
      'studylantern.net',
      'ibpaperpilot.onrender.com',
    };
    if (host == primaryHost || host == fallbackHost || knownHosts.contains(host)) {
      for (final alt in {primaryHost, fallbackHost, ...knownHosts}) {
        if (alt.isEmpty || alt == host) continue;
        final candidate = parsed.replace(host: alt).toString();
        if (!out.contains(candidate)) out.add(candidate);
      }
    }
    return out;
  }

  Future<Uint8List?> readCachedImage(String url) async {
    if (_scope == 'anon') return null;
    try {
      final vaultDir = (await _vaultMediaDir()).path;
      final imgDir = (await _imgCacheDir()).path;
      for (final candidate in _imageUrlCandidates(url)) {
        final key = _hashKey(candidate);
        // 1) Check persistent Full Offline Vault media first (never auto-evicted).
        final vf = File('$vaultDir/$key.bin');
        if (await vf.exists()) return await vf.readAsBytes();
        // 2) Fall back to bounded user-scoped temporary image cache.
        final f = File('$imgDir/$key.bin');
        if (await f.exists()) return await f.readAsBytes();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedImage(String url, Uint8List bytes) async {
    if (_scope == 'anon' || bytes.isEmpty || bytes.length > 8 * 1024 * 1024) return;
    try {
      final dir = await _imgCacheDir();
      final f = File('${dir.path}/${_hashKey(url)}.bin');
      await _atomicWriteBytes(f, bytes); // a cut-off image would be shown, and saved for offline use, for good
      // Lightweight eviction if > 160 cached images.
      final entries = await dir.list().where((e) => e is File).cast<File>().toList();
      if (entries.length > 160) {
        entries.sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
        for (final old in entries.take(entries.length - 120)) {
          try {
            await old.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Calculates total bytes used on-device by the user's offline vault, note PDFs, and caches.
  Future<int> computeVaultStorageBytes() async {
    if (_scope == 'anon') return 0;
    var total = 0;
    Future<void> sumDir(Directory d) async {
      if (!await d.exists()) return;
      try {
        await for (final entity in d.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              total += await entity.length();
            } catch (_) {}
          }
        }
      } catch (_) {}
    }

    final sup = await _support();
    await sumDir(Directory('${sup.path}/pp_vault/$_scope'));
    await sumDir(Directory('${sup.path}/pp_cache/$_scope'));
    final docs = await _docs();
    await sumDir(Directory('${docs.path}/pp_packs/$_scope'));
    try {
      await for (final entity in docs.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
          if (name.startsWith('pp_note_') && name.endsWith('.pdf')) {
            total += await entity.length();
          }
        }
      }
    } catch (_) {}
    return total;
  }

  /// Counts actual unique downloaded exam/markscheme diagram files on disk.
  Future<int> computeVaultMediaCount() async {
    if (_scope == 'anon') return 0;
    try {
      final d = await _vaultMediaDir();
      if (!await d.exists()) return 0;
      var count = 0;
      await for (final entity in d.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.bin')) count++;
      }
      return count;
    } catch (_) {
      return 0;
    }
  }

  /// Counts actual downloaded revision note PDF files on disk.
  Future<int> computeVaultPdfCount() async {
    if (_scope == 'anon') return 0;
    try {
      final docs = await _docs();
      final pdfRe = RegExp(r'pp_note_\d+(?:_book)?\.pdf$');
      var count = 0;
      await for (final entity in docs.list(followLinks: false)) {
        if (entity is File && pdfRe.hasMatch(entity.path)) count++;
      }
      return count;
    } catch (_) {
      return 0;
    }
  }

  /// Clears downloaded offline bundle & cached note PDFs (keeps user signed in).
  Future<void> clearOfflineVault() async {
    _memVaultQuestions = null;
    _memVaultConcepts = null;
    _memVaultNotes = null;
    _memVaultMeta = null;
    if (_scope == 'anon') return;
    try {
      final sup = await _support();
      final v = Directory('${sup.path}/pp_vault/$_scope');
      if (await v.exists()) await v.delete(recursive: true);
    } catch (_) {}
    try {
      final docs = await _docs();
      await for (final entity in docs.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
          if (name.startsWith('pp_note_') && name.endsWith('.pdf')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  // ---------- Privacy-Strict Logout Wipe ----------
  /// [keepUnsent]: another student signs in after a session ended. Changes that were never sent stay in this app's
  /// private storage, under the account that made them, and go out when that student signs in again. After a sign-out
  /// only the changes of the student who signs out are deleted (they were asked first).
  Future<void> purgeAllUserData({bool keepUnsent = false, String? scope}) async {
    final mine = (scope != null && scope.isNotEmpty && scope != 'anon') ? scope : _scope;
    _memJson.clear();
    _memVaultQuestions = null;
    _memVaultConcepts = null;
    _memVaultNotes = null;
    _memLocalAttempts = null;
    _memVaultMeta = null;
    _scope = 'anon';
    _endedScope = 'anon';
    try {
      final sup = await _support();
      for (final sub in ['pp_cache', 'pp_vault']) {
        final d = Directory('${sup.path}/$sub');
        if (await d.exists()) await d.delete(recursive: true);
      }
      final box = Directory('${sup.path}/pp_outbox');
      if (!keepUnsent && mine != 'anon' && await box.exists()) {
        // In turn, so that a change just being written does not bring the file back
        await _withOutboxLock((_) async {
          _unstoredOutbox.remove(mine);
          await for (final e in box.list()) {
            if (e.uri.pathSegments.last.startsWith('$mine.')) await e.delete(recursive: true);
          }
        });
      }
    } catch (_) {}
    try {
      final docs = await _docs();
      final packs = Directory('${docs.path}/pp_packs');
      if (await packs.exists()) await packs.delete(recursive: true);
      await for (final entity in docs.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
          if (name.startsWith('pp_note_') && name.endsWith('.pdf')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    try {
      final tmp = await _temp();
      final img = Directory('${tmp.path}/pp_img_cache');
      if (await img.exists()) await img.delete(recursive: true);
    } catch (_) {}
  }
}
