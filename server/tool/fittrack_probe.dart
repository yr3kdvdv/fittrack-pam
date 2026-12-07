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
      await probeExercises();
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
}
