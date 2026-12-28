// Sign-in screen: fits every phone and tablet size in every theme, the mode switch brings the invite fields in and
// out, the password can be shown, Next moves through the fields, and a failed sign-in shows its message.
// PP_LOGIN_SHOTS=1 flutter test test/login_screen_test.dart --update-goldens  also writes test/_login_shots/*.png
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:paperpilot/screens/login_screen.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';

final bool _shots = Platform.environment['PP_LOGIN_SHOTS'] == '1';

Future<void> _loadFonts() async {
  Future<void> fam(String name, List<String> files) async {
    final l = FontLoader(name);
    for (final f in files) {
      l.addFont(rootBundle.load('assets/fonts/$f'));
    }
    await l.load();
  }

  await fam('Inter', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']);
  await fam('InterTight', ['InterTight-Medium.ttf', 'InterTight-SemiBold.ttf', 'InterTight-Bold.ttf']);
  await fam('JetBrainsMono', ['JetBrainsMono-Regular.ttf', 'JetBrainsMono-Medium.ttf', 'JetBrainsMono-SemiBold.ttf']);
  await fam('Roboto', ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-SemiBold.ttf', 'Inter-Bold.ttf']);
}

Widget _app(PPTheme theme, {bool still = false}) {
  final state = AppState()..auth = AuthStatus.signedOut;
  return ChangeNotifierProvider.value(
    value: state,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(theme, accentFor(theme, 'clay')),
      builder: still ? (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: true), child: child!) : null,
      home: const LoginScreen(),
    ),
  );
}

// Timers (the departure board's flaps) fire during a pump and ask for one more frame: settle before a picture.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Future<void> _size(WidgetTester tester, Size s) async {
  tester.view.physicalSize = s * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(() async {
    await _loadFonts(); // real glyph widths, so overflow checks match a phone
  });

  const sizes = <String, Size>{
    'small-phone': Size(320, 568),
    'phone': Size(390, 844),
    'big-phone': Size(430, 932),
    'tablet': Size(820, 1180),
    'tablet-landscape': Size(1180, 820),
  };

  for (final theme in PPTheme.values) {
    for (final e in sizes.entries) {
      testWidgets('fits ${e.key} in ${theme.name}, both modes', (tester) async {
        await _size(tester, e.value);
        await tester.pumpWidget(_app(theme));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Username or e-mail'), findsOneWidget);
        if (_shots && theme == PPTheme.light || _shots && theme == PPTheme.values.last && e.key == 'phone') {
          await expectLater(find.byType(MaterialApp), matchesGoldenFile('_login_shots/${theme.name}_${e.key}_signin.png'));
        }
        await tester.tap(find.text('Join with invite'));
        await _settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Invite code'), findsOneWidget);
        expect(find.text('Confirm password'), findsOneWidget);
        if (_shots && (theme == PPTheme.light || theme == PPTheme.values.last) && e.key == 'phone') {
          await expectLater(find.byType(MaterialApp), matchesGoldenFile('_login_shots/${theme.name}_${e.key}_join.png'));
        }
        await tester.tap(find.text('Sign in').first);
        await tester.pump(const Duration(milliseconds: 3000));
        expect(find.text('Invite code'), findsNothing);
        expect(find.text('Forgot password?'), findsOneWidget);
      });
    }
  }

  for (final scale in [1.3, 1.6, 2.0]) {
    testWidgets('large text ${scale}x fits a 320x568 phone in both modes', (tester) async {
      await _size(tester, const Size(320, 568));
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(_app(PPTheme.light));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Join with invite'));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the eye shows and hides the password', (tester) async {
    await _size(tester, const Size(390, 844));
    await tester.pumpWidget(_app(PPTheme.light));
    await tester.pump(const Duration(milliseconds: 300));
    TextField pw() => tester.widget<TextField>(find.ancestor(of: find.text('Password'), matching: find.byType(TextField)));
    expect(pw().obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(pw().obscureText, isFalse);
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();
    expect(pw().obscureText, isTrue);
  });

  testWidgets('Next moves from username to password', (tester) async {
    await _size(tester, const Size(390, 844));
    await tester.pumpWidget(_app(PPTheme.light));
    await tester.pump(const Duration(milliseconds: 300));
    final user = find.ancestor(of: find.text('Username or e-mail'), matching: find.byType(TextField));
    await tester.tap(user);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    final pw = tester.widget<TextField>(find.ancestor(of: find.text('Password'), matching: find.byType(TextField)));
    expect(pw.focusNode!.hasFocus, isTrue);
  });

  testWidgets('an empty sign-in shows its message, also with animations off', (tester) async {
    for (final still in [false, true]) {
      await _size(tester, const Size(390, 844));
      await tester.pumpWidget(_app(PPTheme.light, still: still));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign in').evaluate().isNotEmpty
          ? find.widgetWithText(ElevatedButton, 'Sign in')
          : find.text('Sign in').last);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Enter your username or e-mail, and your password.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
