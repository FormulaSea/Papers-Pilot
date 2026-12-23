import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paperpilot/core/models.dart';
import 'package:paperpilot/core/offline_store.dart';
import 'package:paperpilot/widgets/common.dart';

/// A question has a difficulty label only once students' results are clear. Offline, the filter works like the server's.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> q(int id, String subject, String difficulty) =>
      {'db_id': id, 'subject_name': subject, 'topic': 'T', 'level': 'HL', 'paper': 'Paper 2', 'year': 2024, 'marks': 5, 'difficulty': 'hard', 'rating': difficulty, 'mastery_status': 'unseen'};

  test('unrated questions can be found, sort last and hide the filter when nothing is rated', () async {
    final tmp = await Directory.systemTemp.createTemp('ratings_');
    final store = OfflineStore.instance;
    store.configureTestDirectories(tmp);
    store.setUserScope(77);
    await store.writeVaultQuestions([q(1, 'Physics', ''), q(2, 'Physics', 'hard'), q(3, 'Physics', 'easy'), q(4, 'Chemistry', '')]);

    Future<List<int>> ids({String difficulty = '', String sort = 'year_desc'}) async {
      final r = await store.queryOfflineBank(subject: 'Physics', difficulty: difficulty, sort: sort);
      return [for (final m in r['questions'] as List) (m as Map)['db_id'] as int];
    }

    expect(await ids(difficulty: 'unrated'), [1]);
    expect(await ids(difficulty: 'hard'), [2]);
    expect(await ids(difficulty: 'medium'), isEmpty);
    expect(await ids(sort: 'difficulty_desc'), [2, 3, 1]);
    expect(await ids(sort: 'difficulty_asc'), [3, 2, 1]);
    expect(((await store.queryOfflineBank(subject: 'Physics'))['facets'] as Map)['rated_questions'], 2);
    expect(((await store.queryOfflineBank(subject: 'Chemistry'))['facets'] as Map)['rated_questions'], 0);
    expect(difficultyChoices.map((d) => d.$1), ['', 'easy', 'medium', 'hard', 'unrated']);
    await store.writeVaultQuestions([q(5, 'Physics', '')..remove('rating')]); // saved by an older version, with a guess
    expect(await ids(difficulty: 'hard'), isEmpty);
    expect(Question(q(5, 'Physics', '')..remove('rating')).difficulty, '');
    await tmp.delete(recursive: true);
  });
}
