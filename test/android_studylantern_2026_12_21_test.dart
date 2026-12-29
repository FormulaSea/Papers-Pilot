// 1.9.0: Studylantern name and seal, the website's HD art as images, a Cards tab, Packs behind the Pack button,
// the Notes library, and Studylantern originals (structured questions).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paperpilot/config.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/state/nav.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/icons.dart';
import 'package:paperpilot/widgets/rich_question.dart';
import 'package:paperpilot/widgets/subject_art.dart';
import 'package:paperpilot/widgets/light_art_data.dart';
import 'package:paperpilot/widgets/subject_art_assets.dart';

const _keys = [
  'math', 'physics', 'chemistry', 'sehs', 'biology', 'economics', 'business', 'cs', 'ess', 'politics',
  'psychology', 'history', 'geography', 'humanities', 'music', 'arts', 'english', 'language', 'default',
];

Question _original({bool mcq = false}) => Question({
      'db_id': 9001,
      'subject_name': 'Physics',
      'topic': 'A.1 Kinematics',
      'paper': '2',
      'marks': 5,
      'is_mcq': mcq,
      'mcq_answer': mcq ? 'B' : '',
      'year': null,
      'question_text': 'A ball rolls off a table.',
      'origin': 'PaperPilot original',
      'content': {
        'origin': 'Studylantern original',
        'stem': ['A ball rolls horizontally off a table 1.2 m high.', 'Air resistance is negligible.'],
        'figure': {'type': 'horizontal_launch', 'height': 1.2, 'range': 0.9, 'platform': 'table', 'speed_label': 'u', 'height_label': '1.2 m', 'alt': 'Ball leaving a table'},
        'parts': [
          {'label': 'a', 'text': 'Calculate the time of flight.', 'marks': 2},
          {'label': 'b', 'text': 'Determine the launch speed.', 'marks': 3},
        ],
        if (mcq) 'options': [
          {'letter': 'A', 'text': '0.25 s'},
          {'letter': 'B', 'text': '0.49 s', 'why': 'h = ½gt² gives t = 0.49 s.'},
        ],
        'markscheme': [
          {
            'label': 'a',
            'lines': [
              {'text': 'h = ½gt²', 'mark': 'M1'},
              {'text': 't = 0.49 s', 'mark': 'A1'},
            ],
            'notes': ['Allow g = 10 m s⁻².'],
          },
        ],
      },
    });

Widget _wrap(Widget child) => MaterialApp(
      theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  group('name and logo', () {
    test('the app is called Studylantern; the package keeps its id', () {
      expect(kAppName, 'Studylantern');
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:label="Studylantern"'));
      expect(File('pubspec.yaml').readAsStringSync(), contains('name: paperpilot'));
    });

    test('the logo is the vermilion lamp seal', () {
      expect(BrandMark.svg, contains('#C4593A'));
      expect(BrandMark.svg, contains('viewBox="0 0 64 64"'));
      final bg = File('android/app/src/main/res/values/ic_launcher_background.xml').readAsStringSync();
      expect(bg, contains('#C4593A'));
    });

    testWidgets('seal and wordmark render', (tester) async {
      await tester.pumpWidget(_wrap(const Column(children: [
        BrandMark(size: 40),
        Wordmark(ink: Color(0xFF141414), accent: Color(0xFFC4593A)),
      ])));
      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel('Studylantern'), findsOneWidget);
    });
  });

  group('navigation', () {
    test('Cards is its own tab (4); the old Cards sub-tab number still lands there', () {
      final nav = NavController()..openFlashcards();
      expect(nav.index, NavController.cardsTab);
      nav.goPractice(1);
      expect(nav.index, NavController.cardsTab);
      nav.openPacks(step: 2);
      expect((nav.index, nav.practiceTab, nav.packStep), (1, 2, 2));
      nav.goPractice(0);
      expect((nav.index, nav.practiceTab), (1, 0));
      nav.dispose();
    });

    test('tapping Notes again asks Notes for its library', () {
      final nav = NavController()..setNotesShelf(1);
      final before = nav.notesLibraryRequest;
      nav.goNotesLibrary();
      expect(nav.notesLibraryRequest, before + 1);
      expect((nav.index, nav.notesShelf), (2, 0));
      nav.dispose();
    });
  });

  group('website art', () {
    test('every banner and cover image the app can ask for is in assets/art', () {
      for (final k in kLightKeys) {
        for (final shape in ['h', 'c', 'w', 'hs', 'cs', 'ws', if (k.startsWith('lang-')) 'hn']) {
          expect(File('assets/lights/$k-$shape.webp').existsSync(), isTrue, reason: 'light $k $shape');
        }
      }
      for (final name in kNoteLights.values) {
        expect(File('assets/note_lights/$name.webp').existsSync(), isTrue, reason: name);
      }
      for (final r in kCoverRules) {
        final keys = r.$1.isEmpty ? _keys : r.$1.split(' ');
        for (final k in keys) {
          for (final t in ['l', 'd']) {
            expect(File('assets/art/${r.$3}_${k}_$t.webp').existsSync(), isTrue, reason: '${r.$3} $k $t');
          }
        }
      }
      for (final k in _keys) {
        expect(File('assets/art/fb_${k}_l.webp').existsSync(), isTrue, reason: 'fallback $k');
      }
    });

    test('every maths course, language and subject gets its own light drawing', () {
      expect(lightKey('Mathematics: Analysis and Approaches'), 'math-aa');
      expect(lightKey('Mathematics: Applications and Interpretation'), 'math-ai');
      expect(lightKey('Physics'), 'physics');
      expect(lightKey('Philosophy'), 'philosophy');
      expect(lightKey('World Religions'), 'religion');
      expect(lightKey('Turkish A: Literature'), 'lang-tr');
      expect(lightKey('English A: Literature'), 'english');
      expect(lightKey('Klingon'), 'default');
    });

    test('the picture fits the box: tall, middle, wide, with larger lights in small ones', () {
      expect(lightShape(160, 120), 'hs');
      expect(lightShape(300, 180), 'h');
      expect(lightShape(400, 156), 'c');
      expect(lightShape(250, 92), 'cs');
      expect(lightShape(700, 150), 'w');
      expect(lightShape(360, 76), 'ws');
    });

    test('notes find their light cover by subject, code and title', () {
      expect(noteLight('Biology', 'Water', 'A1.1'), 'assets/note_lights/biology-a11.webp');
      expect(noteLight('World Religions', 'Hinduism in depth', 'DS.1'), 'assets/note_lights/religions-ds1.webp');
      expect(noteLight('Biology', 'Something odd', 'X.9'), isNull);
    });

    test('cover tilt, offset, mirror and dots match the website (ppTopicCoverSvg)', () {
      // Expected values printed by the website's own ppTopicCoverSvg for the same topics.
      const cases = [
        ('Physics', 'Kinematics', 'A.1', 1.2, -2.0, 0),
        ('Physics', 'Thermal energy transfers', 'B.1', 2.4, -5.0, 0),
        ('Chemistry', 'Counting particles by mass', 'S1.4', -2.4, -8.0, 0),
        ('Economics', 'Something odd', 'X.9', -1.2, -4.0, 3),
        ('Biology', 'Water', 'A1.1', -1.2, -9.0, 0),
        ('Mathematics: Analysis and Approaches', 'Sequences and series', 'SL1.2', 3.6, 2.0, 0),
      ];
      for (final (subject, title, code, tilt, dx, dots) in cases) {
        final p = topicCover(subject, title, code);
        expect(p.tilt, closeTo(tilt, 1e-9), reason: '$title tilt');
        expect(p.dx, dx, reason: '$title dx');
        expect(p.flip, isFalse, reason: '$title flip');
        expect(p.dots.length, dots, reason: '$title dots');
      }
      expect(topicCover('Economics', 'Something odd', 'X.9').asset, 'assets/art/fb_economics');
      expect(topicCover('Physics', 'Kinematics', 'A.1').asset, isNot(startsWith('assets/art/fb_')));
    });

    testWidgets('banner and cover widgets build from the images', (tester) async {
      await tester.pumpWidget(_wrap(const Column(children: [
        SubjectBanner(subject: 'Physics', height: 96),
        SizedBox(width: 120, child: TopicCover(subject: 'Economics', title: 'Something odd', code: 'X.9')),
      ])));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Image), findsNWidgets(2));
    });
  });

  group('Studylantern originals', () {
    test('structured content is read like the website (stem list required)', () {
      final q = _original();
      expect(q.hasRich, isTrue);
      expect(q.content!['parts'], hasLength(2));
      expect(q.sourceLine, '2', reason: 'no year for an original');
      expect(Question({'content': {'stem': 'not a list'}}).hasRich, isFalse);
      expect(Question({'question_text': 'x'}).hasRich, isFalse);
    });

    test('figures are drawn as the website draws them', () {
      final c = PPColors.build(PPTheme.light, accentFor(PPTheme.light, 'clay'));
      final launch = richFigureSvg(_original().content!['figure'] as Map<String, dynamic>, c);
      expect(launch, startsWith('<svg'));
      expect(launch, contains('1.2 m'));
      final vt = richFigureSvg({
        'type': 'vt_graph',
        'points': [[0, 0], [4, 12], [10, 12]],
        'x_label': 't / s',
        'y_label': 'v / m s⁻¹',
      }, c);
      expect(vt, contains('<polyline'));
      expect(vt, contains('t / s'));
      expect(richFigureSvg({'type': 'nope'}, c), '');
      expect(richFigureSvg({'type': 'vt_graph', 'points': [[0, 0]]}, c), '');
    });

    testWidgets('question, chip and markscheme render', (tester) async {
      final q = _original(mcq: true);
      await tester.pumpWidget(_wrap(Column(children: [OriginChip(q), RichQuestionBody(q), RichMarkscheme(q)])));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Studylantern original'), findsOneWidget, reason: 'old saved label shows the new name');
      expect(find.text('Air resistance is negligible.'), findsOneWidget);
      expect(find.text('[3]'), findsOneWidget);
      expect(find.text('0.49 s'), findsOneWidget);
      expect(find.text('Answer: B'), findsOneWidget);
      expect(find.text('M1'), findsOneWidget);
      expect(find.text('Allow g = 10 m s⁻².'), findsOneWidget);
    });
  });
}
