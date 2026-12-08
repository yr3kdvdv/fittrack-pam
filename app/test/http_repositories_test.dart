import 'dart:convert';

import 'package:fittrack/auth/auth_repository.dart';
import 'package:fittrack/data/api/api_client.dart';
import 'package:fittrack/data/http_exercise_repository.dart';
import 'package:fittrack/data/http_profile_repository.dart';
import 'package:fittrack/data/http_workout_repository.dart';
import 'package:fittrack/data/result.dart';
import 'package:fittrack/data/workout_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Token implements ApiCredentials {
  @override
  String? get token => 'jwt';

  @override
  Future<void> unauthorized(String rejectedToken) async {}
}

http.Response _json(Object? body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

http.Response _error(int status, String code) => _json({
  'error': {'code': code, 'message': 'english text'},
}, status);

/// Клиент, который запоминает запросы и отвечает [handler].
(ApiClient, List<http.Request>) _api(
  http.Response Function(http.Request request) handler,
) {
  final requests = <http.Request>[];
  final api = ApiClient(
    baseUrl: 'http://server.test',
    httpClient: MockClient((request) async {
      requests.add(request);
      return handler(request);
    }),
  )..credentials = _Token();
  return (api, requests);
}

Map<String, Object?> _sessionJson(int id, {String date = '2026-10-17'}) => {
  'id': id,
  'userId': 7,
  'date': date,
  'exerciseIds': [5, 1],
  'durationMin': 50,
  'notes': 'Подтягивания 4×8',
};

Map<String, Object?> _exerciseJson(int id) => {
  'id': id,
  'name': 'Упражнение $id',
  'muscleGroup': 'Ноги',
  'description': 'Описание',
  'imageUrl': '/media/$id.jpg',
  'technique': ['Шаг 1', 'Шаг 2'],
};

T _ok<T>(Result<T> result) => switch (result) {
  Ok(:final value) => value,
  Err(:final msg) => throw TestFailure('ожидался Ok, пришло Err($msg)'),
};

String _err<T>(Result<T> result) => switch (result) {
  Ok() => throw TestFailure('ожидался Err'),
  Err(:final msg) => msg,
};

void main() {
  group('HttpWorkoutRepository', () {
    test('fetchAll собирает все страницы сервера по 100', () async {
      final (api, requests) = _api((request) {
        final page = int.parse(request.url.queryParameters['page']!);
        final items = page == 1
            ? [for (var i = 1; i <= 100; i++) _sessionJson(i)]
            : [for (var i = 101; i <= 130; i++) _sessionJson(i)];
        return _json({
          'items': items,
          'page': page,
          'limit': 100,
          'total': 130,
        });
      });

      final sessions = _ok(await HttpWorkoutRepository(api).fetchAll());

      expect(sessions, hasLength(130));
      expect(requests, hasLength(2));
      expect(requests.first.url.queryParameters, {'page': '1', 'limit': '100'});
      final first = sessions.first;
      expect(first.id, '1');
      expect(first.userId, '7');
      expect(first.date, DateTime(2026, 10, 17));
      expect(first.exerciseIds, ['5', '1']);
      expect(first.durationMin, 50);
      expect(first.notes, 'Подтягивания 4×8');
    });

    test('пустой дневник — пустой список, один запрос', () async {
      final (api, requests) = _api(
        (_) => _json({'items': [], 'page': 1, 'limit': 100, 'total': 0}),
      );
      expect(_ok(await HttpWorkoutRepository(api).fetchAll()), isEmpty);
      expect(requests, hasLength(1));
    });

    test('create отправляет поля формы без id и берёт id сервера', () async {
      final (api, requests) = _api((_) => _json(_sessionJson(42), 201));
      final draft = WorkoutSession(
        id: '',
        userId: '',
        date: DateTime(2026, 3, 5),
        exerciseIds: ['5', '1'],
        durationMin: 50,
        notes: 'Подтягивания 4×8',
      );

      final created = _ok(await HttpWorkoutRepository(api).create(draft));

      expect(created.id, '42');
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/workout-sessions');
      expect(jsonDecode(utf8.decode(request.bodyBytes)), {
        'date': '2026-03-05',
        'durationMin': 50,
        'exerciseIds': [5, 1],
        'notes': 'Подтягивания 4×8',
      });
    });

    test('update — PUT по id; delete — 204 без тела даёт Ok', () async {
      final (api, requests) = _api(
        (request) => request.method == 'DELETE'
            ? http.Response('', 204)
            : _json(_sessionJson(9, date: '2026-10-18')),
      );
      final repository = HttpWorkoutRepository(api);
      final session = WorkoutSession(
        id: '9',
        userId: '7',
        date: DateTime(2026, 10, 18),
        exerciseIds: ['1'],
        durationMin: 65,
        notes: '',
      );

      expect(
        _ok(await repository.update(session)).date,
        DateTime(2026, 10, 18),
      );
      expect(await repository.delete('9'), isA<Ok<void>>());
      expect(
        [for (final r in requests) '${r.method} ${r.url.path}'],
        ['PUT /workout-sessions/9', 'DELETE /workout-sessions/9'],
      );
    });

    test('404 (своя удалена или чужая) — сообщение темы', () async {
      final (api, _) = _api((_) => _error(404, 'NOT_FOUND'));
      final repository = HttpWorkoutRepository(api);
      expect(_err(await repository.fetchById('5')), 'Тренировка не существует');
      expect(_err(await repository.delete('5')), 'Тренировка не существует');
    });

    test('400 сервера — русский текст, английский message не виден', () async {
      final (api, _) = _api((_) => _error(400, 'VALIDATION_ERROR'));
      final draft = WorkoutSession(
        id: '',
        userId: '',
        date: DateTime(2026, 1, 1),
        exerciseIds: ['1'],
        durationMin: 10,
        notes: '',
      );
      final message = _err(await HttpWorkoutRepository(api).create(draft));
      expect(message, contains('Сервер не принял данные'));
      expect(message, isNot(contains('english')));
    });

    test('ответ не той формы — «непонятный ответ», без падения', () async {
      for (final body in [
        {'id': '1'}, // id строкой
        {..._sessionJson(1), 'date': '17.10.2026'},
        {
          ..._sessionJson(1),
          'exerciseIds': ['5'],
        },
        [1, 2, 3],
      ]) {
        final (api, _) = _api((_) => _json(body));
        expect(
          _err(await HttpWorkoutRepository(api).fetchById('1')),
          contains('непонятный ответ'),
          reason: '$body',
        );
      }
    });

    test('нечисловой id упражнения в черновике — запрос не уходит', () async {
      final (api, requests) = _api((_) => _json(_sessionJson(1), 201));
      final draft = WorkoutSession(
        id: '',
        userId: '',
        date: DateTime(2026, 1, 1),
        exerciseIds: ['ex-01'],
        durationMin: 10,
        notes: '',
      );
      expect(
        _err(await HttpWorkoutRepository(api).create(draft)),
        contains('нет в каталоге'),
      );
      expect(requests, isEmpty);
    });

    test(
      'успешный статус по контракту: POST 201, чтение/PUT 200, DELETE 204',
      () async {
        final draft = WorkoutSession(
          id: '9',
          userId: '',
          date: DateTime(2026, 1, 1),
          exerciseIds: ['1'],
          durationMin: 10,
          notes: '',
        );
        // POST с JSON и ошибочным 200 — Err, а не Ok.
        var (api, _) = _api((_) => _json(_sessionJson(1), 200));
        expect(
          _err(await HttpWorkoutRepository(api).create(draft)),
          contains('непонятный ответ'),
        );
        // Чтение и PUT с 201 — тоже не контракт.
        (api, _) = _api((_) => _json(_sessionJson(1), 201));
        final repository = HttpWorkoutRepository(api);
        expect(_err(await repository.fetchById('1')), contains('непонятный'));
        expect(_err(await repository.update(draft)), contains('непонятный'));
        expect(_err(await repository.fetchAll()), contains('непонятный'));
        // DELETE: 200 с «{}» — Err; 204 — Ok.
        (api, _) = _api((_) => _json(<String, Object?>{}, 200));
        expect(_err(await HttpWorkoutRepository(api).delete('9')), isNotEmpty);
        (api, _) = _api((_) => http.Response('', 204));
        expect(await HttpWorkoutRepository(api).delete('9'), isA<Ok<void>>());
      },
    );

    test('несуществующая календарная дата — Err, не сдвиг на март', () async {
      for (final date in ['2026-02-31', '2026-13-01', '2026-04-31']) {
        final (api, _) = _api((_) => _json(_sessionJson(1, date: date)));
        expect(
          _err(await HttpWorkoutRepository(api).fetchById('1')),
          contains('непонятный ответ'),
          reason: date,
        );
      }
      // Високосный день остаётся валидным.
      final (api, _) = _api((_) => _json(_sessionJson(1, date: '2028-02-29')));
      expect(
        _ok(await HttpWorkoutRepository(api).fetchById('1')).date,
        DateTime(2028, 2, 29),
      );
    });
  });

  group('статусы входа и справочников', () {
    test('login 200 и register 201; другой 2xx — Err', () async {
      final ok = {'token': 'jwt-1'};
      var (api, _) = _api((_) => _json(ok, 200));
      expect(
        _ok(await HttpAuthRepository(api).login(email: 'a@b.c', password: 'p')),
        'jwt-1',
      );
      (api, _) = _api((_) => _json(ok, 201));
      expect(
        _ok(
          await HttpAuthRepository(api)
              .register(name: 'n', email: 'a@b.c', password: 'p'),
        ),
        'jwt-1',
      );
      // Перепутанные статусы не принимаются.
      (api, _) = _api((_) => _json(ok, 201));
      expect(
        _err(
          await HttpAuthRepository(api).login(email: 'a@b.c', password: 'p'),
        ),
        contains('непонятный ответ'),
      );
      (api, _) = _api((_) => _json(ok, 200));
      expect(
        _err(
          await HttpAuthRepository(api)
              .register(name: 'n', email: 'a@b.c', password: 'p'),
        ),
        contains('непонятный ответ'),
      );
    });

    test('каталог и профиль принимают только 200', () async {
      final page = {
        'items': [_exerciseJson(1)],
        'page': 1,
        'limit': 100,
        'total': 1,
      };
      final me = {'id': 7, 'name': 'Имя', 'email': 'a@b.c'};
      var (api, _) = _api((_) => _json(page, 201));
      expect(_err(await HttpExerciseRepository(api).fetchAll()), isNotEmpty);
      expect(
        _err(await HttpExerciseRepository(api).fetchById('1')),
        isNotEmpty,
      );
      (api, _) = _api((_) => _json(me, 201));
      expect(_err(await HttpProfileRepository(api).fetchProfile()), isNotEmpty);
      (api, _) = _api((_) => _json(me, 200));
      expect(_ok(await HttpProfileRepository(api).fetchProfile()).id, '7');
    });
  });

  group('HttpExerciseRepository', () {
    test('каталог, одно упражнение и техника из того же ответа', () async {
      final (api, requests) = _api(
        (request) => request.url.path == '/exercises'
            ? _json({
                'items': [_exerciseJson(1), _exerciseJson(2)],
                'page': 1,
                'limit': 100,
                'total': 2,
              })
            : _json(_exerciseJson(2)),
      );
      final repository = HttpExerciseRepository(api);

      final all = _ok(await repository.fetchAll());
      expect([for (final e in all) e.id], ['1', '2']);
      expect(all.first.muscleGroup, 'Ноги');
      expect(all.first.imageUrl, '/media/1.jpg');
      expect(_ok(await repository.fetchById('2')).name, 'Упражнение 2');
      expect(_ok(await repository.fetchTechnique('2')), ['Шаг 1', 'Шаг 2']);
      expect(requests.last.url.path, '/exercises/2');
    });

    test('неизвестный id — «Упражнение не существует»', () async {
      final (api, _) = _api((_) => _error(404, 'NOT_FOUND'));
      final repository = HttpExerciseRepository(api);
      expect(
        _err(await repository.fetchById('99')),
        'Упражнение не существует',
      );
      expect(
        _err(await repository.fetchTechnique('99')),
        'Упражнение не существует',
      );
    });
  });

  group('HttpProfileRepository', () {
    test('GET /me: имя и e-mail, остальное не выдумывается', () async {
      final (api, requests) = _api(
        (_) => _json({'id': 7, 'email': 'anna@example.com', 'name': 'Анна'}),
      );
      final profile = _ok(await HttpProfileRepository(api).fetchProfile());
      expect(requests.single.url.path, '/me');
      expect(profile.id, '7');
      expect(profile.fullName, 'Анна');
      expect(profile.email, 'anna@example.com');
      expect(profile.age, isNull);
      expect(profile.goal, isNull);
      expect(profile.weeklyTarget, isNull);
    });
  });
}
