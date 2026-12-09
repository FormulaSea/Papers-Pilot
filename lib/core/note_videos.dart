import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';

class NoteVideo {
  final String id;
  final String title;
  final int secs;
  final bool hl;
  const NoteVideo({required this.id, required this.title, required this.secs, required this.hl});

  String get durationLabel {
    final m = secs ~/ 60;
    final s = secs % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  int get minutes => (secs / 60).round().clamp(1, 999);
}

/// Fetches and caches `/static/note_videos.json` (Sirius Revision catalogue) and
/// matches lessons to a [Note] using the exact same rules as the Web reader.
class NoteVideoCatalog {
  static Map<String, dynamic>? _mem;
  static Future<Map<String, dynamic>?>? _inflight;
  static const _seenKey = 'pp_note_vid_seen_v1';

  static String? familyForSubject(String subject) {
    final s = subject.toLowerCase();
    if (s.contains('physics')) return 'physics';
    if (s.contains('chem')) return 'chemistry';
    if (s.contains('biolog')) return 'biology';
    if (s.contains('math') && (s.contains('analysis') || RegExp(r'\baa\b').hasMatch(s))) return 'math';
    return null;
  }

  static Future<Map<String, dynamic>?> load(Api api) {
    if (_mem != null) return Future.value(_mem);
    _inflight ??= _fetch(api).whenComplete(() => _inflight = null);
    return _inflight!;
  }

  static Future<Map<String, dynamic>?> _fetch(Api api) async {
    try {
      final raw = await api.get('/static/note_videos.json');
      final m = asMap(raw);
      if (m.isNotEmpty) {
        _mem = m;
        return m;
      }
    } catch (_) {}
    return null;
  }

  static String _normCode(String raw) {
    final t = raw
        .trim()
        .replaceFirstMapped(
          RegExp(r'^(Structure|Reactivity)\s+(\d\.\d+)', caseSensitive: false),
          (m) => '${m[1]![0].toUpperCase()}${m[2]}',
        );
    final m = RegExp(r'^([A-E]\d?\.\d+|[SR]\d\.\d+|T\.\d+)(?=\s|$|[:\-–·])', caseSensitive: false).firstMatch(t);
    return m == null ? '' : m.group(1)!.toUpperCase();
  }

  static List<NoteVideo> match(Note note, Map<String, dynamic>? data) {
    final fam = familyForSubject(note.subject);
    if (fam == null || data == null || data[fam] == null) return const [];
    final rows = <List<dynamic>>[];
    if (fam == 'math') {
      final t = (note.title.isNotEmpty ? note.title : note.topic)
          .toLowerCase()
          .replaceFirst(RegExp(r'^\s*(?:(?:sl|ahl|hl)\s*)?\d+(?:\.\d+)?\.?\s*'), '')
          .replaceAll('&', 'and')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final seenIds = <String>{};
      for (final rawB in asList(data['math'])) {
        final b = asMap(rawB);
        final pat = asStr(b['m']);
        if (pat.isEmpty) continue;
        try {
          if (!RegExp(pat, caseSensitive: false).hasMatch(t)) continue;
        } catch (_) {
          continue;
        }
        for (final rawV in asList(b['v'])) {
          if (rawV is List && rawV.length >= 4) {
            final vid = '${rawV[0]}';
            if (seenIds.add(vid)) rows.add(rawV);
          }
        }
      }
    } else {
      final code = (note.code.isNotEmpty ? note.code : _normCode(note.title)).toUpperCase();
      if (code.isEmpty) return const [];
      final famMap = asMap(data[fam]);
      for (final rawV in asList(famMap[code])) {
        if (rawV is List && rawV.length >= 4) rows.add(rawV);
      }
    }
    final isSl = note.level.toUpperCase() == 'SL';
    final out = <NoteVideo>[];
    for (final v in rows) {
      final hl = asInt(v[3]) != 0 || asBool(v[3]);
      if (isSl && hl) continue;
      out.add(NoteVideo(
        id: '${v[0]}',
        title: '${v[1]}',
        secs: asInt(v[2]),
        hl: hl,
      ));
    }
    return out;
  }

  static Future<Set<String>> seenIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_seenKey);
      if (raw == null || raw.isEmpty) return <String>{};
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.map((e) => '$e').toSet();
    } catch (_) {}
    return <String>{};
  }

  static Future<void> markSeen(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cur = (await seenIds()).toList();
      if (!cur.contains(id)) cur.add(id);
      final trimmed = cur.length > 800 ? cur.sublist(cur.length - 800) : cur;
      await prefs.setString(_seenKey, jsonEncode(trimmed));
    } catch (_) {}
  }
}
