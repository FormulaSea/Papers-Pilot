import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:paperpilot/core/api.dart';
import 'package:paperpilot/core/languages.dart';
import 'package:paperpilot/core/local_analytics.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/core/updater.dart';
import 'package:paperpilot/state/app_state.dart';
import 'package:paperpilot/theme/app_theme.dart';
import 'package:paperpilot/theme/tokens.dart';
import 'package:paperpilot/widgets/common.dart';
import 'package:paperpilot/widgets/update_ui.dart';

class _News extends Updater {
  bool on = false;
  @override
  bool get showCard => on;
  void show(bool v) {
    latest = const UpdateInfo(version: '9.9.9', build: 99999, minBuild: 1, apkUrl: '', sha256: '', size: 1, notes: '');
    on = v;
    notifyListeners();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('oral plan: what two devices wrote in different fields and points stays', () {
    Map<String, dynamic> doc(Map<String, dynamic> oral) => {...LangStore.empty(), 'oral': oral};
    final web = {'u': 300, 'tb': 0, 't': {'issue': 100, 'date': 300, 'o0': 100, 'o1': 300}, 'issue': 'old', 'date': '2027-02-01', 'outline': ['a', 'web']};
    final phone = {'u': 200, 'tb': 0, 't': {'issue': 200, 'date': 100, 'o0': 200, 'o1': 100}, 'issue': 'new', 'date': '', 'outline': ['phone', 'b']};
    for (final o in [LangStore.merge(doc(web), doc(phone)), LangStore.merge(doc(phone), doc(web))]) {
      final oral = asMap(o['oral']);
      expect([oral['issue'], oral['date'], oral['outline']], ['new', '2027-02-01', ['phone', 'web']]);
      expect(asMap(oral['t'])['issue'], 200);
    }
    // a plan from before there were times for each field
    final old = asMap(LangStore.merge(doc({'u': 50, 'issue': 'x', 'outline': ['p']}), doc(phone))['oral']);
    expect(old['issue'], 'new');
  });

  test('an SL student offline sees no HL-only questions in the numbers', () {
    final me = User.fromJson({'id': 7, 'username': 'u', 'my_subjects': [{'subject': 'IB Physics', 'level': 'SL'}]});
    Map<String, dynamic> q(int id, String level, String st) => {'db_id': id, 'subject_name': 'IB Physics', 'topic': 'T', 'level': level, 'mastery_status': st};
    final all = [q(1, 'SL', 'correct'), q(2, 'HL', 'wrong'), q(3, 'SL/HL', 'wrong'), q(4, '', 'correct')];
    expect(asMap(LocalAnalytics.buildOfflineAnalytics(all, user: me)['kpis'])['total_questions'], 3);
    expect(asMap(LocalAnalytics.buildOfflineAnalytics(all, user: me, subjectFilter: 'IB Physics')['kpis'])['mistakes'], 1);
    expect(asMap(asList(LocalAnalytics.buildOfflineHome(all, const [], user: me)['subject_cards']).single)['total_questions'], 3);
    expect(asMap(LocalAnalytics.buildOfflineAnalytics(all)['kpis'])['total_questions'], 4);
  });

  test('a saved date far ahead can be opened again', () {
    final far = DateTime(DateTime.now().year + 9, 5, 1);
    expect(lastPickable(far), far);
    expect(lastPickable(DateTime.now()).year, DateTime.now().year + 5);
  });

  group('with a phone store', () {
    late Directory tmp;
    late List<http.Request> asked;
    late AppState s;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('pp_kept_');
      OfflineStore.instance
        ..configureTestDirectories(tmp)
        ..setUserScope(7);
      asked = [];
      Api.instance
        ..baseUrl = 'http://pp.test'
        ..testClient = MockClient((r) async {
          asked.add(r);
          return http.Response('{}', 200, headers: {'content-type': 'application/json'});
        });
      s = AppState()
        ..auth = AuthStatus.signedIn
        ..user = User.fromJson({'id': 7, 'username': 'u'});
    });
    tearDown(() {
      Api.instance.testClient = http.Client();
      tmp.deleteSync(recursive: true);
    });

    test('a coursework tick says when it was made', () async {
      s.clock = () => DateTime.fromMillisecondsSinceEpoch(1766650000000);
      s.saveCoursework('ia', tick: 'step1', on: true);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final sent = asMap(asMap(asMap(jsonDecode(asked.single.body))['ui_prefs'])['coursework'])['ia'];
      expect(sent, {'set': {'step1': true}, 'at': {'step1': 1766650000}});
    });

    test('after a reset the phone has no old answers left, and other changes still wait', () async {
      final st = s.store;
      await st.writeVaultQuestions([{'db_id': 1, 'mastery_status': 'wrong', 'wrong_count': 2, 'user_notes': 'keep'}]);
      await st.recordLocalAttempt(qid: 1, subject: 'IB Physics', topic: 'T', status: 'wrong');
      await st.writeJson('home', {'streak': {'current': 4}});
      await st.enqueueWrite(method: 'POST', path: '/api/bank/question/1/attempt', body: {'status': 'wrong'}, dedupeKey: 'a');
      await st.enqueueWrite(method: 'POST', path: '/api/bank/question/1/user-state', body: {'user_notes': 'keep'}, dedupeKey: 'n');
      await s.forgetProgress();
      final q = (await st.readVaultQuestions()).single;
      expect([q['mastery_status'], q['wrong_count'], q['user_notes']], ['', 0, 'keep']);
      expect(await st.readLocalAttempts(), isEmpty);
      expect(await st.readJson('home'), isNull);
      expect([for (final e in await st.readOutbox()) e.dedupeKey], ['n']);
      expect(s.outboxCount, 1);
    });
  });

  testWidgets('an update notice does not throw away what is being typed', (t) async {
    final news = _News();
    await t.pumpWidget(ChangeNotifierProvider<Updater>.value(
      value: news,
      child: MaterialApp(theme: buildTheme(PPTheme.light, accentFor(PPTheme.light, 'clay')), home: const UpdateGate(child: Scaffold(body: TextField()))),
    ));
    await t.enterText(find.byType(TextField), 'half a sentence');
    news.show(true);
    await t.pump();
    expect(find.text('half a sentence'), findsNothing); // covered
    news.show(false);
    await t.pump();
    expect(find.text('half a sentence'), findsOneWidget);
  });
}
