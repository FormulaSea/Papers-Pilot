import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/pack_pdf_engine.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/ink.dart';

void main() {
  test('every theme has the same six accent ids', () {
    final ids = kAccents[PPTheme.light]!.map((a) => a.id).toSet();
    expect(ids.length, 6);
    for (final t in PPTheme.values) {
      expect(kAccents[t]!.map((a) => a.id).toSet(), ids);
    }
  });

  test('PDF paper palettes expose all 6 editorial palettes and normalize aliases', () {
    expect(kPdfPalettes.length, 6);
    expect(pdfPaletteById('white').id, 'classic');
    expect(pdfPaletteById('cream').id, 'warm_ivory');
    expect(pdfPaletteById('sage').id, 'botanical_sage');
    expect(pdfPaletteById('plum').id, 'dusty_plum');
    expect(pdfPaletteById('midnight').id, 'night');
    expect(pdfPaletteById('slate').id, 'night');
    expect(pdfPaletteById('dusk_plum').id, 'midnight_plum');
    expect(pdfPaletteById('night').isDark, isTrue);
    expect(pdfPaletteById('midnight_plum').lutBg, isNotNull);
    expect(pdfPaletteById('botanical_sage').isTintedLight, isTrue);
  });

  test('InkDoc supports undo/redo, multi-touch revert, and scoped surface clear', () {
    final doc = InkDoc();
    doc.checkpoint();
    doc.objects.add({'id': 'a', 'type': 'pen', 'surface': 'q', 'points': [[0.1, 0.1], [0.2, 0.2]]});
    doc.objects.add({'id': 'b', 'type': 'pen', 'surface': 'sp', 'points': [[0.3, 0.3], [0.4, 0.4]]});
    doc.changed();
    expect(doc.objects.length, 2);

    // Scoped clear removes only 'q' strokes
    doc.clearSurface('q');
    expect(doc.objects.map((o) => o['id']).toList(), ['b']);
    expect(doc.deletedIds.contains('a'), isTrue);

    // Undo restores 'a'
    doc.undo();
    expect(doc.objects.length, 2);

    // Multi-touch false-tap revert
    doc.checkpoint();
    doc.objects.add({'id': 'stray', 'type': 'pen', 'surface': 'sp', 'points': [[0.5, 0.5]]});
    doc.revertLastCheckpoint();
    expect(doc.objects.any((o) => o['id'] == 'stray'), isFalse);
  });

  test('Question falls back to reconstructed_text and User preserves uiPrefs', () {
    final q = Question({
      'db_id': 42,
      'reconstructed_text': 'Find the derivative of x^2.',
      'marks_verified': false,
      'difficulty_score': 78.5,
    });
    expect(q.id, 42);
    expect(q.text, 'Find the derivative of x^2.');
    expect(q.marksVerified, isFalse);
    expect(q.difficultyScore, 78.5);

    final u = User.fromJson({
      'id': 7,
      'username': 'ada',
      'display_name': 'Ada',
      'ui_prefs': {'theme': 'midnight', 'accent': 'violet'},
    });
    expect(u.uiPrefs['theme'], 'midnight');
    final u2 = u.copyWith(displayName: 'Ada L.');
    expect(u2.displayName, 'Ada L.');
    expect(u2.uiPrefs['accent'], 'violet');
  });

  testWidgets('LoginScreen builds offline without google_fonts network errors', (tester) async {
    final state = AppState()..auth = AuthStatus.signedOut;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
          home: const LoginScreen(),
        ),
      ),
    );
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets('InkToolbar toggles Pen Width sublayer cleanly', (tester) async {
    final tools = InkTools()..tool = InkTool.pen;
    final doc = InkDoc();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(PPTheme.midnight, accentFor(PPTheme.midnight, 'clay')),
        home: Scaffold(
          body: Center(
            child: InkToolbar(tools: tools, doc: doc, onDone: () {}),
          ),
        ),
      ),
    );
    expect(find.text('Fine'), findsNothing);
    tools.toggleSubpanel('pen');
    await tester.pump();
    expect(find.text('Fine'), findsOneWidget);
    expect(find.text('Bold'), findsOneWidget);
  });
}
