import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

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
class OutboxEntry {
  final String id;
  final String method; // POST | PUT | PATCH | DELETE
  final String path;
  final Map<String, dynamic>? body;
  final String dedupeKey;
  final DateTime createdAt;

  const OutboxEntry({
    required this.id,
    required this.method,
    required this.path,
    this.body,
    required this.dedupeKey,
    required this.createdAt,
  });

  factory OutboxEntry.fromJson(Map<String, dynamic> m) => OutboxEntry(
        id: '${m['id'] ?? ''}',
        method: '${m['method'] ?? 'POST'}',
        path: '${m['path'] ?? ''}',
        body: m['body'] is Map ? Map<String, dynamic>.from(m['body'] as Map) : null,
        dedupeKey: '${m['dedupe_key'] ?? ''}',
        createdAt: DateTime.tryParse('${m['created_at'] ?? ''}') ?? DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'method': method,
        'path': path,
        'body': body,
        'dedupe_key': dedupeKey,
        'created_at': createdAt.toIso8601String(),
      };
}

/// User-isolated offline storage:
/// - Per-user JSON SWR cache (`pp_cache/<uid>/...`)
/// - Per-user offline write outbox (`pp_outbox/<uid>.json`)
/// - Per-user locally generated Practice Pack PDFs (`pp_packs/<uid>/...`)
/// - Bounded disk cache for immutable question/note images (`pp_img_cache/`)
class OfflineStore {
  OfflineStore._();
  static final OfflineStore instance = OfflineStore._();

  String _scope = 'anon';
  Directory? _supportDir;
  Directory? _docDir;
  Directory? _tempDir;
  final Map<String, dynamic> _memJson = {};

  void setUserScope(int? userId) {
    final next = (userId != null && userId > 0) ? 'u_$userId' : 'anon';
    if (_scope != next) {
      _scope = next;
      _memJson.clear();
    }
  }

  Future<Directory> _support() async => _supportDir ??= await getApplicationSupportDirectory();
  Future<Directory> _docs() async => _docDir ??= await getApplicationDocumentsDirectory();
  Future<Directory> _temp() async => _tempDir ??= await getTemporaryDirectory();

  static String _hashKey(String raw) => sha256.convert(utf8.encode(raw)).toString().substring(0, 32);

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
      final decoded = jsonDecode(await f.readAsString());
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
      await f.writeAsString(jsonEncode(value));
    } catch (_) {}
  }

  // ---------- Per-user Write Outbox ----------
  Future<File> _outboxFile() async {
    final dir = Directory('${(await _support()).path}/pp_outbox');
    if (!await dir.exists()) await dir.create(recursive: true);
    return File('${dir.path}/$_scope.json');
  }

  Future<List<OutboxEntry>> readOutbox() async {
    if (_scope == 'anon') return const [];
    try {
      final f = await _outboxFile();
      if (!await f.exists()) return const [];
      final raw = jsonDecode(await f.readAsString());
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => OutboxEntry.fromJson(Map<String, dynamic>.from(e))).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveOutbox(List<OutboxEntry> entries) async {
    if (_scope == 'anon') return;
    try {
      final f = await _outboxFile();
      await f.writeAsString(jsonEncode(entries.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  Future<int> enqueueWrite({
    required String method,
    required String path,
    Map<String, dynamic>? body,
    String? dedupeKey,
  }) async {
    if (_scope == 'anon') return 0;
    final list = List<OutboxEntry>.from(await readOutbox());
    final key = dedupeKey ?? '$method:$path';
    list.removeWhere((e) => e.dedupeKey == key);
    list.add(OutboxEntry(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      method: method,
      path: path,
      body: body,
      dedupeKey: key,
      createdAt: DateTime.now(),
    ));
    await _saveOutbox(list);
    return list.length;
  }

  Future<void> replaceOutbox(List<OutboxEntry> remaining) => _saveOutbox(remaining);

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
      final raw = jsonDecode(await idx.readAsString());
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
    final trimmed = safeName.isEmpty ? 'PaperPilot_Pack' : (safeName.length > 48 ? safeName.substring(0, 48) : safeName);
    final file = File('${dir.path}/${trimmed}_$id.pdf');
    await file.writeAsBytes(bytes, flush: true);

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
    await idx.writeAsString(jsonEncode(list.map((e) => e.toJson()).toList()));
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
      await idx.writeAsString(jsonEncode(list.map((e) => e.toJson()).toList()));
    }
  }

  // ---------- Bounded Disk Cache for Immutable Media Images ----------
  Future<Directory> _imgCacheDir() async {
    final dir = Directory('${(await _temp()).path}/pp_img_cache');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Uint8List?> readCachedImage(String url) async {
    try {
      final f = File('${(await _imgCacheDir()).path}/${_hashKey(url)}.bin');
      if (!await f.exists()) return null;
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> writeCachedImage(String url, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > 8 * 1024 * 1024) return;
    try {
      final dir = await _imgCacheDir();
      final f = File('${dir.path}/${_hashKey(url)}.bin');
      await f.writeAsBytes(bytes, flush: false);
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

  // ---------- Privacy-Strict Logout Wipe ----------
  Future<void> purgeAllUserData() async {
    _memJson.clear();
    _scope = 'anon';
    try {
      final sup = await _support();
      for (final sub in ['pp_cache', 'pp_outbox']) {
        final d = Directory('${sup.path}/$sub');
        if (await d.exists()) await d.delete(recursive: true);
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
