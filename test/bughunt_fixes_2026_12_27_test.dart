import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/own_photo.dart';
import 'package:paperpilot/screens/languages_screen.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/ink.dart';
import 'package:paperpilot/widgets/rich_question.dart';

void main() {
  test('langAnswerRight enforces word boundaries and rejects direct negations', () {
    final qNum = {
      't': 'short',
      'a': ['8', 'eight'],
    };
    expect(langAnswerRight(qNum, '8', ''), isTrue);
    expect(langAnswerRight(qNum, 'there were 8 kids', ''), isTrue);
    expect(langAnswerRight(qNum, '18', ''), isFalse);
    expect(langAnswerRight(qNum, '80', ''), isFalse);
    expect(langAnswerRight(qNum, 'not 8', ''), isFalse);

    final qTr = {
      't': 'short',
      'a': ['sekiz', '8'],
    };
    expect(langAnswerRight(qTr, '8 değil', ''), isFalse);

    final qYou = {
      't': 'short',
      'a': ['you', 'the lover'],
    };
    expect(langAnswerRight(qYou, 'younger', ''), isFalse);
    expect(langAnswerRight(qYou, 'to you', ''), isTrue);
  });

  test('OwnPhoto.prepare throws PhotoProblem for missing files', () async {
    final missing = File('${Directory.systemTemp.path}/pp_missing_photo_20261227.jpg');
    expect(() => OwnPhoto.prepare(missing), throwsA(isA<PhotoProblem>()));
  });

  test('OfflineStore supports sort=newest descending by id', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('pp_bughunt_20261227_');
    try {
      final store = OfflineStore.instance
        ..configureTestDirectories(tmp)
        ..setUserScope(99001);
      await store.writeVaultQuestions([
        {'db_id': 10, 'subject_name': 'Physics', 'year': 2024, 'topic': 'A.1', 'paper': 'Paper 1'},
        {'db_id': 30, 'subject_name': 'Physics', 'year': 2020, 'topic': 'A.1', 'paper': 'Paper 1'},
        {'db_id': 20, 'subject_name': 'Physics', 'year': 2025, 'topic': 'A.1', 'paper': 'Paper 1'},
      ]);
      final res = await store.queryOfflineBank(subject: 'Physics', sort: 'newest', page: 1, pageSize: 10);
      final ids = (res['questions'] as List).map((e) => (e as Map)['db_id']).toList();
      expect(ids, [30, 20, 10]);
    } finally {
      tmp.deleteSync(recursive: true);
    }
  });

  testWidgets('rich_question vt_graph guards non-positive tMax/vMax against NaN', (tester) async {
    late String svg;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(PPTheme.light, kAccents[PPTheme.light]!.first),
        home: Builder(builder: (context) {
          svg = richFigureSvg(
            {
              'type': 'vt_graph',
              'points': [
                [0, 0],
                [0, 0],
              ],
            },
            PPColors.of(context),
          );
          return const SizedBox.shrink();
        }),
      ),
    );
    expect(svg, isEmpty);
  });

  testWidgets('InkLayer updates EagerGestureRecognizer.supportedDevices on stylusOnly toggle', (tester) async {
    final tools = InkTools()
      ..tool = InkTool.pen
      ..stylusOnly = false;
    final doc = InkDoc();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 300,
            child: InkLayer(doc: doc, tools: tools),
          ),
        ),
      ),
    );

    RawGestureDetector detector() => tester.widget<RawGestureDetector>(
          find.descendant(of: find.byType(InkLayer), matching: find.byType(RawGestureDetector)),
        );
    expect(detector().gestures.containsKey(EagerGestureRecognizer), isTrue);

    tools.stylusOnly = true;
    await tester.pump();
    final factory = detector().gestures[EagerGestureRecognizer]!
        as GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>;
    final rec = EagerGestureRecognizer();
    expect(rec.supportedDevices, isNull);
    factory.initializer(rec);
    expect(rec.supportedDevices, const {PointerDeviceKind.stylus, PointerDeviceKind.invertedStylus});

    tools.stylusOnly = false;
    await tester.pump();
    final factoryOff = detector().gestures[EagerGestureRecognizer]!
        as GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>;
    factoryOff.initializer(rec);
    expect(rec.supportedDevices, isNull);
    rec.dispose();
  });
}
