// Full-screen update page and the icon refresh (Dec 2026): the update shows over the whole app, an optional
// one closes with "Not now", a required one can't be closed; the home-screen entry has a fresh name and icon
// resource so launchers draw the lamp seal; the iPhone icon is the seal too.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/config.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/update_ui.dart';

Updater _updater({int minBuild = 0}) => Updater(
      feedUrlOverride: 'https://example.test/latest.json',
      isAndroidOverride: true,
      currentBuildOverride: kAppBuild,
      clientFactory: () => MockClient((req) async => http.Response(
            jsonEncode({
              'version': '9.9.9',
              'build': kAppBuild + 100,
              'min_build': minBuild,
              'apk_url': 'https://example.test/PaperPilot-9.9.9.apk',
              'sha256': '',
              'size': 33000000,
              'notes': 'Lanterns everywhere.\nA fresh app icon.',
            }),
            200,
          )),
    )..supportedAbis = const ['arm64-v8a'];

Widget _app(Updater u) => ChangeNotifierProvider<Updater>.value(
      value: u,
      child: MaterialApp(
        theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
        home: const UpdateGate(child: Scaffold(body: Text('HOME'))),
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('an optional update covers the app; "Not now" goes home and stays dismissed', (tester) async {
    final u = _updater();
    await tester.runAsync(() => u.check(force: true));
    await tester.pumpWidget(_app(u));
    await tester.pump();
    expect(find.byType(UpdateScreen), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(find.text('Studylantern 9.9.9 is here'), findsOneWidget);
    expect(find.text('Lanterns everywhere.'), findsOneWidget);
    expect(find.text('A fresh app icon.'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Not now'));
    await tester.pump();
    await tester.tap(find.text('Not now'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.text('HOME'), findsOneWidget);
    expect(find.byType(UpdateScreen), findsNothing);
  });

  testWidgets('a required update fills the screen and has no way out', (tester) async {
    final u = _updater(minBuild: kAppBuild + 1);
    await tester.runAsync(() => u.check(force: true));
    await tester.pumpWidget(_app(u));
    await tester.pump();
    expect(find.text('Please update Studylantern'), findsOneWidget);
    expect(find.text('Not now'), findsNothing);
    expect(find.byTooltip('Not now'), findsNothing);
    expect(find.text('HOME'), findsNothing);
  });

  testWidgets('fits a small phone at large text', (tester) async {
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final u = _updater();
    await tester.runAsync(() => u.check(force: true));
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(1.8)),
      child: _app(u),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test('the home-screen entry has a fresh name and icon resource', () {
    final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(m, contains('android:name=".StudylanternLauncher"'));
    expect(m, contains('android:targetActivity=".MainActivity"'));
    expect(RegExp('android.intent.category.LAUNCHER').allMatches(m), hasLength(1));
    expect(m, contains('android:icon="@mipmap/ic_lamp"'));
    expect(File('android/app/src/main/res/mipmap-anydpi-v26/ic_lamp.xml').existsSync(), isTrue);
    for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(File('android/app/src/main/res/mipmap-$d/ic_lamp.png').existsSync(), isTrue, reason: d);
    }
  });

  test('the iPhone icon is the vermilion seal, named Studylantern', () {
    final icon = img.decodePng(File('PaperPilot-iOS/PaperPilot/Assets.xcassets/AppIcon.appiconset/icon-1024.png').readAsBytesSync())!;
    expect(icon.width, 1024);
    expect(icon.hasAlpha, isFalse);
    final p = icon.getPixel(20, 20);
    expect([p.r, p.g, p.b], [0xC4, 0x59, 0x3A]);
    final pbx = File('PaperPilot-iOS/PaperPilot.xcodeproj/project.pbxproj').readAsStringSync();
    expect(pbx, contains('INFOPLIST_KEY_CFBundleDisplayName = Studylantern;'));
  });
}
