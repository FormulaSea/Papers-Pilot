import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/exam_cards.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/notification_service.dart';
import 'package:paperpilot/core/offline_pack_sync.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/zk_crypto.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ExamCardReview rev(Duration due, {int reps = 1, int lapses = 0, String rating = 'good', DateTime? at}) => ExamCardReview.fromJson({
        'due_at': ExamCards.iso(DateTime.now().add(due)),
        'reps': reps,
        'lapses': lapses,
        'last_rating': rating,
        'updated_at': ExamCards.iso(at),
      });

  test('known means three weeks away, in the list as in the piles', () {
    for (final (r, want) in [
      (rev(const Duration(days: 2)), ExamCardState.learning),
      (rev(const Duration(days: 40), rating: 'hard'), ExamCardState.known),
      (rev(const Duration(days: -1)), ExamCardState.due),
    ]) {
      expect(ExamCards.state(r, ExamCards.iso()), want);
      if (want != ExamCardState.due) expect(ExamCards.pile(r), want.name);
    }
  });

  test('ten new cards a day means ten', () {
    final cards = [for (var i = 0; i < 25; i++) ExamCard.fromJson({'id': 'phy-$i', 'q': 'Q'}, subjectKey: 'physics')];
    final some = {for (final c in cards.take(4)) c.id: rev(const Duration(days: 2))};
    expect(ExamCards.newLeft(cards, some, const {}), 6);
    // answered twice, or an old card forgotten today: this phone saw which one was new
    some['phy-0'] = rev(const Duration(days: 2), reps: 1, lapses: 1);
    some['phy-9'] = rev(const Duration(minutes: 15), reps: 0, lapses: 1, rating: 'again');
    expect(ExamCards.newLeft(cards, some, const {'phy-0': true, 'phy-9': false}), 6);
    expect(ExamCards.newLeft(cards, {for (final c in cards) c.id: rev(const Duration(days: 2))}, const {}), 0);
    expect(ExamCards.newLeft(cards, {for (final c in cards) c.id: rev(const Duration(days: 2), at: DateTime.now().subtract(const Duration(days: 2)))}, const {}), 10);
  });

  test('after a reset the ten new cards of the day are back', () async {
    final dir = await Directory.systemTemp.createTemp('pp_cards');
    addTearDown(() => dir.delete(recursive: true));
    final store = OfflineStore.instance
      ..configureTestDirectories(dir)
      ..setUserScope(7);
    final cards = [for (var i = 0; i < 25; i++) ExamCard.fromJson({'id': 'phy-$i', 'q': 'Q'}, subjectKey: 'physics')];
    final begun = {for (final c in cards.take(10)) c.id: true};
    await store.writeJson('exam_cards_begun', {'day': ExamCards.day(DateTime.now()), 'ids': begun});
    expect(ExamCards.newLeft(cards, const {}, begun), 10); // an open Cards page still remembers them
    await store.forgetProgress();
    expect(await store.readJson('exam_cards_begun'), isNull);
  });

  test('settings that arrive after the student left are not used', () async {
    SharedPreferences.setMockInitialValues({'u_7_pp_notif_prefs_v1': '{"enabled":false}', 'u_8_pp_notif_prefs_v1': '{"enabled":true}'});
    final ns = NotificationService.instance..setUserScope(null);
    addTearDown(() => ns.setUserScope(null));
    ns
      ..setUserScope(7)
      ..setUserScope(null);
    await pumpEventQueue();
    expect(ns.prefs.enabled, const NotificationPrefs().enabled);
    ns.setUserScope(7);
    await pumpEventQueue();
    expect(ns.prefs.enabled, isFalse); // the check above would see it
  });

  test('due cards offline are the rated ones of my subjects', () async {
    final dir = await Directory.systemTemp.createTemp('pp_cards');
    addTearDown(() => dir.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final store = OfflineStore.instance..setUserScope(7);
    await store.writeJson('exam_cards', {
      'shared': {},
      'subjects': [
        for (final (k, p) in [('physics', 'phy'), ('biology', 'bio')])
          {'key': k, 'name': k, 'cats': [], 'themes': [], 'cards': [for (var i = 0; i < 3; i++) {'id': '$p-$i', 'q': 'Q'}]},
      ],
    });
    await store.writeJson('exam_cards_reviews', {
      'reviews': {'phy-0': rev(const Duration(days: -1)).toJson(), 'phy-1': rev(const Duration(days: 3)).toJson(), 'bio-0': rev(const Duration(days: -1)).toJson()},
    });
    final mine = [SubjectPref('IB Physics', 'HL')];
    expect(await ExamCards.dueOnThisPhone(store, mine), 1);
    expect(await ExamCards.dueOnThisPhone(store, mine, all: true), 2);
  });

  test('offline notes are found under the name the library uses', () {
    final notes = [for (final s in ['IB Mathematics', 'IB Physics (First Assessment 2025)', 'IB Biology']) {'subject_name': s}];
    names(List<String> subjects) => [for (final n in OfflineVaultSync.notesOf(notes, subjects)) n['subject_name']];
    expect(names(['IB Mathematics: Applications & Interpretation']), ['IB Mathematics']);
    expect(names(['IB Physics']), ['IB Physics (First Assessment 2025)']);
  });

  test('"Personalized copy" off leaves the general text', () {
    tzdata.initializeTimeZones();
    texts(bool on) => {
          for (final r in NotificationService.planSchedule(
            now: tz.TZDateTime(tz.getLocation('Europe/London'), 2026, 12, 11, 6),
            prefs: NotificationPrefs(aiCoachArtifacts: on),
            aiDaily: const [('ai', 'b')],
            aiMorning: const [('ai', 'b')],
            offlineCopy: (_, __, ___) => ('plain', 'b'),
          ))
            r.title
        };
    expect(texts(true), contains('ai'));
    expect(texts(false), isNot(contains('ai')));
  });

  test('reminders that were switched off stay off at sign-in', () async {
    SharedPreferences.setMockInitialValues({'u_7_pp_notif_prefs_v1': '{"enabled":false}', 'pp_notif_paused': true});
    var asked = 0;
    final api = Api.create(baseUrl: 'http://x', client: MockClient((_) async {
      asked++;
      return http.Response('{}', 200, headers: {'content-type': 'application/json', 'set-cookie': 'session=x; Path=/'});
    }));
    await api.get('/api/any'); // brings the session cookie
    asked = 0;
    expect(api.hasSession, isTrue);
    final ns = NotificationService.instance..debugMarkInitialized(true);
    addTearDown(() => ns.debugMarkInitialized(false));
    ns.setUserScope(7);
    await ns.checkCloudCoachNudges(api);
    expect(asked, 0);
    expect((await SharedPreferences.getInstance()).getBool('pp_notif_paused'), isTrue);
  });

  group('vault', () {
    late Map<String, dynamic> vault;
    late Uint8List seed;
    final vmk = ZkCrypto.randomBytes(32);
    const params = {'name': 'PBKDF2-HMAC-SHA256', 'iterations': 1000};
    setUpAll(() async {
      final salt = ZkCrypto.randomBytes(16);
      seed = ZkCrypto.randomBytes(32);
      vault = {
        'kdf_salt_b64': base64Encode(salt),
        'kdf_params': params,
        'key_epoch': 1,
        'wrapped_vmk_pw': await ZkCrypto.aeadEncrypt(await ZkCrypto.derivePasswordKek('pw', salt, params), vmk, 'pp-vmk-pw-v1|alice', keyEpoch: 1),
        'wrapped_vmk_rk': await ZkCrypto.aeadEncrypt((await ZkCrypto.deriveRecoveryKeys(seed)).recKek, vmk, 'pp-vmk-rk-v1|alice', keyEpoch: 1),
      };
    });

    test('a key that is ready after the sign-out is thrown away', () async {
      final api = Api.create(baseUrl: 'http://x', client: MockClient((_) async => http.Response(jsonEncode({'enrolled': true, 'vault': vault}), 200, headers: {'content-type': 'application/json'})));
      final z = ZkVaultSession.instance..lock();
      expect(await z.unlockWithPassword(api: api, username: 'alice', password: 'pw'), isTrue);
      z.lock();
      final late = z.unlockWithPassword(api: api, username: 'alice', password: 'pw');
      z.lock();
      expect(await late, isFalse);
      expect(z.isUnlocked, isFalse);
    });

    test('the recovery key works with @ before the name', () async {
      final api = Api.create(baseUrl: 'http://x', client: MockClient((r) async => http.Response(
          jsonEncode(r.url.path.endsWith('challenge') ? {'nonce': 'n', 'key_epoch': 1, 'wrapped_vmk_rk': vault['wrapped_vmk_rk']} : {'key_epoch': 2}), 200, headers: {'content-type': 'application/json'})));
      await ZkVaultSession.instance.resetPasswordWithRecoveryKey(
          api: api, username: '@Alice', recoveryKey: ZkCrypto.formatRecoveryKey(seed), newPassword: 'newpassword1');
      expect(ZkVaultSession.instance.isUnlocked, isTrue);
      ZkVaultSession.instance.lock();
    });
  });
}
