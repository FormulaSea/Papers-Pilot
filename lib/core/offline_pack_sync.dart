import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'models.dart';
import 'offline_store.dart';

/// One-tap Full Offline Study Vault downloader & incremental refresher.
/// Downloads past-paper questions, question/markscheme images, revision notes
/// (HTML + PDFs + drawings + margin notes), concept flashcards, and syllabus snapshots
/// into the user-isolated persistent `OfflineStore` vault so students can study,
/// solve, draw, and receive deterministic offline reports with zero connectivity.
class OfflineVaultSync extends ChangeNotifier {
  OfflineVaultSync._();
  static final OfflineVaultSync instance = OfflineVaultSync._();

  bool running = false;
  bool _cancelRequested = false;
  double progress = 0.0; // 0..1
  String stage = '';
  String? error;
  int doneItems = 0;
  int totalItems = 0;

  OfflineVaultMeta meta = const OfflineVaultMeta();
  int storageBytes = 0;

  Future<void> refreshStats() async {
    meta = await OfflineStore.instance.readVaultMeta();
    storageBytes = await OfflineStore.instance.computeVaultStorageBytes();
    notifyListeners();
  }

  void cancel() {
    if (running) {
      _cancelRequested = true;
      stage = 'Stopping download…';
      notifyListeners();
    }
  }

  Future<void> clearVault() async {
    if (running) return;
    await OfflineStore.instance.clearOfflineVault();
    await refreshStats();
  }

  /// Downloads the complete offline bundle for the signed-in student's subjects
  /// (or all subjects if `includeAllSubjects` is true). Incremental: already-cached
  /// images and PDFs are skipped automatically.
  Future<bool> downloadFullVault({
    required User? user,
    bool includeAllSubjects = false,
    bool includeImages = true,
    bool includeNotePdfs = true,
  }) async {
    if (running) return false;
    running = true;
    _cancelRequested = false;
    progress = 0.02;
    stage = 'Connecting to PaperPilot Cloud…';
    error = null;
    doneItems = 0;
    totalItems = 0;
    notifyListeners();

    final api = Api.instance;
    final store = OfflineStore.instance;
    final myOnly = !includeAllSubjects && (user?.subjects.isNotEmpty ?? false);
    final subjectNames = myOnly ? user!.subjects.map((s) => s.subject).toList() : <String>[];

    try {
      // 1. Snapshot Home, Study Plan & Analytics (exam dates + baseline streak)
      stage = 'Syncing study plan & exam dates…';
      progress = 0.05;
      notifyListeners();
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      try {
        final home = await api.get('/api/home', query: {'tz_offset': '$tz'});
        await store.writeJson('home', home);
      } catch (_) {}
      try {
        final plan = await api.get('/api/study-plan', query: {'tz_offset': '$tz'});
        await store.writeJson('study_plan', plan);
      } catch (_) {}
      try {
        final an = await api.get('/api/analytics');
        await store.writeJson('analytics', an);
      } catch (_) {}
      if (_cancelRequested) return _abort();

      // 2. Paginate all questions for student's syllabus
      stage = 'Downloading question bank…';
      progress = 0.10;
      notifyListeners();
      final allQuestions = <Map<String, dynamic>>[];
      var page = 1;
      var totalQ = 1;
      const pageSize = 100;
      const maxPages = 35; // Up to 3,500 questions safely
      while (page <= maxPages && allQuestions.length < totalQ) {
        if (_cancelRequested) return _abort();
        final q = <String, String>{
          'page': '$page',
          'page_size': '$pageSize',
          'sort': 'year_desc',
          if (myOnly) 'my_subjects_only': 'true',
        };
        final res = asMap(await api.get('/api/bank', query: q));
        totalQ = asInt(res['total_matching'], asInt(res['total']));
        final items = asList(res['questions'] ?? res['items']).map((e) => asMap(e)).toList();
        if (items.isEmpty) break;
        allQuestions.addAll(items);
        stage = 'Downloading questions (${allQuestions.length}${totalQ > 0 ? ' / $totalQ' : ''})…';
        progress = 0.10 + 0.22 * (totalQ > 0 ? (allQuestions.length / totalQ).clamp(0.0, 1.0) : 0.5);
        notifyListeners();
        if (items.length < pageSize) break;
        page++;
      }
      await store.writeVaultQuestions(allQuestions);
      if (_cancelRequested) return _abort();

      // 3. Download Concept Flashcards (all due + future)
      stage = 'Downloading concept flashcards…';
      progress = 0.34;
      notifyListeners();
      var allConcepts = <Map<String, dynamic>>[];
      try {
        final cRes = asMap(await api.get('/api/concept-cards', query: {
          'due_only': 'false',
          'limit': '500',
          if (myOnly) 'my_subjects_only': 'true',
        }));
        allConcepts = asList(cRes['cards'] ?? cRes['items']).map((e) => asMap(e)).toList();
        await store.writeVaultConcepts(allConcepts);
      } catch (_) {}
      if (_cancelRequested) return _abort();

      // 4. Download Revision Notes library + note content/annotations + canvases + PDFs
      stage = 'Downloading revision notes…';
      progress = 0.40;
      notifyListeners();
      var allNotes = <Map<String, dynamic>>[];
      var downloadedPdfs = 0;
      try {
        final nRes = asMap(await api.get('/api/notes', query: {'source': 'library'}));
        await store.writeJson('notes_library', nRes);
        final rawNotes = asList(nRes['notes']).map((e) => asMap(e)).toList();
        final mySubjSet = subjectNames.map((s) => s.toLowerCase()).toSet();
        allNotes = myOnly && mySubjSet.isNotEmpty
            ? rawNotes.where((m) => mySubjSet.contains('${m['subject_name'] ?? ''}'.trim().toLowerCase())).toList()
            : rawNotes;
        if (allNotes.isEmpty) allNotes = rawNotes;
        await store.writeVaultNotes(allNotes);

        final docs = await getApplicationDocumentsDirectory();
        for (var i = 0; i < allNotes.length; i++) {
          if (_cancelRequested) return _abort();
          final n = Note(allNotes[i]);
          if (n.id <= 0) continue;
          stage = 'Saving revision note ${i + 1} / ${allNotes.length}…';
          progress = 0.40 + 0.22 * ((i + 1) / allNotes.length);
          notifyListeners();
          try {
            final full = asMap(await api.get('/api/notes/${n.id}/content'));
            await store.writeJson('note_content:${n.id}', full);
          } catch (_) {}
          try {
            final canvas = asMap(await api.get('/api/notes/${n.id}/canvas'));
            await store.writeJson('note_canvas:${n.id}', canvas);
          } catch (_) {}
          if (includeNotePdfs && n.hasPdf) {
            final pdfFile = File('${docs.path}/pp_note_${n.id}.pdf');
            if (await pdfFile.exists() && await pdfFile.length() > 100) {
              downloadedPdfs++;
            } else {
              try {
                var url = '/api/notes/${n.id}/pdf';
                var withAuth = true;
                try {
                  final meta = asMap(await api.get('/api/notes/${n.id}/pdf', query: {'resolve': '1'}));
                  if (asStr(meta['url']).isNotEmpty) {
                    url = asStr(meta['url']);
                    withAuth = !asBool(meta['external']);
                  }
                } catch (_) {}
                final bytes = await api.bytes(url, withAuth: withAuth);
                if (bytes.length > 100) {
                  await pdfFile.writeAsBytes(bytes, flush: true);
                  downloadedPdfs++;
                }
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
      if (_cancelRequested) return _abort();

      // 5. Prefetch Question + Markscheme + Concept Card images into persistent vault media
      var savedMedia = 0;
      if (includeImages) {
        final urlSet = <String>{};
        for (final m in allQuestions) {
          for (final u in asList(m['question_urls'])) {
            final s = '$u'.trim();
            if (s.isNotEmpty && !s.startsWith('data:')) urlSet.add(s);
          }
          for (final u in asList(m['markscheme_urls'])) {
            final s = '$u'.trim();
            if (s.isNotEmpty && !s.startsWith('data:')) urlSet.add(s);
          }
        }
        final imgRe = RegExp(r'\[\[IMG:([^\]]+)\]\]');
        for (final c in allConcepts) {
          for (final field in ['front', 'back']) {
            for (final match in imgRe.allMatches('${c[field] ?? ''}')) {
              final s = (match.group(1) ?? '').trim();
              if (s.isNotEmpty && !s.startsWith('data:')) urlSet.add(s);
            }
          }
        }

        final urls = urlSet.toList();
        totalItems = urls.length;
        doneItems = 0;
        const concurrency = 4;
        var cursor = 0;

        Future<void> worker() async {
          while (!_cancelRequested) {
            final idx = cursor++;
            if (idx >= urls.length) break;
            final u = urls[idx];
            try {
              if (await store.hasVaultMedia(u)) {
                savedMedia++;
              } else {
                final isExt = u.startsWith('http://') || u.startsWith('https://');
                final bytes = await api.bytes(u, withAuth: !isExt || u.startsWith(api.baseUrl));
                if (bytes.isNotEmpty) {
                  await store.writeVaultMedia(u, bytes);
                  savedMedia++;
                }
              }
            } catch (_) {
              // Skip individual missing/broken asset without aborting the vault download.
            }
            doneItems++;
            if (doneItems % 6 == 0 || doneItems == urls.length) {
              stage = 'Caching exam diagrams ($doneItems / ${urls.length})…';
              progress = 0.62 + 0.36 * (urls.isEmpty ? 1.0 : doneItems / urls.length);
              notifyListeners();
            }
          }
        }

        await Future.wait(List.generate(concurrency, (_) => worker()));
        if (_cancelRequested) return _abort();
      }

      // 6. Persist Vault Metadata
      final finalSubjects = subjectNames.isNotEmpty
          ? subjectNames
          : allQuestions
              .map((m) => '${m['subject_name'] ?? ''}'.trim())
              .where((s) => s.isNotEmpty)
              .toSet()
              .toList()
        ..sort();

      meta = OfflineVaultMeta(
        downloadedAt: DateTime.now(),
        subjects: finalSubjects,
        questionCount: allQuestions.length,
        noteCount: allNotes.length,
        pdfCount: downloadedPdfs,
        conceptCount: allConcepts.length,
        mediaCount: savedMedia,
        complete: true,
      );
      await store.writeVaultMeta(meta);
      storageBytes = await store.computeVaultStorageBytes();
      progress = 1.0;
      stage = 'Full offline vault ready';
      running = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      error = e.message;
      running = false;
      stage = '';
      notifyListeners();
      return false;
    } catch (e) {
      error = 'Download interrupted: $e';
      running = false;
      stage = '';
      notifyListeners();
      return false;
    }
  }

  bool _abort() {
    running = false;
    _cancelRequested = false;
    stage = 'Download paused';
    notifyListeners();
    return false;
  }
}
