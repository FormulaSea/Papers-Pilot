import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import 'api.dart';

/// A release described by latest.json (written by the Release workflow).
class UpdateInfo {
  final String version;
  final int build;
  final int minBuild;
  final String apkUrl;
  final String sha256;
  final int size;
  final String notes;
  const UpdateInfo({
    required this.version,
    required this.build,
    required this.minBuild,
    required this.apkUrl,
    required this.sha256,
    required this.size,
    required this.notes,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> j) => UpdateInfo(
        version: '${j['version'] ?? ''}',
        build: int.tryParse('${j['build'] ?? 0}') ?? 0,
        minBuild: int.tryParse('${j['min_build'] ?? 0}') ?? 0,
        apkUrl: '${j['apk_url'] ?? ''}',
        sha256: '${j['sha256'] ?? ''}'.toLowerCase(),
        size: int.tryParse('${j['size'] ?? 0}') ?? 0,
        notes: '${j['notes'] ?? ''}',
      );
}

enum UpdatePhase { idle, checking, downloading, installing, failed }

/// Checks GitHub Releases (or [kUpdateFeedUrl]) for a newer APK, downloads it,
/// verifies its checksum and hands it to Android's installer.
class Updater extends ChangeNotifier {
  UpdateInfo? latest;
  UpdatePhase phase = UpdatePhase.idle;
  double progress = 0;
  String? error;
  DateTime? lastChecked;
  int _dismissedBuild = 0;

  static const _kDismissed = 'pp_update_dismissed_build';

  String get feedUrl {
    if (kUpdateFeedUrl.isNotEmpty) return kUpdateFeedUrl;
    if (kReleaseRepo.isNotEmpty) return 'https://github.com/$kReleaseRepo/releases/latest/download/latest.json';
    final base = Api.instance.baseUrl.isNotEmpty ? Api.instance.baseUrl : kDefaultServer;
    return base.isNotEmpty ? '$base/api/app/version' : '';
  }

  bool get canCheck => feedUrl.isNotEmpty && !kIsWeb && Platform.isAndroid;

  /// A newer build than this app.
  bool get available => latest != null && latest!.build > kAppBuild && latest!.apkUrl.isNotEmpty;

  /// This app is older than the newest release's minimum: it must update.
  bool get required => available && latest!.minBuild > kAppBuild;

  /// Show the card on Today (an optional update the student hasn't dismissed).
  bool get showCard => available && (required || latest!.build > _dismissedBuild);

  Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    _dismissedBuild = p.getInt(_kDismissed) ?? 0;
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

  Future<void> check({bool force = false}) async {
    if (!canCheck || phase == UpdatePhase.checking || phase == UpdatePhase.downloading) return;
    if (!force && lastChecked != null && DateTime.now().difference(lastChecked!) < const Duration(hours: 6)) return;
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

  /// Downloads the APK, checks its SHA-256 and opens the installer.
  Future<void> install() async {
    final l = latest;
    if (l == null || phase == UpdatePhase.downloading || phase == UpdatePhase.installing) return;
    phase = UpdatePhase.downloading;
    progress = 0;
    error = null;
    notifyListeners();
    final client = http.Client();
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/PaperPilot-${l.version}.apk');
      final resp = await client.send(http.Request('GET', Uri.parse(l.apkUrl))).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) throw HttpException('Download failed (HTTP ${resp.statusCode})');
      final total = resp.contentLength ?? l.size;
      final sink = file.openWrite();
      var got = 0;
      final digestSink = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestSink);
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        hasher.add(chunk);
        got += chunk.length;
        if (total > 0) {
          final pr = got / total;
          if (pr - progress >= 0.01 || pr >= 1) {
            progress = pr.clamp(0, 1).toDouble();
            notifyListeners();
          }
        }
      }
      await sink.close();
      hasher.close();
      final digest = digestSink.value.toString();
      if (l.sha256.isNotEmpty && digest != l.sha256) {
        await file.delete();
        throw const FormatException('The download was damaged (checksum mismatch). Please try again.');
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

  /// Fallback: open the APK link in the browser.
  Future<void> openInBrowser() async {
    final l = latest;
    if (l == null) return;
    await launchUrl(Uri.parse(l.apkUrl), mode: LaunchMode.externalApplication);
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
