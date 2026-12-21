// Lanterns in place of the paper plane (website, Dec 2026): loader, incense timer, lantern string on Today,
// tour route, sky lantern, and the colour profile pictures with the four lanterns.
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/app_tour.dart';
import 'package:paperpilot/widgets/common.dart';
import 'package:paperpilot/widgets/lantern_art.dart';
import 'package:paperpilot/widgets/lanterns.dart';

Widget _wrap(Widget child, {bool still = false}) => MaterialApp(
      theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')),
      builder: (ctx, c) => MediaQuery(data: MediaQuery.of(ctx).copyWith(disableAnimations: still), child: c!),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  group('profile pictures', () {
    test('the website\'s 15 pictures: four lanterns in place of the paper plane', () {
      final ids = [for (final a in kAvatars) a.id];
      expect(ids, hasLength(15));
      expect(ids.take(4), ['lantern', 'seal', 'skylamp', 'toro']);
      expect(ids, containsAll(['atom', 'flask', 'leaf', 'planet', 'mountain', 'wave', 'star', 'moon', 'compass', 'pencil', 'bulb']));
      expect(ids, isNot(contains('plane')));
      for (final a in kAvatars) {
        expect(a.art, startsWith('<svg xmlns="http://www.w3.org/2000/svg"'), reason: a.id);
        expect(a.art, isNot(contains('__P__')), reason: a.id);
      }
    });

    test('a saved paper plane shows as the lantern', () {
      expect(avatarById('plane')!.id, 'lantern');
      expect(avatarById('toro')!.label, 'Stone lantern');
      expect(avatarById('nope'), isNull);
    });

    testWidgets('pictures fill the circle', (tester) async {
      await tester.pumpWidget(_wrap(const Row(mainAxisSize: MainAxisSize.min, children: [
        AvatarCircle(avatarId: 'lantern', initial: 'K', size: 48),
        AvatarCircle(avatarId: 'plane', initial: 'K', size: 48),
        AvatarCircle(avatarId: null, initial: 'K', size: 48),
      ])));
      expect(tester.takeException(), isNull);
      expect(find.byType(SvgPicture), findsNWidgets(2));
      expect(find.text('K'), findsOneWidget);
    });
  });

  group('lantern pieces', () {
    test('the drawings came across whole', () {
      for (final svg in [kLanternChochin, kLanternSomato, kRouteLanternLit, kRouteLanternDim, kRouteToroLit, kRouteToroDim, kSkyLantern]) {
        expect(svg, startsWith('<svg xmlns='));
        expect(svg, endsWith('</svg>'));
        expect(svg, isNot(contains('__P__')));
        expect(svg, isNot(contains('class=')));
      }
    });

    testWidgets('loader, string, incense clock and sky lantern render; nothing ticks with Reduce Motion', (tester) async {
      await tester.pumpWidget(_wrap(
        Column(mainAxisSize: MainAxisSize.min, children: [
          const LanternLoader(),
          const LanternLoader(),
          const SizedBox(width: 300, height: 64, child: LanternString(stops: 4, lit: [true, true, false, false], current: 1, ember: .4)),
          SizedBox(
            width: 300,
            child: IncenseClock(started: DateTime(2026, 12, 21, 9, 5), length: const Duration(minutes: 45), elapsed: const Duration(minutes: 15)),
          ),
          const SizedBox(width: 30, height: 38, child: SkyLantern()),
          const EmberDot(),
        ]),
        still: true,
      ));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      expect(find.text('09:05'), findsOneWidget);
      expect(find.text('09:50'), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('loading screens show a lantern, not a ring', (tester) async {
      await tester.pumpWidget(_wrap(const LoadingView(label: 'Loading…'), still: true));
      expect(find.byType(LanternLoader), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    test('tour route kind follows the website\'s username hash', () {
      // values printed by the website's _routeKind for the same names
      expect(tourRouteIsStonePath('kerem'), isFalse);
      expect(tourRouteIsStonePath('ada'), isFalse);
      expect(tourRouteIsStonePath('demo'), isTrue);
      expect(tourRouteIsStonePath(''), isFalse);
    });

    test('the tour ends on Today with "Your lamp is lit."', () {
      final last = AppTourController.steps.last;
      expect(last.title, 'Your lamp is lit.');
      expect(last.navTab, 0);
      expect(last.isLast, isTrue);
      expect(AppTourController.steps.where((s) => s.isLast), hasLength(1));
    });
  });
}
