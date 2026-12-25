import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = OfflineStore.instance;
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('pp_list_');
    store
      ..configureTestDirectories(tmp)
      ..setUserScope(7);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Map<String, dynamic> q(int id, {String level = 'HL', List<String> topics = const ['A'], int marks = 5, bool sure = true, String status = 'unseen'}) => {
        'id': id, 'db_id': id, 'subject_name': 'IB Physics', 'level': level, 'topic': topics.first, 'topics': topics,
        'marks': marks, 'marks_verified': sure, 'mastery_status': status, 'year': 2024,
      };
  List<int> ids(Map<String, dynamic> r) => [for (final m in r['questions'] as List) (m as Map)['id'] as int]..sort();

  test('without a connection the level, the topics and guessed marks work as online', () async {
    await store.writeVaultQuestions([
      q(1), q(2, level: 'SL'), q(3, level: 'HL, SL', topics: ['A', 'B']), q(4, level: 'SL', marks: 1, sure: false), q(5, level: 'SL', marks: 1),
    ]);
    final mine = [SubjectPref('IB Physics', 'SL')];
    expect(ids(await store.queryOfflineBank(subject: 'IB Physics', mySubjects: mine)), [2, 3, 4, 5]);
    expect(ids(await store.queryOfflineBank(subject: 'IB Physics', mySubjects: mine, level: 'ALL')), [1, 2, 3, 4, 5]);
    expect(ids(await store.queryOfflineBank(mySubjects: mine, level: 'ALL')), [1, 2, 3, 4, 5]);
    expect(ids(await store.queryOfflineBank(subject: 'IB Physics')), [1, 2, 3, 4, 5]);
    expect(ids(await store.queryOfflineBank(topics: ['B'])), [3]);
    final facets = (await store.queryOfflineBank())['facets'] as Map;
    expect({for (final t in facets['topics'] as List) (t as Map)['name']: t['count']}, {'A': 5, 'B': 1});
    expect(ids(await store.queryOfflineBank(marksMin: 3)), [1, 2, 3, 4]); // 4 is only a guess
    // the numbers beside the topics belong to the level shown
    final own = (await store.queryOfflineBank(subject: 'IB Physics', mySubjects: mine))['facets'] as Map;
    expect({for (final t in own['topics'] as List) (t as Map)['name']: t['count']}, {'A': 4, 'B': 1});
  });

  test('marking a page of unseen questions skips none of the next', () async {
    await store.writeVaultQuestions([for (var i = 1; i <= 12; i++) q(i)]);
    final first = ids(await store.queryOfflineBank(status: 'unseen', pageSize: 5));
    await store.writeVaultQuestions([for (var i = 1; i <= 12; i++) q(i, status: first.contains(i) ? 'correct' : 'unseen')]);
    final shown = {...first};
    for (var page = 2; page <= 3; page++) {
      shown.addAll(ids(await store.queryOfflineBank(status: 'unseen', page: page, pageSize: 5, seen: {...shown})));
    }
    expect(shown, {for (var i = 1; i <= 12; i++) i});
  });
}
