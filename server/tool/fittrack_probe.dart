// Собственная HTTP-проверка endpoints FitTrack (тема T2) на запущенном
// сервере. Это НЕ официальный conformance курса: тот проверяет базовый
// контракт шаблона, а этот скрипт — только добавленные сущности темы.
//
// Ручной запуск (сервер уже работает):
//   dart run tool/fittrack_probe.dart http://127.0.0.1:8080
// Автоматически его вызывает test/fittrack_http_test.dart на отдельном
// процессе сервера.
//
// Каждый запуск регистрирует новых пользователей со случайными e-mail и
// паролями. Токены и пароли не печатаются: в выводе только проверка и
// вердикт. Exit 0 — все проверки PASS, иначе exit 1.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

Future<void> main(List<String> args) async {
  final probe = FitTrackProbe(
      Uri.parse(args.isEmpty ? 'http://127.0.0.1:8080' : args[0]));
  final failed = await probe.runAll();
  exit(failed == 0 ? 0 : 1);
}

/// Ответ сервера: статус и сырое тело.
class ProbeReply {
  ProbeReply(this.status, this.body);
  final int status;
  final String body;

  Object? get json => body.isEmpty ? null : jsonDecode(body);
  Map<String, dynamic> get map => json as Map<String, dynamic>;
  List<dynamic> get items =>
      status == 200 ? map['items'] as List<dynamic> : const [];
  String? get errorCode {
    final decoded = json;
    if (decoded is Map && decoded['error'] is Map) {
      return decoded['error']['code'] as String?;
    }
    return null;
  }
}

class FitTrackProbe {
  FitTrackProbe(this.base, {void Function(String line)? log})
      : _log = log ?? stdout.writeln;

  final Uri base;
  final void Function(String line) _log;
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final _random = Random.secure();

  var passed = 0;
  var failed = 0;

  /// Все разделы по очереди. Возвращает число FAIL.
  Future<int> runAll() async {
    try {
      await probeBaseContract();
      await probeExercises();
      await probeWorkoutSessions();
    } on SocketException catch (e) {
      check('сервер доступен', false, e.osError?.message ?? '$e');
    } finally {
      _client.close(force: true);
    }
    _log('ИТОГ: PASS $passed, FAIL $failed');
    return failed;
  }

  Future<ProbeReply> call(
    String method,
    String path, {
    String? token,
    Object? body,
    String? rawBody,
  }) async {
    final request = await _client.openUrl(method, base.resolve(path));
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    final payload = rawBody ?? (body == null ? null : jsonEncode(body));
    if (payload != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(payload));
    }
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    return ProbeReply(response.statusCode, text);
  }

  void check(String name, bool ok, [String detail = '']) {
    if (ok) {
      passed++;
      _log('PASS  $name');
    } else {
      failed++;
      _log('FAIL  $name${detail.isEmpty ? '' : ' — $detail'}');
    }
  }

  String _randomText(int length) =>
      List.generate(length, (_) => _random.nextInt(36).toRadixString(36))
          .join();

  /// Регистрирует пользователя и возвращает только токен: пароль живёт
  /// в этой функции и никуда не выводится.
  Future<String> register(String label) async {
    final reply = await call('POST', '/auth/register', body: {
      'email': 'probe-$label-${_randomText(10)}@example.com',
      'password': _randomText(16),
      'name': 'Проверка $label',
    });
    check('POST /auth/register ($label) -> 201', reply.status == 201,
        'status ${reply.status}');
    return reply.map['token'] as String;
  }

  /// Регрессия: расширение не сломало базовые маршруты шаблона. Это
  /// выборочная проверка, а не замена официального conformance.
  Future<void> probeBaseContract() async {
    final health = await call('GET', '/health');
    check('GET /health -> 200 {"status":"ok"}',
        health.status == 200 && health.map['status'] == 'ok');

    final email = 'probe-base-${_randomText(10)}@example.com';
    final password = _randomText(16);
    final reg = await call('POST', '/auth/register',
        body: {'email': email, 'password': password, 'name': 'База'});
    check(
        'POST /auth/register -> 201 {token, user{id,email,name}}',
        reg.status == 201 &&
            reg.map['token'] is String &&
            reg.map['user']['id'] is int &&
            reg.map['user']['email'] == email &&
            reg.map['user']['name'] == 'База');
    final dup = await call('POST', '/auth/register',
        body: {'email': email, 'password': password, 'name': 'База'});
    check('повторный e-mail -> 409 EMAIL_TAKEN',
        dup.status == 409 && dup.errorCode == 'EMAIL_TAKEN');
    final noName = await call('POST', '/auth/register',
        body: {'email': 'x-${_randomText(8)}@example.com', 'password': 'p'});
    check('регистрация без name -> 400 VALIDATION_ERROR',
        noName.status == 400 && noName.errorCode == 'VALIDATION_ERROR');
    final wrong = await call('POST', '/auth/login',
        body: {'email': email, 'password': '$password-wrong'});
    check('неверный пароль -> 401 UNAUTHORIZED',
        wrong.status == 401 && wrong.errorCode == 'UNAUTHORIZED');
    final login = await call('POST', '/auth/login',
        body: {'email': email, 'password': password});
    check('POST /auth/login -> 200 с токеном',
        login.status == 200 && login.map['token'] is String);
    final token = login.map['token'] as String;

    final me = await call('GET', '/me', token: token);
    check(
        'GET /me -> 200 {id:int, email, name}',
        me.status == 200 &&
            me.map['id'] == reg.map['user']['id'] &&
            me.map['email'] == email &&
            me.map['name'] == 'База');
    final meNoToken = await call('GET', '/me');
    check('GET /me без Bearer -> 401', meNoToken.status == 401);

    final note = await call('POST', '/notes',
        token: token, body: {'title': 'Заметка', 'content': 'Текст'});
    check('POST /notes -> 201', note.status == 201);
    final notes = await call(
        'GET', '/notes?search=${Uri.encodeQueryComponent('Замет')}',
        token: token);
    check('GET /notes?search=Замет -> 1 заметка',
        notes.status == 200 && notes.map['total'] == 1);
    final noteDeleted =
        await call('DELETE', '/notes/${note.map['id']}', token: token);
    check('DELETE /notes/{id} -> 204 без тела',
        noteDeleted.status == 204 && noteDeleted.body.isEmpty);
  }

  Future<void> probeExercises() async {
    final noToken = await call('GET', '/exercises');
    check('GET /exercises без Bearer -> 401 UNAUTHORIZED',
        noToken.status == 401 && noToken.errorCode == 'UNAUTHORIZED');

    final token = await register('catalog');

    final list = await call('GET', '/exercises', token: token);
    check(
        'GET /exercises -> 200 {items,page,limit,total}',
        list.status == 200 &&
            list.map['page'] == 1 &&
            list.map['limit'] == 20 &&
            list.map['total'] is int);
    check('каталог наполнен seed-ом (>= 10 упражнений)',
        list.status == 200 && (list.map['total'] as int) >= 10);
    final first =
        list.items.isEmpty ? null : list.items.first as Map<String, dynamic>;
    check(
        'упражнение: id int, поля T2 и непустая technique',
        first != null &&
            first['id'] is int &&
            first['name'] is String &&
            first['muscleGroup'] is String &&
            first['description'] is String &&
            first['imageUrl'] is String &&
            (first['technique'] as List).isNotEmpty);

    final search = await call(
        'GET', '/exercises?search=${Uri.encodeQueryComponent('жим')}',
        token: token);
    check(
        'GET /exercises?search=жим: кириллица без учёта регистра (>= 3)',
        search.items.length >= 3 &&
            search.items.every((e) =>
                '${e['name']} ${e['muscleGroup']} ${e['description']}'
                    .toLowerCase()
                    .contains('жим')));

    final page2 = await call('GET', '/exercises?page=2&limit=2', token: token);
    check(
        'GET /exercises?page=2&limit=2 -> 2 элемента, page 2',
        page2.status == 200 &&
            page2.map['page'] == 2 &&
            page2.map['limit'] == 2 &&
            page2.items.length == 2 &&
            page2.items.first['id'] != first?['id']);

    if (first != null) {
      final one = await call('GET', '/exercises/${first['id']}', token: token);
      check('GET /exercises/{id} -> 200 тот же id',
          one.status == 200 && one.map['id'] == first['id']);
    }
    for (final id in ['999999', 'abc']) {
      final missing = await call('GET', '/exercises/$id', token: token);
      check('GET /exercises/$id -> 404 NOT_FOUND',
          missing.status == 404 && missing.errorCode == 'NOT_FOUND');
    }

    final invalidBodies = <String, Object?>{
      'пустой объект': <String, Object?>{},
      'без muscleGroup': {'name': 'Тест'},
      'пустое name': {'name': '  ', 'muscleGroup': 'Ноги'},
      'technique с пустым шагом': {
        'name': 'Тест',
        'muscleGroup': 'Ноги',
        'technique': [''],
      },
      'description не строка': {
        'name': 'Тест',
        'muscleGroup': 'Ноги',
        'description': 5,
      },
    };
    for (final entry in invalidBodies.entries) {
      final reply =
          await call('POST', '/exercises', token: token, body: entry.value);
      check('POST /exercises (${entry.key}) -> 400 VALIDATION_ERROR',
          reply.status == 400 && reply.errorCode == 'VALIDATION_ERROR');
    }
    final notJson =
        await call('POST', '/exercises', token: token, rawBody: 'не json');
    check('POST /exercises (не JSON) -> 400 VALIDATION_ERROR',
        notJson.status == 400 && notJson.errorCode == 'VALIDATION_ERROR');

    final created = await call('POST', '/exercises', token: token, body: {
      'id': 777777, // клиентский id сервер обязан проигнорировать
      'name': '  Выпады с гантелями ',
      'muscleGroup': 'Ноги',
      'technique': ['Шаг вперёд', 'Вернуться'],
    });
    final createdId = created.status == 201 ? created.map['id'] : null;
    check(
        'POST /exercises -> 201, id выдал сервер, поля обрезаны',
        createdId is int &&
            createdId != 777777 &&
            created.map['name'] == 'Выпады с гантелями' &&
            created.map['description'] == '');

    final updated =
        await call('PUT', '/exercises/$createdId', token: token, body: {
      'name': 'Выпады назад',
      'muscleGroup': 'Ноги',
      'description': 'Обновлено',
    });
    check(
        'PUT /exercises/{id} -> 200 обновлённое упражнение',
        updated.status == 200 &&
            updated.map['id'] == createdId &&
            updated.map['name'] == 'Выпады назад' &&
            (updated.map['technique'] as List).isEmpty);
    final badPut = await call('PUT', '/exercises/$createdId',
        token: token, body: {'name': 'Без группы'});
    check('PUT /exercises/{id} без muscleGroup -> 400',
        badPut.status == 400 && badPut.errorCode == 'VALIDATION_ERROR');
    final missingPut = await call('PUT', '/exercises/999999',
        token: token, body: {'name': 'X', 'muscleGroup': 'Y'});
    check('PUT /exercises/999999 -> 404', missingPut.status == 404);

    final deleted = await call('DELETE', '/exercises/$createdId', token: token);
    check('DELETE /exercises/{id} -> 204 без тела',
        deleted.status == 204 && deleted.body.isEmpty);
    final gone = await call('GET', '/exercises/$createdId', token: token);
    check('GET удалённого упражнения -> 404', gone.status == 404);
    final again = await call('DELETE', '/exercises/$createdId', token: token);
    check('повторный DELETE -> 404', again.status == 404);
  }

  Future<void> probeWorkoutSessions() async {
    final noToken = await call('GET', '/workout-sessions');
    check('GET /workout-sessions без Bearer -> 401 UNAUTHORIZED',
        noToken.status == 401 && noToken.errorCode == 'UNAUTHORIZED');

    final alice = await register('alice');
    final bob = await register('bob');
    final me = await call('GET', '/me', token: alice);
    final aliceId = me.status == 200 ? me.map['id'] : null;

    final empty = await call('GET', '/workout-sessions', token: alice);
    check('новый пользователь: пустой дневник {items: [], total: 0}',
        empty.status == 200 && empty.items.isEmpty && empty.map['total'] == 0);

    final catalog = await call('GET', '/exercises?limit=100', token: alice);
    final byName = {
      for (final e in catalog.items) e['name'] as String: e['id'] as int,
    };
    final squat = byName['Приседания со штангой на спине']!;
    final pullUps = byName['Подтягивания широким хватом']!;
    final bench = byName['Жим штанги лёжа']!;

    Map<String, Object?> valid([Map<String, Object?> patch = const {}]) => {
          'date': '2026-10-17',
          'durationMin': 50,
          'exerciseIds': [pullUps, squat],
          'notes': 'Проверка',
          ...patch,
        };

    final invalid = <String, Map<String, Object?>>{
      'несуществующий день 2026-02-30': valid({'date': '2026-02-30'}),
      'дата в формате формы 17.10.2026': valid({'date': '17.10.2026'}),
      'без даты': valid({'date': null}),
      'durationMin = 0': valid({'durationMin': 0}),
      'durationMin < 0': valid({'durationMin': -5}),
      'durationMin дробное': valid({'durationMin': 45.5}),
      'durationMin строкой': valid({'durationMin': '45'}),
      'пустой exerciseIds': valid({'exerciseIds': <int>[]}),
      'неизвестное упражнение': valid({
        'exerciseIds': [999999]
      }),
      'id упражнения строкой': valid({
        'exerciseIds': ['$squat']
      }),
      'повтор упражнения': valid({
        'exerciseIds': [squat, squat]
      }),
      'notes не строка': valid({'notes': 5}),
    };
    for (final entry in invalid.entries) {
      final reply = await call('POST', '/workout-sessions',
          token: alice, body: entry.value);
      check('POST /workout-sessions (${entry.key}) -> 400 VALIDATION_ERROR',
          reply.status == 400 && reply.errorCode == 'VALIDATION_ERROR');
    }

    final created = await call('POST', '/workout-sessions',
        token: alice,
        body: valid({
          'id': 777777,
          'userId': 999999,
          'notes': '  Подтягивания 4×8  ',
        }));
    final sessionId = created.status == 201 ? created.map['id'] : null;
    check(
        'POST /workout-sessions -> 201: id и userId от сервера, порядок '
        'упражнений сохранён, заметка обрезана',
        sessionId is int &&
            sessionId != 777777 &&
            created.map['userId'] == aliceId &&
            created.map['date'] == '2026-10-17' &&
            created.map['durationMin'] == 50 &&
            '${created.map['exerciseIds']}' == '[$pullUps, $squat]' &&
            created.map['notes'] == 'Подтягивания 4×8');
    final noNotes = await call('POST', '/workout-sessions',
        token: alice, body: valid()..remove('notes'));
    check('POST без notes -> 201, notes пустая',
        noNotes.status == 201 && noNotes.map['notes'] == '');

    final one = await call('GET', '/workout-sessions/$sessionId', token: alice);
    check('GET /workout-sessions/{id} владельцем -> 200',
        one.status == 200 && one.map['id'] == sessionId);

    for (final (method, body) in [
      ('GET', null),
      ('PUT', valid()),
      ('DELETE', null),
    ]) {
      final reply = await call(method, '/workout-sessions/$sessionId',
          token: bob, body: body);
      check('$method чужой тренировки -> 404 NOT_FOUND',
          reply.status == 404 && reply.errorCode == 'NOT_FOUND');
    }
    final bobList = await call('GET', '/workout-sessions', token: bob);
    check('дневник другого пользователя не видит чужие тренировки',
        bobList.status == 200 && bobList.map['total'] == 0);

    final updated = await call('PUT', '/workout-sessions/$sessionId',
        token: alice,
        body: valid({
          'date': '2026-10-18',
          'durationMin': 65,
          'exerciseIds': [bench],
          'notes': 'Жим 4×6',
        }));
    check(
        'PUT /workout-sessions/{id} -> 200, все поля заменены',
        updated.status == 200 &&
            updated.map['id'] == sessionId &&
            updated.map['date'] == '2026-10-18' &&
            updated.map['durationMin'] == 65 &&
            '${updated.map['exerciseIds']}' == '[$bench]' &&
            updated.map['notes'] == 'Жим 4×6');
    final badPut = await call('PUT', '/workout-sessions/$sessionId',
        token: alice, body: valid({'durationMin': 0}));
    check('PUT с durationMin = 0 -> 400',
        badPut.status == 400 && badPut.errorCode == 'VALIDATION_ERROR');
    final missingPut = await call('PUT', '/workout-sessions/999999',
        token: alice, body: valid());
    check('PUT /workout-sessions/999999 -> 404', missingPut.status == 404);

    final inUse = await call('DELETE', '/exercises/$bench', token: alice);
    check('DELETE упражнения из тренировки -> 409 EXERCISE_IN_USE',
        inUse.status == 409 && inUse.errorCode == 'EXERCISE_IN_USE');
    final stillThere = await call('GET', '/exercises/$bench', token: alice);
    check('после 409 упражнение осталось в каталоге', stillThere.status == 200);

    // 21 тренировка сверх двух: страниц больше одной; каждая третья —
    // со словом «Тяжело» в заметке для серверного поиска.
    for (var i = 1; i <= 21; i++) {
      await call('POST', '/workout-sessions',
          token: alice,
          body: valid({
            'date': '2026-09-${i.toString().padLeft(2, '0')}',
            'exerciseIds': [i.isEven ? pullUps : squat],
            'notes': i % 3 == 0 ? 'Тяжело, подход $i' : 'Подход $i',
          }));
    }
    final page1 = await call('GET', '/workout-sessions', token: alice);
    final page2 =
        await call('GET', '/workout-sessions?page=2&limit=20', token: alice);
    final ids = [
      for (final s in [...page1.items, ...page2.items]) s['id'],
    ];
    final dates = [
      for (final s in [...page1.items, ...page2.items]) s['date'] as String,
    ];
    final sorted = [...dates]..sort((a, b) => b.compareTo(a));
    check(
        'пагинация: 20 + 3 из total 23, без повторов, сначала новые',
        page1.map['total'] == 23 &&
            page1.items.length == 20 &&
            page2.items.length == 3 &&
            ids.toSet().length == 23 &&
            '$dates' == '$sorted');

    final byNotes = await call(
        'GET', '/workout-sessions?search=${Uri.encodeQueryComponent('тяжело')}',
        token: alice);
    check(
        'search=тяжело: заметки без учёта регистра (7 тренировок)',
        byNotes.map['total'] == 7 &&
            byNotes.items.every((s) =>
                (s['notes'] as String).toLowerCase().contains('тяжело')));
    final byExercise = await call('GET',
        '/workout-sessions?search=${Uri.encodeQueryComponent('ПОДТЯГИВАНИЯ')}',
        token: alice);
    check(
        'search=ПОДТЯГИВАНИЯ: по названию упражнения (10 + 1 тренировок)',
        byExercise.map['total'] == 11 &&
            byExercise.items
                .every((s) => (s['exerciseIds'] as List).contains(pullUps)));
    final searchPage = await call(
        'GET',
        '/workout-sessions?search=${Uri.encodeQueryComponent('подход')}'
            '&page=2&limit=5',
        token: alice);
    check('search + page=2&limit=5 -> 5 из 21',
        searchPage.map['total'] == 21 && searchPage.items.length == 5);
    final nothing = await call(
        'GET', '/workout-sessions?search=${Uri.encodeQueryComponent('йога')}',
        token: alice);
    check(
        'search без совпадений -> 200, пустой items',
        nothing.status == 200 &&
            nothing.items.isEmpty &&
            nothing.map['total'] == 0);

    final deleted =
        await call('DELETE', '/workout-sessions/$sessionId', token: alice);
    check('DELETE /workout-sessions/{id} -> 204 без тела',
        deleted.status == 204 && deleted.body.isEmpty);
    final gone =
        await call('GET', '/workout-sessions/$sessionId', token: alice);
    check('GET удалённой тренировки -> 404', gone.status == 404);
  }
}
