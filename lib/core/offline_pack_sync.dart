import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'day_query.dart';
import 'models.dart';
import 'notification_service.dart';
import 'offline_store.dart';
import '../widgets/common.dart' show canonicalNoteSubjectName;

String _sha256HexBytes(Uint8List bytes) => sha256.convert(bytes).toString();

/// Result of [OfflineVaultSync.paginateBank].
class BankPages {
  final List<Map<String, dynamic>> items;
  final int total;
  final bool shortfall;
  const BankPages(this.items, this.total, this.shortfall);
}

/// Tiered Lossless Offline Study Vault downloader & incremental refresher.
/// Preserves 100% original lossless exam scans and PDFs, streams real-time byte
/// progress, and runs under an Android `dataSync` foreground service so minimizing
/// or leaving the app triggers a temporarily persistent animated progress
/// notification without interrupting or crashing the download.
class OfflineVaultSync extends ChangeNotifier {
  /// The notes of these subjects, under whatever name the library keeps them (all Mathematics notes are "IB Mathematics").
  @visibleForTesting
  static List<Map<String, dynamic>> notesOf(List<Map<String, dynamic>> notes, Iterable<String> subjects) {
    final want = subjects.map(canonicalNoteSubjectName).toSet();
    return notes.where((m) => want.contains(canonicalNoteSubjectName('${m['subject_name'] ?? ''}'))).toList();
  }

  OfflineVaultSync._() {
    if (!kIsWeb && Platform.isAndroid) {
      _fgChannel.setMethodCallHandler((call) async {
        if (call.method == 'cancelRequested') {
          cancel();
        }
      });
    }
  }
  static final OfflineVaultSync instance = OfflineVaultSync._();

  static const MethodChannel _fgChannel = MethodChannel('org.paperpilot/offline_download');

  bool running = false;
  bool _cancelRequested = false;
  double progress = 0.0; // 0..1
  String stage = '';
  String? error;
  int doneItems = 0;
  int totalItems = 0;
  String? activeSubjectPin;

  // Real-time byte metrics
  int downloadedBytes = 0;
  int estimatedTotalBytes = 0;
  double bytesPerSec = 0.0;
  bool _appInBackground = false;
  String _activeTitle = 'Downloading offline files';
  DateTime _lastUiPush = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSpeedTick = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastSpeedBytes = 0;

  OfflineVaultMeta meta = const OfflineVaultMeta();
  int storageBytes = 0;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 KB';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String get formattedSizeProgress {
    if (downloadedBytes <= 0 && estimatedTotalBytes <= 0) return '';
    if (estimatedTotalBytes > 0) {
      final effTotal = downloadedBytes > estimatedTotalBytes ? downloadedBytes : estimatedTotalBytes;
      return '${formatBytes(downloadedBytes)} / ${formatBytes(effTotal)}';
    }
    return '${formatBytes(downloadedBytes)} downloaded';
  }

  String get formattedSpeed {
    if (bytesPerSec < 1024) return '';
    if (bytesPerSec < 1024 * 1024) return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }

  /// Called by app lifecycle observer so minimizing/leaving mid-download immediately
  /// refreshes the persistent Android foreground progress notification.
  void setAppInBackground(bool bg) {
    _appInBackground = bg;
    if (running && bg) {
      _pushForegroundNotification(force: true);
    }
  }

  void _resetByteTelemetry(String title) {
    _activeTitle = title;
    downloadedBytes = 0;
    estimatedTotalBytes = 0;
    bytesPerSec = 0.0;
    _lastSpeedBytes = 0;
    _lastSpeedTick = DateTime.now();
    _lastUiPush = DateTime.fromMillisecondsSinceEpoch(0);
  }

  void _addBytes(int deltaBytes, {bool notify = true}) {
    if (deltaBytes <= 0) return;
    downloadedBytes += deltaBytes;
    if (estimatedTotalBytes > 0 && downloadedBytes > estimatedTotalBytes) {
      estimatedTotalBytes = (downloadedBytes * 1.04).round();
    }
    final now = DateTime.now();
    final elapsedMs = now.difference(_lastSpeedTick).inMilliseconds;
    if (elapsedMs >= 450) {
      final inst = ((downloadedBytes - _lastSpeedBytes) * 1000.0) / elapsedMs;
      bytesPerSec = bytesPerSec <= 0 ? inst : (bytesPerSec * 0.65 + inst * 0.35);
      _lastSpeedTick = now;
      _lastSpeedBytes = downloadedBytes;
    }
    if (estimatedTotalBytes > 0) {
      final byteRatio = (downloadedBytes / estimatedTotalBytes).clamp(0.02, 0.99);
      if (byteRatio > progress) {
        progress = byteRatio;
      }
    }
    if (notify) {
      final sincePush = now.difference(_lastUiPush).inMilliseconds;
      if (sincePush >= 260) {
        _lastUiPush = now;
        notifyListeners();
        _pushForegroundNotification();
      }
    }
  }

  Future<void> _startForegroundService(String title, String body) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await NotificationService.instance.requestPermission();
    } catch (_) {}
    try {
      await _fgChannel.invokeMethod('start', {
        'title': title,
        'body': body,
        'progress': (progress * 1000).round().clamp(0, 1000),
        'max': 1000,
        'indeterminate': estimatedTotalBytes <= 0 && progress <= 0.05,
      });
    } catch (_) {}
  }

  void _pushForegroundNotification({bool force = false}) {
    if (!running || kIsWeb || !Platform.isAndroid) return;
    final pct = (progress * 100).round().clamp(0, 100);
    final sz = formattedSizeProgress;
    final spd = formattedSpeed;
    final parts = <String>[
      if (sz.isNotEmpty) sz,
      if (spd.isNotEmpty) spd,
      if (sz.isEmpty && stage.isNotEmpty) stage,
      if (pct > 0) '$pct%',
    ];
    final body = parts.isEmpty ? (stage.isNotEmpty ? stage : 'Downloading…') : parts.join(' · ');
    unawaited(
      _fgChannel.invokeMethod('update', {
        'title': _activeTitle,
        'body': body,
        'progress': (progress * 1000).round().clamp(0, 1000),
        'max': 1000,
        'indeterminate': downloadedBytes == 0 && progress <= 0.05,
      }).catchError((_) => null),
    );
  }

  Future<void> _finishForegroundService({required String title, required String body}) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _fgChannel.invokeMethod('finish', {
        'title': title,
        'body': body,
        'notifyResult': _appInBackground,
      });
    } catch (_) {}
  }

  Future<void> _stopForegroundService() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _fgChannel.invokeMethod('stop');
    } catch (_) {}
  }

  Future<void> _fetchEstimate(
    Api api, {
    String subject = '',
    bool mySubjectsOnly = true,
    bool includeImages = true,
    bool includeNotePdfs = true,
    int? maxImagesLimit,
  }) async {
    try {
      final r = asMap(await api.get('/api/offline/estimate', query: {
        if (subject.isNotEmpty) 'subject': subject,
        'my_subjects_only': mySubjectsOnly ? 'true' : 'false',
        'include_images': includeImages ? 'true' : 'false',
        'include_note_pdfs': includeNotePdfs ? 'true' : 'false',
        if (maxImagesLimit != null && maxImagesLimit > 0) 'max_images': '$maxImagesLimit',
      }));
      final tot = asInt(r['total_bytes']);
      if (tot > 0) {
        estimatedTotalBytes = tot;
        notifyListeners();
        _pushForegroundNotification(force: true);
      }
    } catch (_) {
      // Older servers without /api/offline/estimate gracefully fall back to streamed byte counting.
    }
  }

  Future<T> _retryOp<T>(Future<T> Function() fn, bool Function() aborted, {int maxAttempts = 3}) async {
    for (var attempt = 1;; attempt++) {
      if (aborted()) throw ApiException(0, 'Download paused');
      try {
        return await fn();
      } on ApiException catch (e) {
        if (e.status == 401 || e.status == 403 || e.status == 404 || attempt >= maxAttempts) rethrow;
        await Future.delayed(Duration(milliseconds: 600 * attempt * attempt));
      } catch (_) {
        if (attempt >= maxAttempts) rethrow;
        await Future.delayed(Duration(milliseconds: 600 * attempt * attempt));
      }
    }
  }

  Future<void> _cleanOrphanTempPdfs(Directory docs) async {
    try {
      await for (final ent in docs.list(followLinks: false)) {
        if (ent is File && ent.path.contains('.tmp.')) {
          try {
            await ent.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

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
    } else if (!stored.hasData && (diskPdfs > 0 || diskMedia > 0 || storageBytes > 4096)) {
      // Recover visibility if a previous download wrote files before being terminated.
      final qList = await store.readVaultQuestions();
      if (qList.isNotEmpty || diskPdfs > 0 || diskMedia > 0) {
        meta = OfflineVaultMeta(
          downloadedAt: DateTime.now(),
          subjects: qList.map((m) => '${m['subject_name'] ?? ''}'.trim()).where((s) => s.isNotEmpty).toSet().toList()..sort(),
          pinnedSubjects: const [],
          questionCount: qList.length,
          noteCount: (await store.readVaultNotes()).length,
          pdfCount: diskPdfs,
          conceptCount: (await store.readVaultConcepts()).length,
          mediaCount: diskMedia,
          complete: false,
          downloadTier: 'quick',
        );
        await store.writeVaultMeta(meta);
      } else {
        meta = stored;
      }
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
      unawaited(_stopForegroundService());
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

  /// Pages through `/api/bank` until the reported total is reached or an empty page arrives.
  /// [maxPages] is only a safety net; hitting it, or ending short of the reported total, sets `shortfall`.
  @visibleForTesting
  static Future<BankPages> paginateBank({
    required Future<Map<String, dynamic>> Function(int page) fetchPage,
    required int pageSize,
    int maxPages = 200,
    bool Function()? aborted,
    void Function(int count, int total, List<Map<String, dynamic>> items)? onProgress,
  }) async {
    final all = <Map<String, dynamic>>[];
    var total = 0;
    for (var page = 1; page <= maxPages; page++) {
      if (aborted?.call() ?? false) break;
      final res = await fetchPage(page);
      total = asInt(res['total_matching'], asInt(res['total']));
      final items = asList(res['questions'] ?? res['items']).map((e) => asMap(e)).toList();
      if (items.isEmpty) break;
      all.addAll(items);
      onProgress?.call(all.length, total, items);
      // With a reported total, keep going until it is reached; without one, a short page is the end.
      if (total > 0 ? all.length >= total : items.length < pageSize) break;
    }
    return BankPages(all, total, total > 0 && all.length < total && !(aborted?.call() ?? false));
  }

  /// Tier 2: Pin a specific IB subject offline at 100% original lossless quality.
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
    progress = 0.02;
    stage = 'Measuring $subjectName size…';
    error = null;
    doneItems = 0;
    totalItems = 0;
    _resetByteTelemetry('Downloading $subjectName');
    notifyListeners();

    final api = Api.instance;
    final store = OfflineStore.instance;
    final startScope = store.userScope;
    bool aborted() => _cancelRequested || store.userScope != startScope || startScope == 'anon';
    final targetLow = subjectName.trim().toLowerCase();
    var failedItems = 0;

    await _startForegroundService(_activeTitle, stage);

    try {
      await _fetchEstimate(
        api,
        subject: subjectName,
        mySubjectsOnly: false,
        includeImages: true,
        includeNotePdfs: includeNotePdfs,
      );
      if (aborted()) return _abort();

      // 1. Download all questions for this subject with retry protection
      final existing = List<Map<String, dynamic>>.from(await store.readVaultQuestions());
      final byId = <int, Map<String, dynamic>>{
        for (final m in existing) ((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0: m,
      }..remove(0);

      const pageSize = 100;
      final bank = await paginateBank(
        fetchPage: (page) => _retryOp(
          () async => asMap(await api.get('/api/bank', query: {
            'subject': subjectName,
            'page': '$page',
            'page_size': '$pageSize',
            'sort': 'year_desc',
          })),
          aborted,
        ),
        pageSize: pageSize,
        aborted: aborted,
        onProgress: (count, totalQ, items) {
          for (final m in items) {
            final id = ((m['db_id'] ?? m['id']) as num?)?.toInt() ?? 0;
            if (id > 0) byId[id] = m;
          }
          _addBytes(items.length * 1400, notify: false);
          stage = '$subjectName questions ($count${totalQ > 0 ? ' / $totalQ' : ''})';
          final pStep = 0.05 + 0.20 * (totalQ > 0 ? (count / totalQ).clamp(0.0, 1.0) : 0.5);
          if (pStep > progress) progress = pStep;
          notifyListeners();
          _pushForegroundNotification();
        },
      );
      if (aborted()) return _abort();
      // Fewer questions than the server reported (page cap or an early empty page): never call it complete.
      if (bank.shortfall) failedItems++;
      final mergedQuestions = byId.values.toList();
      if (aborted()) return _abort();
      await store.writeVaultQuestions(mergedQuestions);
      if (aborted()) return _abort();

      // 2. Download this subject's Revision Notes + Canvases + Full Lossless PDFs
      stage = 'Saving $subjectName revision notes…';
      if (progress < 0.26) progress = 0.26;
      notifyListeners();
      _pushForegroundNotification();
      final nRes = await _retryOp(() async => asMap(await api.get('/api/notes', query: {'source': 'library'})), aborted);
      if (aborted()) return _abort();
      await store.writeJson('notes_library', nRes);
      final rawNotes = asList(nRes['notes']).map((e) => asMap(e)).toList();
      final subjNotes = notesOf(rawNotes, [subjectName]);
      final docs = await getApplicationDocumentsDirectory();
      unawaited(_cleanOrphanTempPdfs(docs));

      for (var i = 0; i < subjNotes.length; i++) {
        if (aborted()) return _abort();
        final n = Note(subjNotes[i]);
        if (n.id <= 0) continue;
        stage = '$subjectName note ${i + 1} / ${subjNotes.length}';
        notifyListeners();
        _pushForegroundNotification();
        String expectedSha = n.pdfSha256;
        try {
          final nc = await _retryOp(() async => asMap(await api.get('/api/notes/${n.id}/content')), aborted);
          if (!aborted()) await store.writeJson('note_content:${n.id}', nc);
          final freshSha = Note(asMap(nc['note'])).pdfSha256;
          if (freshSha.isNotEmpty) expectedSha = freshSha;
          _addBytes(10 * 1024);
        } catch (_) {
          failedItems++;
        }
        try {
          final cv = await _retryOp(() async => asMap(await api.get('/api/notes/${n.id}/canvas')), aborted);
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
              final isPdf = Api.isValidPdfBytes(existingBytes);
              if (!isPdf) {
                await pdfFile.delete();
              } else {
                alreadyValid = expectedSha.isEmpty || (await compute(_sha256HexBytes, existingBytes)) == expectedSha;
                if (alreadyValid) {
                  _addBytes(existingBytes.length);
                }
              }
            } catch (_) {}
          }
          if (!alreadyValid) {
            try {
              final bytes = await api.downloadNotePdf(
                n.id,
                onProgress: (chunk, _) => _addBytes(chunk),
              );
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
      if (aborted()) return _abort();

      // 3. Download untouched original exam & markscheme PNGs for this subject
      final urlSet = <String>{};
      for (final m in bank.items) {
        for (final u in [...asList(m['question_urls']), ...asList(m['markscheme_urls'])]) {
          final s = '$u'.trim();
          if (s.isNotEmpty && !s.startsWith('data:')) urlSet.add(s);
        }
      }
      final savedMedia = await _fetchMediaBatch(api, store, urlSet.toList(), subjectName, 0.58, 0.98, startScope: startScope);
      if (urlSet.isNotEmpty && savedMedia < urlSet.length) {
        failedItems += (urlSet.length - savedMedia);
      }
      if (aborted()) return _abort();

      final prevMeta = await store.readVaultMeta();
      final nextPinned = failedItems == 0
          ? ({...prevMeta.pinnedSubjects, subjectName}.toList()..sort())
          : prevMeta.pinnedSubjects;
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
      if (failedItems > 0) {
        error = '$failedItems file${failedItems == 1 ? '' : 's'} skipped. Retry on a stable connection.';
        stage = 'Partially saved ($failedItems skipped)';
      } else {
        stage = '$subjectName saved offline';
      }
      running = false;
      activeSubjectPin = null;
      notifyListeners();
      await _finishForegroundService(
        title: failedItems == 0 ? '$subjectName saved offline' : '$subjectName partially saved',
        body: failedItems == 0
            ? 'Ready offline (${formatBytes(storageBytes)}).'
            : '$failedItems file${failedItems == 1 ? '' : 's'} skipped. Open Offline downloads to retry.',
      );
      return failedItems == 0;
    } on ApiException catch (e) {
      if (aborted()) return _abort();
      error = e.message;
      running = false;
      activeSubjectPin = null;
      stage = '';
      notifyListeners();
      await _finishForegroundService(title: 'Offline download interrupted', body: e.message);
      return false;
    } catch (e) {
      error = 'Download interrupted: $e';
      running = false;
      activeSubjectPin = null;
      stage = '';
      notifyListeners();
      await _finishForegroundService(title: 'Offline download interrupted', body: 'Check your connection and retry.');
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
    stage = 'Measuring download size…';
    error = null;
    doneItems = 0;
    totalItems = 0;
    _resetByteTelemetry(includeAllSubjects ? 'Downloading all IB subjects' : 'Downloading offline pack');
    notifyListeners();

    final api = Api.instance;
    final store = OfflineStore.instance;
    final startScope = store.userScope;
    bool aborted() => _cancelRequested || store.userScope != startScope || startScope == 'anon';
    final myOnly = !includeAllSubjects && (user?.subjects.isNotEmpty ?? false);
    final subjectNames = myOnly ? user!.subjects.map((s) => s.subject).toList() : <String>[];
    var failedItems = 0;

    await _startForegroundService(_activeTitle, stage);

    try {
      // 0. Measure exact size upfront
      await _fetchEstimate(
        api,
        mySubjectsOnly: myOnly,
        includeImages: includeImages,
        includeNotePdfs: includeNotePdfs,
        maxImagesLimit: maxImagesLimit,
      );
      if (aborted()) return _abort();

      // 1. Snapshot Home, Study Plan & Analytics in parallel (fails fast if offline)
      stage = 'Syncing study plan & exam dates…';
      if (progress < 0.05) progress = 0.05;
      notifyListeners();
      _pushForegroundNotification();
      final tz = DateTime.now().timeZoneOffset.inMinutes;
      var offlineHits = 0;
      ApiException? firstOffline;
      await Future.wait([
        () async {
          try {
            final home = await api.get('/api/home', query: await dayQuery());
            if (aborted()) return; // another student may be signed in by now
            await store.writeJson('home', home);
            _addBytes(16 * 1024, notify: false);
          } on ApiException catch (e) {
            if (e.offline) {
              offlineHits++;
              firstOffline ??= e;
            }
          } catch (_) {}
        }(),
        () async {
          try {
            final plan = await api.get('/api/study-plan', query: {'tz_offset': '$tz'});
            if (aborted()) return;
            await store.writeJson('study_plan', plan);
            _addBytes(16 * 1024, notify: false);
          } on ApiException catch (e) {
            if (e.offline) {
              offlineHits++;
              firstOffline ??= e;
            }
          } catch (_) {}
        }(),
        () async {
          try {
            final numbers = await api.get('/api/analytics');
            if (aborted()) return;
            await store.writeJson('analytics', numbers);
            _addBytes(24 * 1024, notify: false);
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

      // 2. Paginate all questions for student's syllabus (with per-page retry!)
      stage = 'Downloading question bank…';
      if (progress < 0.08) progress = 0.08;
      notifyListeners();
      _pushForegroundNotification();
      const pageSize = 100;
      final bank = await paginateBank(
        fetchPage: (page) {
          final q = <String, String>{
            'page': '$page',
            'page_size': '$pageSize',
            'sort': 'year_desc',
            if (myOnly) 'my_subjects_only': 'true',
          };
          return _retryOp(() async => asMap(await api.get('/api/bank', query: q)), aborted);
        },
        pageSize: pageSize,
        aborted: aborted,
        onProgress: (count, totalQ, items) {
          _addBytes(items.length * 1400, notify: false);
          stage = 'Questions ($count${totalQ > 0 ? ' / $totalQ' : ''})';
          final pStep = 0.08 + 0.18 * (totalQ > 0 ? (count / totalQ).clamp(0.0, 1.0) : 0.5);
          if (pStep > progress) progress = pStep;
          notifyListeners();
          _pushForegroundNotification();
        },
      );
      final allQuestions = bank.items;
      if (aborted()) return _abort();
      // Fewer questions than the server reported (page cap or an early empty page): never mark the vault complete.
      if (bank.shortfall) failedItems++;
      var savedQuestions = allQuestions;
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
          savedQuestions = mergedById.values.toList();
          await store.writeVaultQuestions(savedQuestions);
        } else {
          await store.writeVaultQuestions(allQuestions);
        }
      } else {
        await store.writeVaultQuestions(allQuestions);
      }
      if (aborted()) return _abort();

      // 3. Download Concept Flashcards
      stage = 'Downloading flashcards…';
      notifyListeners();
      _pushForegroundNotification();
      var allConcepts = <Map<String, dynamic>>[];
      try {
        final cRes = await _retryOp(
          () async => asMap(await api.get('/api/concept-cards', query: {
            'due_only': 'false',
            'limit': '500',
            if (myOnly) 'my_subjects_only': 'true',
          })),
          aborted,
        );
        allConcepts = asList(cRes['cards'] ?? cRes['items']).map((e) => asMap(e)).toList();
        if (!aborted()) await store.writeVaultConcepts(allConcepts);
        _addBytes(allConcepts.length * 800, notify: false);
      } catch (_) {
        failedItems++;
      }
      if (aborted()) return _abort();

      // 4. Download Revision Notes library + content/annotations + canvases + PDFs
      stage = 'Downloading revision notes…';
      notifyListeners();
      _pushForegroundNotification();
      var allNotes = <Map<String, dynamic>>[];
      try {
        final nRes = await _retryOp(() async => asMap(await api.get('/api/notes', query: {'source': 'library'})), aborted);
        if (!aborted()) await store.writeJson('notes_library', nRes);
        final rawNotes = asList(nRes['notes']).map((e) => asMap(e)).toList();
        allNotes = myOnly && subjectNames.isNotEmpty ? notesOf(rawNotes, subjectNames) : rawNotes;
        if (!aborted()) await store.writeVaultNotes(allNotes);

        final docs = await getApplicationDocumentsDirectory();
        unawaited(_cleanOrphanTempPdfs(docs));

        for (var i = 0; i < allNotes.length; i++) {
          if (aborted()) return _abort();
          final n = Note(allNotes[i]);
          if (n.id <= 0) continue;
          stage = 'Revision note ${i + 1} / ${allNotes.length}';
          notifyListeners();
          _pushForegroundNotification();
          String expectedSha = n.pdfSha256;
          try {
            final nc = await _retryOp(() async => asMap(await api.get('/api/notes/${n.id}/content')), aborted);
            if (!aborted()) await store.writeJson('note_content:${n.id}', nc);
            final freshSha = Note(asMap(nc['note'])).pdfSha256;
            if (freshSha.isNotEmpty) expectedSha = freshSha;
            _addBytes(10 * 1024);
          } catch (_) {
            failedItems++;
          }
          try {
            final cv = await _retryOp(() async => asMap(await api.get('/api/notes/${n.id}/canvas')), aborted);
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
                final isPdf = Api.isValidPdfBytes(existingBytes);
                if (!isPdf) {
                  await pdfFile.delete();
                } else {
                  alreadyValid = expectedSha.isEmpty || (await compute(_sha256HexBytes, existingBytes)) == expectedSha;
                  if (alreadyValid) {
                    _addBytes(existingBytes.length);
                  }
                }
              } catch (_) {}
            }
            if (!alreadyValid) {
              try {
                final bytes = await api.downloadNotePdf(
                  n.id,
                  onProgress: (chunk, _) => _addBytes(chunk),
                );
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

      // Checkpoint partial metadata before heavy image batch so progress is never lost
      await _checkpointMeta(
        store,
        subjectNames: subjectNames,
        allQuestions: allQuestions,
        allNotes: allNotes,
        allConcepts: allConcepts,
        isFull: false,
      );

      // 5. Prefetch untouched original Question + Markscheme + Concept Card images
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

        final savedMediaCount = await _fetchMediaBatch(api, store, urlSet.toList(), 'exam diagrams', 0.58, 0.99, startScope: startScope);
        if (urlSet.isNotEmpty && savedMediaCount < urlSet.length) {
          failedItems += (urlSet.length - savedMediaCount);
        }
        if (aborted()) return _abort();
      }

      // 6. Persist final Vault Metadata
      final isFull = includeNotePdfs && maxImagesLimit == null && failedItems == 0;
      await _checkpointMeta(
        store,
        subjectNames: subjectNames,
        allQuestions: savedQuestions,
        allNotes: allNotes,
        allConcepts: allConcepts,
        isFull: isFull,
      );
      storageBytes = await store.computeVaultStorageBytes();
      progress = 1.0;
      if (failedItems > 0) {
        error = '$failedItems file${failedItems == 1 ? '' : 's'} skipped. Retry on a stable connection.';
        stage = 'Partially downloaded ($failedItems skipped)';
      } else {
        stage = 'Download complete';
      }
      running = false;
      notifyListeners();
      await _finishForegroundService(
        title: failedItems == 0 ? 'Offline download ready' : 'Offline download finished with skips',
        body: failedItems == 0
            ? 'Saved ${formatBytes(storageBytes)} for offline study.'
            : '$failedItems file${failedItems == 1 ? '' : 's'} skipped. Open Offline downloads to retry.',
      );
      return failedItems == 0;
    } on ApiException catch (e) {
      if (aborted()) return _abort();
      error = e.message;
      running = false;
      stage = '';
      notifyListeners();
      await _finishForegroundService(title: 'Offline download interrupted', body: e.message);
      return false;
    } catch (e) {
      error = 'Download interrupted: $e';
      running = false;
      stage = '';
      notifyListeners();
      await _finishForegroundService(title: 'Offline download interrupted', body: 'Check your connection and retry.');
      return false;
    }
  }

  Future<void> _checkpointMeta(
    OfflineStore store, {
    required List<String> subjectNames,
    required List<Map<String, dynamic>> allQuestions,
    required List<Map<String, dynamic>> allNotes,
    required List<Map<String, dynamic>> allConcepts,
    required bool isFull,
  }) async {
    final scope = store.userScope;
    final finalSubjects = List<String>.from(
      subjectNames.isNotEmpty
          ? subjectNames
          : allQuestions.map((m) => '${m['subject_name'] ?? ''}'.trim()).where((s) => s.isNotEmpty).toSet(),
    )..sort();
    final prevMeta = await store.readVaultMeta();
    final pinned = List<String>.from(
      isFull ? {...prevMeta.pinnedSubjects, ...finalSubjects} : prevMeta.pinnedSubjects,
    )..sort();
    final totalPdfsOnDisk = await store.computeVaultPdfCount();
    final totalMediaOnDisk = await store.computeVaultMediaCount();
    if (store.userScope != scope) return;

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
            final existing = await store.readCachedImage(u);
            if (existing != null) _addBytes(existing.length, notify: false);
            savedMedia++;
          } else {
            final existing = await store.readCachedImage(u);
            if (existing != null && existing.isNotEmpty) {
              await store.writeVaultMedia(u, existing);
              _addBytes(existing.length, notify: false);
              savedMedia++;
            } else {
              final bytes = await api.bytes(
                u,
                withAuth: api.isSameOrigin(u),
                onProgress: (chunk, _) => _addBytes(chunk),
              );
              if (startScope != null && store.userScope != startScope) return;
              if (bytes.isNotEmpty) {
                await store.writeVaultMedia(u, bytes);
                savedMedia++;
              }
            }
          }
        } catch (_) {}
        doneItems++;
        if (doneItems % 4 == 0 || doneItems == urls.length) {
          stage = 'Saving $label ($doneItems / ${urls.length})';
          if (estimatedTotalBytes <= 0) {
            progress = startP + (endP - startP) * (urls.isEmpty ? 1.0 : doneItems / urls.length);
          }
          notifyListeners();
          _pushForegroundNotification();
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
    unawaited(_stopForegroundService());
    return false;
  }
}
