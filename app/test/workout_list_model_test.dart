import 'dart:async';

import 'package:fittrack/data/result.dart';
import 'package:fittrack/data/workout_repository.dart';
import 'package:fittrack/data/workout_session.dart';
import 'package:fittrack/models/workout_list_model.dart';
import 'package:fittrack/models/workouts_model.dart';
import 'package:fittrack/screens/workouts_screen.dart';
import 'package:fittrack/widgets/session_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

WorkoutSession _session(int n, {String notes = ''}) => WorkoutSession(
  id: 's$n',
  userId: 'user-01',
  date: DateTime(2026, 1, 1).add(Duration(days: n)),
  exerciseIds: const ['ex-01'],
  durationMin: 30,
  notes: notes,
);

typedef _Request = ({int? page, int? limit, String? search});

/// Репозиторий, ответами которого управляет тест (по одному Completer на
/// запрос) и который запоминает параметры каждого запроса.
class _Repo implements WorkoutRepository {
  final requests = <_Request>[];
  final pending = <Completer<Result<List<WorkoutSession>>>>[];

  @override
  Future<Result<List<WorkoutSession>>> fetchAll({
    int? page,
    int? limit,
    String? search,
  }) {
    requests.add((page: page, limit: limit, search: search));
    final completer = Completer<Result<List<WorkoutSession>>>();
    pending.add(completer);
    return completer.future;
  }

  @override
  Future<Result<WorkoutSession>> create(WorkoutSession session) async =>
      Ok(session);

  @override
  Future<Result<WorkoutSession>> fetchById(String id) async => const Err('-');

  @override
  Future<Result<WorkoutSession>> update(WorkoutSession session) async =>
      Ok(session);

  @override
  Future<Result<void>> delete(String id) async => const Ok(null);
}

void main() {
  late _Repo repo;
  late WorkoutsModel workouts;
  late WorkoutListModel list;

  setUp(() {
    repo = _Repo();
    workouts = WorkoutsModel(repo);
    list = WorkoutListModel(repo, workouts, pageSize: 2);
    addTearDown(() {
      list.dispose();
      workouts.dispose();
    });
  });

  Future<void> answer(int index, List<WorkoutSession> items) async {
    repo.pending[index].complete(Ok(items));
    await pumpEventQueue();
  }

  test(
    'страница 2 догружается: полная страница = есть ещё, неполная = конец',
    () async {
      unawaited(list.load());
      await answer(0, [_session(3), _session(2)]);
      expect(list.hasMore, isTrue);

      unawaited(list.loadMore());
      // Повторный вызов в пути — не второй запрос.
      unawaited(list.loadMore());
      expect(repo.requests.map((r) => r.page), [1, 2]);
      expect(repo.requests.last.limit, 2);
      await answer(1, [_session(1)]);

      expect(list.items.map((s) => s.id), ['s3', 's2', 's1']);
      expect(list.hasMore, isFalse);
    },
  );

  test(
    'поиск уходит на сервер с первой страницы и сбрасывает список',
    () async {
      unawaited(list.load());
      await answer(0, [_session(3), _session(2)]);

      unawaited(list.search('  бег '));
      expect(list.items, isEmpty);
      expect(repo.requests.last, (page: 1, limit: 2, search: 'бег'));
      await answer(1, [_session(2, notes: 'бег')]);
      expect(list.items.map((s) => s.id), ['s2']);

      // Тот же запрос повторно не отправляется.
      unawaited(list.search('бег'));
      expect(repo.requests, hasLength(2));
    },
  );

  test('устаревший ответ прежнего поиска отбрасывается', () async {
    unawaited(list.search('а'));
    unawaited(list.search('б'));
    // Ответ нового запроса приходит раньше старого.
    await answer(1, [_session(2, notes: 'б')]);
    await answer(0, [_session(9, notes: 'а')]);

    expect(list.query, 'б');
    expect(list.items.map((s) => s.id), ['s2']);
  });

  test(
    'ошибка страницы 2 оставляет показанное; retry догружает ту же',
    () async {
      unawaited(list.search('x'));
      await answer(0, [_session(3), _session(2)]);

      unawaited(list.loadMore());
      repo.pending[1].complete(const Err('сбой'));
      await pumpEventQueue();
      expect(list.errorOnMore, isTrue);
      expect(list.items, hasLength(2));

      unawaited(list.retry());
      expect(repo.requests.last, (page: 2, limit: 2, search: 'x'));
      await answer(2, [_session(1)]);
      expect(list.items, hasLength(3));
      expect(list.error, isNull);
    },
  );

  test(
    'мутация не сужает счётчик полного дневника и обновляет список',
    () async {
      unawaited(workouts.load());
      unawaited(list.search('x'));
      // Полный дневник (без page) и страница поиска.
      expect(repo.requests.map((r) => r.page), [null, 1]);
      await answer(0, [for (var i = 1; i <= 5; i++) _session(i)]);
      await answer(1, [_session(5), _session(4)]);
      expect(workouts.count, 5);

      final removing = workouts.remove('s5');
      await removing;
      // Счётчик считает весь дневник, а не видимую страницу.
      expect(workouts.count, 4);
      expect(list.items.map((s) => s.id), ['s4']);
      // Тихий перезапрос первой страницы с тем же поиском.
      expect(repo.requests.last, (page: 1, limit: 2, search: 'x'));
      await answer(2, [_session(4), _session(3)]);
      expect(list.items.map((s) => s.id), ['s4', 's3']);
      expect(workouts.count, 4);
    },
  );

  testWidgets('экран: поиск по заметке и «Показать ещё» на странице 2', (
    tester,
  ) async {
    final backend = TestBackend();
    // Fake ждёт Future.delayed: в FakeAsync тест зависнет, нужен runAsync.
    await tester.runAsync(() async {
      for (var i = 0; i < 12; i++) {
        await backend.workouts.create(_session(100 + i, notes: 'пробежка $i'));
      }
    });
    await pumpScreen(tester, const WorkoutsScreen(), backend: backend);
    // 13 + 12 = 25 записей: первая страница — 20.
    expect(backend.workouts.requests.where((r) => r.page == 1), isNotEmpty);

    final more = find.text('Показать ещё');
    await tester.scrollUntilVisible(
      more,
      300,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(backend.workouts.requests.any((r) => r.page == 2), isTrue);
    expect(more, findsNothing);

    await tester.enterText(find.byType(SearchBar), 'пробежка 3');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(backend.workouts.requests.last.search, 'пробежка 3');
    expect(find.byType(SessionCard), findsOneWidget);
  });
}
