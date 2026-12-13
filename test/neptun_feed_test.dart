import 'package:flutter_test/flutter_test.dart';
import 'package:nhnk/API/neptun_feed.dart';

void main() {
  const realTask = {
    'unipollReportId': 'dca1',
    'subjectId': 'cd71',
    'name': 'OKÉ - Oktatói és kurzusértékelő kérdőív 2026/2027/I',
    'deadLine': '2027-01-25T23:59:00',
    'taskType': 'Questionnaire',
    'created': '2026-11-23T11:35:00',
    'uiDisplayState': {'type': 0, 'reasons': []},
  };

  test('parses real GetTasks shape', () {
    final t = NeptunFeed.parseTasks([realTask]).single;
    expect(t.id, 'dca1');
    expect(t.isQuestionnaire, true);
    expect(t.deadline, DateTime(2027, 1, 25, 23, 59));
  });

  test('tolerates unknown / empty shapes', () {
    expect(NeptunFeed.parseTasks({'expiringTasks': []}), isEmpty);
    expect(NeptunFeed.parseTasks(null), isEmpty);
    expect(NeptunFeed.parseTasks('x'), isEmpty);
    final t = NeptunFeed.parseTasks({
      'expiringTasks': [
        {'title': 'Foo', 'dueDate': '2027-02-01T10:00:00', 'type': 'Weird', 'id': 5},
        {'nothing': 1},
        3,
      ]
    });
    expect(t.single.name, 'Foo');
    expect(t.single.id, '5');
    expect(t.single.isQuestionnaire, false);
  });

  test('merge dedupes by id and by name+deadline', () {
    final a = NeptunFeed.parseTasks([realTask]);
    final b = NeptunFeed.parseTasks([
      realTask,
      {'name': 'X', 'deadline': '2027-02-01T10:00:00'},
    ]);
    final c = NeptunFeed.parseTasks([
      {'name': 'x', 'deadline': '2027-02-01T10:00:00', 'id': 'k'},
    ]);
    expect(NeptunFeed.mergeTasks([a, b, c]).length, 2);
  });

  test('upcomingTasks drops past/undated and orders by deadline', () {
    final now = DateTime(2026, 12, 13);
    final tasks = [
      FeedTask(id: '1', name: 'late', deadline: DateTime(2027, 3, 1)),
      FeedTask(id: '2', name: 'past', deadline: DateTime(2026, 1, 1)),
      const FeedTask(id: '3', name: 'none'),
      FeedTask(id: '4', name: 'soon', deadline: DateTime(2026, 12, 20)),
    ];
    expect(NeptunFeed.upcomingTasks(tasks, now).map((t) => t.name), ['soon', 'late']);
  });

  test('news parsing strips HTML, handles unknown shapes, newest first', () {
    expect(NeptunFeed.parseNews([]), isEmpty);
    final n = NeptunFeed.parseNews([
      {'id': 1, 'subject': 'Old', 'text': '<p>Hello&nbsp;<b>world</b></p>', 'created': '2026-01-01T00:00:00'},
      {'title': 'New', 'content': 'x', 'publishDate': '2026-06-01T00:00:00'},
      {'junk': true},
    ]);
    expect(n.map((e) => e.title), ['New', 'Old']);
    expect(n.last.body, 'Hello world');
    expect(n.last.id, '1');
    expect(n.first.id, isNotEmpty);
  });

  test('task JSON round trip', () {
    final t = NeptunFeed.parseTasks([realTask]).single;
    final r = FeedTask.fromJson(t.toJson())!;
    expect(r.dedupeKey, t.dedupeKey);
    expect(r.deadline, t.deadline);
  });

  test('expiring tasks and news with the field names seen in a Neptun web bundle', () {
    final tasks = NeptunFeed.parseTasks({
      'expiringTasks': [
        {'taskName': 'ZH jelentkezés', 'subjectName': 'Analízis', 'taskType': 'MidTerm', 'taskEndDate': '2026-12-18T12:00:00', 'courseCode': 'E1'}
      ]
    });
    expect(tasks.single.name, 'ZH jelentkezés');
    expect(tasks.single.deadline, DateTime(2026, 12, 18, 12));
    final news = NeptunFeed.parseNews([
      {'title': 'Ünnepi nyitvatartás', 'data': '<p>Zárva <b>dec. 22</b>-től</p>', 'shortData': 'Zárva', 'startDate': '2026-12-10T08:00:00'}
    ]);
    expect(news.single.title, 'Ünnepi nyitvatartás');
    expect(news.single.body, contains('dec. 22'));
  });
}
