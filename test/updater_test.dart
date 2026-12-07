import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_filex/open_filex.dart';
import 'package:paperpilot/core/updater.dart';

void main() {
  group('Updater freshness & direct-jump guarantees', () {
    test('check() uses 15-minute cooldown, sends cache-buster, and force bypasses cooldown', () async {
      var now = DateTime(2026, 12, 7, 10, 0, 0);
      var feedCalls = 0;
      Uri? lastUri;
      Map<String, String>? lastHeaders;

      final u = Updater(
        feedUrlOverride: 'https://github.com/FormulaSea/Papers-Pilot/releases/latest/download/latest.json',
        isAndroidOverride: true,
        currentBuildOverride: 10102,
        now: () => now,
        clientFactory: () => MockClient((req) async {
          feedCalls++;
          lastUri = req.url;
          lastHeaders = req.headers;
          final ver = feedCalls == 1 ? '1.1.5' : '1.1.7';
          final build = feedCalls == 1 ? 10105 : 10107;
          return http.Response(
            jsonEncode({
              'version': ver,
              'build': build,
              'min_build': 0,
              'apk_url': 'https://example.test/PaperPilot-$ver.apk',
              'sha256': '',
              'size': 26000000,
              'notes': 'Release $ver',
            }),
            200,
          );
        }),
      );
      u.supportedAbis = const ['arm64-v8a'];

      await u.check();
      expect(feedCalls, 1);
      expect(u.latest?.version, '1.1.5');
      expect(lastUri?.queryParameters.containsKey('_t'), isTrue);
      expect(lastHeaders?['Cache-Control'], contains('no-cache'));

      // 10 minutes later: within 15-minute cooldown -> skipped
      now = now.add(const Duration(minutes: 10));
      await u.check();
      expect(feedCalls, 1);

      // Force check bypasses cooldown immediately
      await u.check(force: true);
      expect(feedCalls, 2);
      expect(u.latest?.version, '1.1.7');

      // 16 minutes later: cooldown expired -> auto re-checks
      now = now.add(const Duration(minutes: 16));
      await u.check();
      expect(feedCalls, 3);
    });

    test('install() refreshes stale 1.1.5 card to 1.1.7 before downloading so user never downloads an outdated APK', () async {
      final apkBytes = utf8.encode('fake-v1.1.7-arm64-apk-payload');
      final apkSha = sha256.convert(apkBytes).toString();
      final downloadedUrls = <String>[];
      String? installedPath;
      final tmpDir = await Directory.systemTemp.createTemp('pp_updater_test_');
      addTearDown(() async {
        if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
      });

      final u = Updater(
        feedUrlOverride: 'https://github.com/FormulaSea/Papers-Pilot/releases/latest/download/latest.json',
        isAndroidOverride: true,
        currentBuildOverride: 10102,
        tempDirProvider: () async => tmpDir,
        openInstaller: (path) async {
          installedPath = path;
          return OpenResult(type: ResultType.done, message: 'done');
        },
        clientFactory: () => MockClient.streaming((req, _) async {
          final url = req.url.toString();
          if (url.contains('latest.json')) {
            final payload = utf8.encode(jsonEncode({
              'version': '1.1.7',
              'build': 10107,
              'min_build': 0,
              'apk_url': 'https://example.test/PaperPilot-1.1.7.apk',
              'sha256': '',
              'size': 74000000,
              'notes': 'Zero-conflict sync + 3D flashcards',
              'apks': {
                'arm64-v8a': {
                  'url': 'https://example.test/PaperPilot-1.1.7-arm64-v8a.apk',
                  'sha256': apkSha,
                  'size': apkBytes.length,
                },
                'universal': {
                  'url': 'https://example.test/PaperPilot-1.1.7.apk',
                  'sha256': '',
                  'size': 74000000,
                },
              },
            }));
            return http.StreamedResponse(Stream.value(payload), 200, contentLength: payload.length);
          }
          downloadedUrls.add(url);
          return http.StreamedResponse(Stream.value(apkBytes), 200, contentLength: apkBytes.length);
        }),
      );
      u.supportedAbis = const ['arm64-v8a', 'armeabi-v7a'];
      // Simulate stale in-memory card cached from earlier in the day (v1.1.5)
      u.latest = const UpdateInfo(
        version: '1.1.5',
        build: 10105,
        minBuild: 0,
        apkUrl: 'https://example.test/PaperPilot-1.1.5.apk',
        sha256: '',
        size: 74000000,
        notes: 'Old release',
      );

      await u.install();

      expect(u.phase, UpdatePhase.idle);
      expect(u.error, isNull);
      expect(u.latest?.version, '1.1.7');
      expect(downloadedUrls, ['https://example.test/PaperPilot-1.1.7-arm64-v8a.apk']);
      expect(installedPath, isNotNull);
      expect(installedPath, contains('PaperPilot-1.1.7-arm64-v8a.apk'));
      expect(u.hasReadyApk, isTrue);

      // Tapping install a second time (e.g. after accidentally dismissing Android's installer popup)
      // must reuse the verified cached APK with ZERO additional APK download requests!
      installedPath = null;
      await u.install();
      expect(downloadedUrls.length, 1);
      expect(installedPath, contains('PaperPilot-1.1.7-arm64-v8a.apk'));
    });
  });
}
