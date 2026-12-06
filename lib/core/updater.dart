import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import 'api.dart';

/// One downloadable APK artifact (either ABI-specific or universal fallback).
class ApkArtifact {
  final String abi;
  final String url;
  final String sha256;
  final int size;
  const ApkArtifact({
    required this.abi,
    required this.url,
    required this.sha256,
    required this.size,
  });

  bool get isValid => url.isNotEmpty;

  factory ApkArtifact.fromJson(String abi, Map<String, dynamic> j) => ApkArtifact(
        abi: abi,
        url: '${j['url'] ?? j['apk_url'] ?? ''}'.trim(),
        sha256: '${j['sha256'] ?? ''}'.trim().toLowerCase(),
        size: int.tryParse('${j['size'] ?? 0}') ?? 0,
      );
}

/// One release entry in `latest.json`'s rolling changelog history.
class ReleaseHistoryEntry {
  final String version;
  final int build;
  final String notes;
  const ReleaseHistoryEntry({
    required this.version,
    required this.build,
    required this.notes,
  });

  factory ReleaseHistoryEntry.fromJson(Map<String, dynamic> j) => ReleaseHistoryEntry(
        version: '${j['version'] ?? ''}'.trim(),
        build: int.tryParse('${j['build'] ?? 0}') ?? 0,
        notes: '${j['notes'] ?? ''}'.trim(),
      );
}

/// A release described by latest.json (written by the Release workflow).
class UpdateInfo {
  final String version;
  final int build;
  final int minBuild;
  final String apkUrl;
  final String sha256;
  final int size;
  final String notes;
  final Map<String, ApkArtifact> apks;
  final List<ReleaseHistoryEntry> history;

  const UpdateInfo({
    required this.version,
    required this.build,
    required this.minBuild,
    required this.apkUrl,
    required this.sha256,
    required this.size,
    required this.notes,
    this.apks = const {},
    this.history = const [],
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> j) {
    final apksOut = <String, ApkArtifact>{};
    final rawApks = j['apks'];
    if (rawApks is Map) {
      for (final e in rawApks.entries) {
        if (e.value is Map) {
          final abi = '${e.key}'.trim();
          final art = ApkArtifact.fromJson(abi, Map<String, dynamic>.from(e.value as Map));
          if (art.isValid) apksOut[abi] = art;
        }
      }
    }
    final histOut = <ReleaseHistoryEntry>[];
    final rawHist = j['history'];
    if (rawHist is List) {
      for (final item in rawHist) {
        if (item is Map) {
          final entry = ReleaseHistoryEntry.fromJson(Map<String, dynamic>.from(item));
          if (entry.version.isNotEmpty || entry.notes.isNotEmpty) histOut.add(entry);
        }
      }
    }
    return UpdateInfo(
      version: '${j['version'] ?? ''}'.trim(),
      build: int.tryParse('${j['build'] ?? 0}') ?? 0,
      minBuild: int.tryParse('${j['min_build'] ?? 0}') ?? 0,
      apkUrl: '${j['apk_url'] ?? ''}'.trim(),
      sha256: '${j['sha256'] ?? ''}'.trim().toLowerCase(),
      size: int.tryParse('${j['size'] ?? 0}') ?? 0,
      notes: '${j['notes'] ?? ''}'.trim(),
      apks: apksOut,
      history: histOut,
    );
  }

  ApkArtifact get universalArtifact =>
      apks['universal'] ?? ApkArtifact(abi: 'universal', url: apkUrl, sha256: sha256, size: size);

  /// Picks the smallest native APK supported by the device's ordered `Build.SUPPORTED_ABIS`.
  /// Always falls back safely to the universal APK if no ABI matches or `apks` is absent.
  ApkArtifact resolveForAbis(List<String> supportedAbis) {
    for (final raw in supportedAbis) {
      final abi = raw.trim();
      final hit = apks[abi];
      if (hit != null && hit.isValid) return hit;
    }
    return universalArtifact;
  }

  /// Returns a combined changelog covering every release newer than [currentBuild].
  /// If only 1 release is newer (or `history` is missing), returns plain notes cleanly.
  String notesSince(int currentBuild) {
    final newer = history
        .where((e) => e.build > currentBuild && e.notes.isNotEmpty)
        .toList()
      ..sort((a, b) => b.build.compareTo(a.build));
    if (newer.length >= 2) {
      return newer.map((e) => 'v${e.version} — ${e.notes}').join('\n');
    }
    if (newer.length == 1) return newer.first.notes;
    return notes;
  }
}

enum UpdatePhase { idle, checking, downloading, installing, failed }

/// Checks GitHub Releases (or [kUpdateFeedUrl]) for a newer APK, automatically selects
/// the phone's matching CPU ABI (~25 MB instead of ~73 MB universal), verifies its SHA-256
/// checksum (with automatic universal fallback), and hands it to Android's installer.
class Updater extends ChangeNotifier {
  static const MethodChannel _deviceChannel = MethodChannel('org.paperpilot/device_power');

  UpdateInfo? latest;
  UpdatePhase phase = UpdatePhase.idle;
  double progress = 0;
  int downloadedBytes = 0;
  int totalBytes = 0;
  String? error;
  DateTime? lastChecked;
  int _dismissedBuild = 0;
  List<String> supportedAbis = const [];

  static const _kDismissed = 'pp_update_dismissed_build';

  String get feedUrl {
    if (kUpdateFeedUrl.isNotEmpty) return kUpdateFeedUrl;
    if (kReleaseRepo.isNotEmpty) return 'https://github.com/$kReleaseRepo/releases/latest/download/latest.json';
    final base = Api.instance.baseUrl.isNotEmpty ? Api.instance.baseUrl : kDefaultServer;
    return base.isNotEmpty ? '$base/api/app/version' : '';
  }

  bool get canCheck => feedUrl.isNotEmpty && !kIsWeb && Platform.isAndroid;

  /// The exact APK artifact this device will download (ABI-specific if matched, else universal).
  ApkArtifact? get resolvedArtifact => latest?.resolveForAbis(supportedAbis);

  /// A newer build than this app.
  bool get available {
    final l = latest;
    if (l == null || l.build <= kAppBuild) return false;
    final art = resolvedArtifact;
    return (art != null && art.isValid) || l.apkUrl.isNotEmpty;
  }

  /// This app is older than the newest release's minimum: it must update.
  bool get required => available && latest!.minBuild > kAppBuild;

  /// Show the card on Today (an optional update the student hasn't dismissed).
  bool get showCard => available && (required || latest!.build > _dismissedBuild);

  Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    _dismissedBuild = p.getInt(_kDismissed) ?? 0;
    await _detectSupportedAbis();
    // Remove any APK left over from a finished update asynchronously.
    try {
      final dir = await getTemporaryDirectory();
      await for (final f in dir.list()) {
        if (f is File && f.path.endsWith('.apk')) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _detectSupportedAbis() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final raw = await _deviceChannel.invokeMethod<dynamic>('supportedAbis');
      if (raw is List) {
        supportedAbis = raw.map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList(growable: false);
      }
    } catch (_) {
      supportedAbis = const [];
    }
  }

  Future<void> check({bool force = false}) async {
    if (!canCheck || phase == UpdatePhase.checking || phase == UpdatePhase.downloading) return;
    if (!force && lastChecked != null && DateTime.now().difference(lastChecked!) < const Duration(hours: 6)) return;
    if (supportedAbis.isEmpty) await _detectSupportedAbis();
    phase = UpdatePhase.checking;
    error = null;
    notifyListeners();
    try {
      final r = await http.get(Uri.parse(feedUrl), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
      if (r.statusCode == 404) {
        latest = null; // no release published yet
      } else if (r.statusCode != 200) {
        throw HttpException('HTTP ${r.statusCode}');
      } else {
        latest = UpdateInfo.fromJson(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
      }
      lastChecked = DateTime.now();
      phase = UpdatePhase.idle;
    } catch (e) {
      phase = UpdatePhase.idle;
      if (force) error = 'Couldn\'t check for updates. Check your internet and try again.';
    }
    notifyListeners();
  }

  Future<void> dismiss() async {
    final l = latest;
    if (l == null || required) return;
    _dismissedBuild = l.build;
    final p = await SharedPreferences.getInstance();
    await p.setInt(_kDismissed, l.build);
    notifyListeners();
  }

  Future<File> _downloadAndVerify(http.Client client, Directory dir, String version, ApkArtifact art) async {
    final safeAbi = art.abi.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
    final file = File('${dir.path}/PaperPilot-$version-$safeAbi.apk');
    final resp = await client.send(http.Request('GET', Uri.parse(art.url))).timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) throw HttpException('Download failed (HTTP ${resp.statusCode})');
    final total = (resp.contentLength != null && resp.contentLength! > 0) ? resp.contentLength! : art.size;
    totalBytes = total;
    downloadedBytes = 0;
    notifyListeners();
    final sink = file.openWrite();
    var got = 0;
    var lastNotifiedBytes = 0;
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    try {
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        hasher.add(chunk);
        got += chunk.length;
        downloadedBytes = got;
        if (total > 0) {
          final pr = got / total;
          if (pr - progress >= 0.01 || pr >= 1) {
            progress = pr.clamp(0, 1).toDouble();
            lastNotifiedBytes = got;
            notifyListeners();
          }
        } else if (got - lastNotifiedBytes >= 262144) {
          lastNotifiedBytes = got;
          notifyListeners();
        }
      }
      await sink.close();
      hasher.close();
    } catch (_) {
      await sink.close();
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
      rethrow;
    }
    final digest = digestSink.value.toString();
    if (art.sha256.isNotEmpty && digest != art.sha256) {
      if (await file.exists()) await file.delete();
      throw const FormatException('The download was damaged (checksum mismatch). Please try again.');
    }
    return file;
  }

  /// Downloads the device-matched APK (automatically falling back to universal if needed),
  /// verifies its SHA-256 checksum, and opens Android's package installer.
  Future<void> install() async {
    final l = latest;
    if (l == null || phase == UpdatePhase.downloading || phase == UpdatePhase.installing) return;
    if (supportedAbis.isEmpty) await _detectSupportedAbis();
    final primary = l.resolveForAbis(supportedAbis);
    final fallback = l.universalArtifact;

    phase = UpdatePhase.downloading;
    progress = 0;
    downloadedBytes = 0;
    totalBytes = primary.size;
    error = null;
    notifyListeners();
    final client = http.Client();
    try {
      final dir = await getTemporaryDirectory();
      File file;
      try {
        file = await _downloadAndVerify(client, dir, l.version, primary);
      } catch (e) {
        // Belt-and-suspenders: if an ABI-specific APK fails (e.g. 404 or corrupted mirror),
        // seamlessly fall back to the universal APK before surfacing any error.
        if (primary.url != fallback.url && fallback.isValid) {
          progress = 0;
          downloadedBytes = 0;
          totalBytes = fallback.size;
          notifyListeners();
          file = await _downloadAndVerify(client, dir, l.version, fallback);
        } else {
          rethrow;
        }
      }
      phase = UpdatePhase.installing;
      notifyListeners();
      final res = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
      if (res.type != ResultType.done) {
        throw HttpException(res.type == ResultType.permissionDenied
            ? 'Allow PaperPilot to install apps (Android will ask), then tap Update again.'
            : 'Couldn\'t open the installer: ${res.message}');
      }
      // Android's installer is now on screen; it replaces the app when the student confirms.
      phase = UpdatePhase.idle;
    } catch (e) {
      phase = UpdatePhase.failed;
      error = e is HttpException ? e.message : (e is FormatException ? e.message : 'Update failed. You can download it in your browser instead.');
    } finally {
      client.close();
      notifyListeners();
    }
  }

  /// Fallback: open the matched APK link in the browser.
  Future<void> openInBrowser() async {
    final l = latest;
    if (l == null) return;
    final art = l.resolveForAbis(supportedAbis);
    final target = art.isValid ? art.url : l.apkUrl;
    if (target.isEmpty) return;
    await launchUrl(Uri.parse(target), mode: LaunchMode.externalApplication);
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
