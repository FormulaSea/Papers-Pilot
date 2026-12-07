import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'models.dart';
import 'offline_store.dart';

/// Tiered Lossless Offline Study Vault downloader & incremental refresher.
/// Never downscales or lossy-recompresses exam scans or PDFs — preserves 100% original
/// lossless quality (identical to web & crisp in the 6-palette PDF Builder):
///  - Tier 1 (`downloadCoreVault`): Fast lightweight sync (~15-25 MB) with all question
///    metadata, concept flashcards, vector HTML notes, and priority mistake scans.
///  - Tier 2 (`pinSubjectOffline`): Pin any single IB subject's full untouched lossless
///    exam PNGs + full revision PDFs + canvases + margin notes offline on demand.
///  - Full Wi-Fi Sync (`downloadFullVault`): Mirror everything in one tap.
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
  String? activeSubjectPin;

  OfflineVaultMeta meta = const OfflineVaultMeta();
  int storageBytes = 0;

  Future<void> refreshStats() async {
    final store = OfflineStore.instance;
    final stored = await store.readVaultMeta();
    final diskPdfs = await store.computeVaultPdfCount();
    final diskMedia = await store.computeVaultMediaCount();
    storageBytes = await store.computeVaultStorageBytes();
    if (stored.hasData && (stored.pdfCount != diskPdfs || stored.mediaCount != diskMedia)) {
      meta = OfflineVaultMeta(
        downloadedAt: stored.downloadedAt,
        subjects: stored.subjects,
        pinnedSubjects: stored.pinnedSubjects,
        questionCount: stored.questionCount,
        noteCount: stored.noteCount,
        pdfCount: diskPdfs,
        conceptCount: stored.conceptCount,
        mediaCount: diskMedia,
        complete: stored.complete,
        downloadTier: stored.downloadTier,
      );
      await store.writeVaultMeta(meta);
    } else {
      meta = stored;
    }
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

  /// Quick download for the student's configured subjects: questions, priority diagrams,
  /// flashcards, and full revision note PDFs so every note opens offline without error.
  Future<bool> downloadCoreVault({required User? user, bool forceRedownloadPdfs = false}) => downloadFullVault(
        user: user,
        includeAllSubjects: false,
        includeImages: true,
        includeNotePdfs: true,
        maxImagesLimit: 180,
        forceRedownloadPdfs: forceRedownloadPdfs,
      );

  /// Tier 2: Pin a specific IB subject offline at 100% original lossless quality
  /// (all original exam/markscheme PNGs + all full revision note PDFs for that subject).
  Future<bool> pinSubjectOffline({
    required User? user,
    required String subjectName,
    bool includeNotePdfs = true,
    bool forceRedownloadPdfs = false,
  }) async {
    if (running || subjectName.trim().isEmpty) return false;
    running = true;
    _cancelRequested = false;
    activeSubjectPin = subjectName;
    progress = 0.03;
    stage = 'Fetching $subjectName questions…';
    error = null;
    doneItems = 0;
    totalItems = 0;
    notifyListeners();

    final api = Api.instance;
    final store = OfflineStore.instance;
    final startScope = store.userScope;
    bool aborted() => _cancelRequested || store.userScope != startScope || startScope == 'anon';
    final targetLow = subjectName.trim().toLowerCase();

    try {
      // 1. Download all questions for this specific subject and merge into vault
      final existing = List<Map<String, dynamic>>.from(await store.readVaultQuestions());
      final byId = <int, Map<String, dynamic>>{
        for (final m in existing) ((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0: m,
      }..remove(0);

      final subjQuestions = <Map<String, dynamic>>[];
      var page = 1;
      var totalQ = 1;
      const pageSize = 100;
      while (page <= 20 && subjQuestions.length < totalQ) {
        if (aborted()) return _abort();
        final res = asMap(await api.get('/api/bank', query: {
          'subject': subjectName,
          'page': '$page',
          'page_size': '$pageSize',
          'sort': 'year_desc',
        }));
        totalQ = asInt(res['total_matching'], asInt(res['total']));
        final items = asList(res['questions'] ?? res['items']).map((e) => asMap(e)).toList();
        if (items.isEmpty) break;
        subjQuestions.addAll(items);
        for (final m in items) {
          final id = ((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0;
          if (id > 0) byId[id] = m;
        }
        stage = '$subjectName questions (${subjQuestions.length}${totalQ > 0 ? ' / $totalQ' : ''})…';
        progress = 0.05 + 0.20 * (totalQ > 0 ? (subjQuestions.length / totalQ).clamp(0.0, 1.0) : 0.5);
        notifyListeners();
        if (items.length < pageSize) break;
        page++;
      }
      final mergedQuestions = byId.values.toList();
      if (aborted()) return _abort();
      await store.writeVaultQuestions(mergedQuestions);
      if (aborted()) return _abort();

      // 2. Download this subject's Revision Notes + Canvases + Full Lossless PDFs
      stage = 'Saving $subjectName revision notes & PDFs…';
      progress = 0.28;
      notifyListeners();
      final nRes = asMap(await api.get('/api/notes', query: {'source': 'library'}));
      if (aborted()) return _abort();
      await store.writeJson('notes_library', nRes);
      final rawNotes = asList(nRes['notes']).map((e) => asMap(e)).toList();
      final subjNotes = rawNotes.where((m) => '${m['subject_name'] ?? ''}'.trim().toLowerCase() == targetLow).toList();
      final docs = await getApplicationDocumentsDirectory();
      for (var i = 0; i < subjNotes.length; i++) {
        if (aborted()) return _abort();
        final n = Note(subjNotes[i]);
        if (n.id <= 0) continue;
        stage = '$subjectName note ${i + 1} / ${subjNotes.length}…';
        progress = 0.28 + 0.32 * ((i + 1) / subjNotes.length);
        notifyListeners();
        try {
          final nc = asMap(await api.get('/api/notes/${n.id}/content'));
          if (!aborted()) await store.writeJson('note_content:${n.id}', nc);
        } catch (_) {}
        try {
          final cv = asMap(await api.get('/api/notes/${n.id}/canvas'));
          if (!aborted()) await store.writeJson('note_canvas:${n.id}', cv);
        } catch (_) {}
        if (includeNotePdfs && n.hasPdf) {
          if (aborted()) return _abort();
          final pdfFile = File('${docs.path}/pp_note_${n.id}.pdf');
          var alreadyValid = false;
          if (!forceRedownloadPdfs && await pdfFile.exists()) {
            try {
              final existingBytes = await pdfFile.readAsBytes();
              alreadyValid = Api.isValidPdfBytes(existingBytes);
              if (!alreadyValid) await pdfFile.delete();
            } catch (_) {}
          }
          if (!alreadyValid) {
            try {
              final bytes = await api.downloadNotePdf(n.id);
              if (aborted()) return _abort();
              final tmp = File('${pdfFile.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
              await tmp.writeAsBytes(bytes, flush: true);
              await tmp.rename(pdfFile.path);
            } catch (_) {}
          }
        }
      }
      if (aborted()) return _abort();

      // 3. Download untouched original exam & markscheme PNGs for this subject
      final urlSet = <String>{};
      for (final m in subjQuestions) {
        for (final u in [...asList(m['question_urls']), ...asList(m['markscheme_urls'])]) {
          final s = '$u'.trim();
          if (s.isNotEmpty && !s.startsWith('data:')) urlSet.add(s);
        }
      }
      await _fetchMediaBatch(api, store, urlSet.toList(), subjectName, 0.60, 0.96, startScope: startScope);
      if (aborted()) return _abort();

      final prevMeta = await store.readVaultMeta();
      final nextPinned = {...prevMeta.pinnedSubjects, subjectName}.toList()..sort();
      final nextSubjects = {...prevMeta.subjects, subjectName}.toList()..sort();
      final totalPdfsOnDisk = await store.computeVaultPdfCount();
      final totalMediaOnDisk = await store.computeVaultMediaCount();
      meta = OfflineVaultMeta(
        downloadedAt: DateTime.now(),
        subjects: nextSubjects,
        pinnedSubjects: nextPinned,
        questionCount: mergedQuestions.length,
        noteCount: rawNotes.length,
        pdfCount: totalPdfsOnDisk,
        conceptCount: prevMeta.conceptCount,
        mediaCount: totalMediaOnDisk,
        complete: prevMeta.complete,
        downloadTier: prevMeta.complete ? 'full' : 'quick',
      );
      await store.writeVaultMeta(meta);
      storageBytes = await store.computeVaultStorageBytes();
      progress = 1.0;
      stage = '$subjectName saved offline';
      running = false;
      activeSubjectPin = null;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      error = e.message;
      running = false;
      activeSubjectPin = null;
      stage = '';
      notifyListeners();
      return false;
    } catch (e) {
      error = 'Download interrupted: $e';
      running = false;
      activeSubjectPin = null;
      stage = '';
      notifyListeners();
      return false;
    }
  }

  /// Downloads the complete offline bundle for the signed-in student's subjects
  /// (or all subjects if `includeAllSubjects` is true). Incremental: already-cached
  /// original images and PDFs are skipped automatically.
  Future<bool> downloadFullVault({
    required User? user,
    bool includeAllSubjects = false,
    bool includeImages = true,
    bool includeNotePdfs = true,
    int? maxImagesLimit,
    bool forceRedownloadPdfs = false,
  }) async {
    if (running) return false;
    running = true;
    _cancelRequested = false;
    activeSubjectPin = null;
    progress = 0.02;
    stage = 'Connecting to PaperPilot Cloud…';
    error = null;
    doneItems = 0;
    totalItems = 0;
    notifyListeners();

    final api = Api.instance;
    final store = OfflineStore.instance;
    final startScope = store.userScope;
    bool aborted() => _cancelRequested || store.userScope != startScope || startScope == 'anon';
    final myOnly = !includeAllSubjects && (user?.subjects.isNotEmpty ?? false);
    final subjectNames = myOnly ? user!.subjects.map((s) => s.subject).toList() : <String>[];
    var failedItems = 0;

    try {
      // 1. Snapshot Home, Study Plan & Analytics in parallel (fails fast if offline)
      stage = 'Syncing study plan & exam dates…';
      progress = 0.05;
      notifyListeners();
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      var offlineHits = 0;
      ApiException? firstOffline;
      await Future.wait([
        () async {
          try {
            await store.writeJson('home', await api.get('/api/home', query: {'tz_offset': '$tz'}));
          } on ApiException catch (e) {
            if (e.offline) {
              offlineHits++;
              firstOffline ??= e;
            }
          } catch (_) {}
        }(),
        () async {
          try {
            await store.writeJson('study_plan', await api.get('/api/study-plan', query: {'tz_offset': '$tz'}));
          } on ApiException catch (e) {
            if (e.offline) {
              offlineHits++;
              firstOffline ??= e;
            }
          } catch (_) {}
        }(),
        () async {
          try {
            await store.writeJson('analytics', await api.get('/api/analytics'));
          } on ApiException catch (e) {
            if (e.offline) {
              offlineHits++;
              firstOffline ??= e;
            }
          } catch (_) {}
        }(),
      ]);
      if (aborted()) return _abort();
      if (offlineHits == 3 && firstOffline != null) throw firstOffline!;

      // 2. Paginate all questions for student's syllabus
      stage = 'Downloading question bank…';
      progress = 0.10;
      notifyListeners();
      final allQuestions = <Map<String, dynamic>>[];
      var page = 1;
      var totalQ = 1;
      const pageSize = 100;
      const maxPages = 35;
      while (page <= maxPages && allQuestions.length < totalQ) {
        if (aborted()) return _abort();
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
      if (aborted()) return _abort();
      // Preserve separately pinned subjects' questions when running a my-subjects-only Quick Download!
      if (myOnly) {
        final prevMetaCheck = await store.readVaultMeta();
        final pinnedLow = prevMetaCheck.pinnedSubjects.map((s) => s.trim().toLowerCase()).toSet();
        if (pinnedLow.isNotEmpty) {
          final existingQ = await store.readVaultQuestions();
          final mergedById = <int, Map<String, dynamic>>{};
          for (final m in existingQ) {
            final sLow = '${m['subject_name'] ?? ''}'.trim().toLowerCase();
            final id = ((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0;
            if (id > 0 && pinnedLow.contains(sLow)) mergedById[id] = m;
          }
          for (final m in allQuestions) {
            final id = ((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0;
            if (id > 0) mergedById[id] = m;
          }
          await store.writeVaultQuestions(mergedById.values.toList());
        } else {
          await store.writeVaultQuestions(allQuestions);
        }
      } else {
        await store.writeVaultQuestions(allQuestions);
      }
      if (aborted()) return _abort();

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
        if (!aborted()) await store.writeVaultConcepts(allConcepts);
      } catch (_) {
        failedItems++;
      }
      if (aborted()) return _abort();

      // 4. Download Revision Notes library + vector HTML content/annotations + canvases + optional PDFs
      stage = 'Downloading revision notes…';
      progress = 0.40;
      notifyListeners();
      var allNotes = <Map<String, dynamic>>[];
      try {
        final nRes = asMap(await api.get('/api/notes', query: {'source': 'library'}));
        if (!aborted()) await store.writeJson('notes_library', nRes);
        final rawNotes = asList(nRes['notes']).map((e) => asMap(e)).toList();
        final mySubjSet = subjectNames.map((s) => s.toLowerCase()).toSet();
        allNotes = myOnly && mySubjSet.isNotEmpty
            ? rawNotes.where((m) => mySubjSet.contains('${m['subject_name'] ?? ''}'.trim().toLowerCase())).toList()
            : rawNotes;
        if (!aborted()) await store.writeVaultNotes(allNotes);

        final docs = await getApplicationDocumentsDirectory();
        for (var i = 0; i < allNotes.length; i++) {
          if (aborted()) return _abort();
          final n = Note(allNotes[i]);
          if (n.id <= 0) continue;
          stage = 'Saving revision note ${i + 1} / ${allNotes.length}…';
          progress = 0.40 + 0.22 * ((i + 1) / allNotes.length);
          notifyListeners();
          try {
            final nc = asMap(await api.get('/api/notes/${n.id}/content'));
            if (!aborted()) await store.writeJson('note_content:${n.id}', nc);
          } catch (_) {
            failedItems++;
          }
          try {
            final cv = asMap(await api.get('/api/notes/${n.id}/canvas'));
            if (!aborted()) await store.writeJson('note_canvas:${n.id}', cv);
          } catch (_) {
            failedItems++;
          }
          if (includeNotePdfs && n.hasPdf) {
            if (aborted()) return _abort();
            final pdfFile = File('${docs.path}/pp_note_${n.id}.pdf');
            var alreadyValid = false;
            if (!forceRedownloadPdfs && await pdfFile.exists()) {
              try {
                final existingBytes = await pdfFile.readAsBytes();
                alreadyValid = Api.isValidPdfBytes(existingBytes);
                if (!alreadyValid) await pdfFile.delete();
              } catch (_) {}
            }
            if (!alreadyValid) {
              try {
                final bytes = await api.downloadNotePdf(n.id);
                if (aborted()) return _abort();
                final tmp = File('${pdfFile.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
                await tmp.writeAsBytes(bytes, flush: true);
                await tmp.rename(pdfFile.path);
              } catch (_) {
                failedItems++;
              }
            }
          }
        }
      } catch (_) {
        failedItems++;
      }
      if (aborted()) return _abort();

      // 5. Prefetch untouched original Question + Markscheme + Concept Card images
      // Prioritize mistakes & unseen questions first when `maxImagesLimit` is set (Core Fast Pack).
      if (includeImages) {
        final prioritized = List<Map<String, dynamic>>.from(allQuestions);
        if (maxImagesLimit != null) {
          int rank(Map<String, dynamic> m) {
            final st = '${m['mastery_status'] ?? ''}'.toLowerCase();
            if (st == 'wrong') return 0;
            if (st == 'partial') return 1;
            if (st.isEmpty || st == 'unseen') return 2;
            return 3;
          }

          prioritized.sort((a, b) => rank(a).compareTo(rank(b)));
        }
        final urlSet = <String>{};
        for (final m in prioritized) {
          for (final u in [...asList(m['question_urls']), ...asList(m['markscheme_urls'])]) {
            final s = '$u'.trim();
            if (s.isNotEmpty && !s.startsWith('data:')) {
              urlSet.add(s);
              if (maxImagesLimit != null && urlSet.length >= maxImagesLimit) break;
            }
          }
          if (maxImagesLimit != null && urlSet.length >= maxImagesLimit) break;
        }
        final imgRe = RegExp(r'\[\[IMG:([^\]]+)\]\]');
        for (final c in allConcepts) {
          for (final field in const ['front_text', 'back_text', 'front', 'back']) {
            for (final match in imgRe.allMatches('${c[field] ?? ''}')) {
              final s = (match.group(1) ?? '').trim();
              if (s.isNotEmpty && !s.startsWith('data:')) urlSet.add(s);
            }
          }
        }

        final savedMediaCount = await _fetchMediaBatch(api, store, urlSet.toList(), 'exam diagrams', 0.62, 0.98, startScope: startScope);
        if (urlSet.isNotEmpty && savedMediaCount < urlSet.length) {
          failedItems += (urlSet.length - savedMediaCount);
        }
        if (aborted()) return _abort();
      }

      // 6. Persist Vault Metadata
      final finalSubjects = List<String>.from(
        subjectNames.isNotEmpty
            ? subjectNames
            : allQuestions.map((m) => '${m['subject_name'] ?? ''}'.trim()).where((s) => s.isNotEmpty).toSet(),
      )..sort();
      final prevMeta = await store.readVaultMeta();
      final isFull = includeNotePdfs && maxImagesLimit == null && failedItems == 0;
      final pinned = List<String>.from(
        isFull
            ? {...prevMeta.pinnedSubjects, ...finalSubjects}
            : prevMeta.pinnedSubjects,
      )..sort();
      final totalPdfsOnDisk = await store.computeVaultPdfCount();
      final totalMediaOnDisk = await store.computeVaultMediaCount();

      meta = OfflineVaultMeta(
        downloadedAt: DateTime.now(),
        subjects: finalSubjects,
        pinnedSubjects: pinned,
        questionCount: allQuestions.length,
        noteCount: allNotes.length,
        pdfCount: totalPdfsOnDisk,
        conceptCount: allConcepts.length,
        mediaCount: totalMediaOnDisk,
        complete: isFull,
        downloadTier: isFull ? 'full' : 'quick',
      );
      await store.writeVaultMeta(meta);
      storageBytes = await store.computeVaultStorageBytes();
      progress = 1.0;
      if (failedItems > 0) {
        error = '$failedItems file${failedItems == 1 ? '' : 's'} couldn\'t be downloaded — retry on a stable connection.';
        stage = 'Partially downloaded ($failedItems skipped)';
      } else {
        stage = 'Download complete';
      }
      running = false;
      notifyListeners();
      return failedItems == 0;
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

  Future<int> _fetchMediaBatch(
    Api api,
    OfflineStore store,
    List<String> urls,
    String label,
    double startP,
    double endP, {
    String? startScope,
  }) async {
    totalItems = urls.length;
    doneItems = 0;
    var savedMedia = 0;
    const concurrency = 4;
    var cursor = 0;

    Future<void> worker() async {
      while (!_cancelRequested && (startScope == null || store.userScope == startScope)) {
        final idx = cursor++;
        if (idx >= urls.length) break;
        final u = urls[idx];
        try {
          if (await store.hasVaultMedia(u)) {
            savedMedia++;
          } else {
            // Reuse already-viewed disk cache instead of downloading the same image twice.
            final existing = await store.readCachedImage(u);
            if (existing != null && existing.isNotEmpty) {
              await store.writeVaultMedia(u, existing);
              savedMedia++;
            } else {
              final bytes = await api.bytes(u, withAuth: api.isSameOrigin(u));
              if (bytes.isNotEmpty) {
                await store.writeVaultMedia(u, bytes);
                savedMedia++;
              }
            }
          }
        } catch (_) {}
        doneItems++;
        if (doneItems % 6 == 0 || doneItems == urls.length) {
          stage = 'Saving $label ($doneItems / ${urls.length})…';
          progress = startP + (endP - startP) * (urls.isEmpty ? 1.0 : doneItems / urls.length);
          notifyListeners();
        }
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));
    return savedMedia;
  }

  bool _abort() {
    running = false;
    _cancelRequested = false;
    activeSubjectPin = null;
    stage = 'Download paused';
    notifyListeners();
    return false;
  }
}
