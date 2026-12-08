import 'dart:async';
import 'dart:convert';

import 'package:fittrack/data/api/api_client.dart';
import 'package:fittrack/data/api/api_errors.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Запоминает, о каком токене сообщили 401.
class _Credentials implements ApiCredentials {
  _Credentials(this.token);

  @override
  String? token;

  final rejected = <String>[];

  @override
  Future<void> unauthorized(String rejectedToken) async {
    rejected.add(rejectedToken);
  }
}

http.Response _json(Object body, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json'},
);

ApiClient _client(
  MockClientHandler handler, {
  _Credentials? credentials,
  Duration timeout = const Duration(seconds: 10),
}) => ApiClient(
  baseUrl: 'http://server.test:8080',
  httpClient: MockClient(handler),
  timeout: timeout,
)..credentials = credentials ?? _Credentials('jwt-1');

void main() {
  test('Bearer, JSON-тело в UTF-8, адрес и query', () async {
    late http.Request seen;
    final api = _client((request) async {
      seen = request;
      return _json({'ok': true}, 200);
    });

    await api.send(
      'POST',
      '/workout-sessions',
      query: {'search': 'жим'},
      body: {'notes': 'Жим 4×6'},
    );

    expect(seen.url.toString(), startsWith('http://server.test:8080/'));
    expect(seen.url.path, '/workout-sessions');
    expect(seen.url.queryParameters, {'search': 'жим'});
    expect(seen.headers['Authorization'], 'Bearer jwt-1');
    expect(jsonDecode(utf8.decode(seen.bodyBytes)), {'notes': 'Жим 4×6'});
  });

  test('кириллица ответа читается как UTF-8, даже без charset', () async {
    final api = _client((_) async => _json({'name': 'Жим лёжа'}, 200));
    final response = await api.get('/exercises/1');
    expect(response, isA<ApiSuccess>());
    expect(((response as ApiSuccess).body as Map)['name'], 'Жим лёжа');
  });

  test('204 — успех без тела, ничего не декодируется', () async {
    final api = _client((_) async => http.Response('', 204));
    final response = await api.delete('/workout-sessions/5');
    expect(response, isA<ApiSuccess>());
    expect((response as ApiSuccess).body, isNull);
  });

  group('три ветки отказа', () {
    test('нет соединения — network', () async {
      final api = _client(
        (_) async => throw http.ClientException('Connection refused'),
      );
      final response = await api.get('/exercises');
      expect((response as ApiFailure).kind, ApiFailureKind.network);
      expect(describeFailure(response), startsWith('Нет связи с сервером'));
    });

    test('нет ответа дольше тайм-аута — timeout', () async {
      final never = Completer<http.Response>();
      final api = _client(
        (_) => never.future,
        timeout: const Duration(milliseconds: 10),
      );
      final response = await api.get('/exercises');
      expect((response as ApiFailure).kind, ApiFailureKind.timeout);
      expect(describeFailure(response), contains('не ответил'));
    });

    test('2xx с не-JSON телом — invalidBody', () async {
      final api = _client((_) async => http.Response('<html>', 200));
      final response = await api.get('/exercises');
      expect((response as ApiFailure).kind, ApiFailureKind.invalidBody);
      expect(describeFailure(response), contains('непонятный ответ'));
    });

    test('статус с конвертом ошибки — код из конверта', () async {
      final api = _client(
        (_) async => _json({
          'error': {
            'code': 'NOT_FOUND',
            'message': 'Workout session not found',
          },
        }, 404),
      );
      final response = await api.get('/workout-sessions/9');
      final failure = response as ApiFailure;
      expect(failure.kind, ApiFailureKind.status);
      expect(failure.statusCode, 404);
      expect(failure.code, 'NOT_FOUND');
      // Английский текст сервера наружу не попадает.
      final text = describeFailure(
        failure,
        notFound: 'Тренировка не существует',
      );
      expect(text, 'Тренировка не существует');
      expect(text, isNot(contains('not found')));
    });

    test('статус с не-JSON телом — код неизвестен, текст по статусу', () async {
      final api = _client((_) async => http.Response('Bad gateway', 502));
      final failure = await api.get('/exercises') as ApiFailure;
      expect(failure.code, isNull);
      expect(
        describeFailure(failure),
        'Ошибка сервера (502). Повторите попытку позже',
      );
    });
  });

  test('переводы известных кодов и неизвестного статуса', () {
    String text(int status, [String? code]) =>
        describeFailure(ApiFailure.status(status, code));
    expect(text(400, 'VALIDATION_ERROR'), contains('не принял данные'));
    expect(text(401, 'UNAUTHORIZED'), 'Сессия истекла. Войдите снова');
    expect(text(409, 'EMAIL_TAKEN'), contains('уже зарегистрирован'));
    expect(
      text(409, 'EXERCISE_IN_USE'),
      contains('используется в тренировках'),
    );
    expect(text(418), 'Неожиданный ответ сервера (418)');
  });

  test(
    '401 на защищённый запрос сообщает сессии именно отправленный токен',
    () async {
      final credentials = _Credentials('jwt-old');
      final api = _client((_) async {
        // Пока запрос летел, пользователь вошёл заново.
        credentials.token = 'jwt-new';
        return _json({
          'error': {'code': 'UNAUTHORIZED', 'message': 'x'},
        }, 401);
      }, credentials: credentials);

      await api.get('/me');
      expect(credentials.rejected, ['jwt-old']);
    },
  );

  test('401 входа (authorized: false) не трогает сессию', () async {
    final credentials = _Credentials('jwt-1');
    final api = _client(
      (_) async => _json({
        'error': {'code': 'UNAUTHORIZED', 'message': 'x'},
      }, 401),
      credentials: credentials,
    );
    final response = await api.post('/auth/login', {
      'email': 'a@b.c',
      'password': 'p',
    }, authorized: false);
    expect((response as ApiFailure).statusCode, 401);
    expect(credentials.rejected, isEmpty);
  });

  test('без токена защищённый запрос не уходит в сеть', () async {
    var sent = 0;
    final api = _client((_) async {
      sent++;
      return _json({}, 200);
    }, credentials: _Credentials(null));
    final response = await api.get('/me');
    expect((response as ApiFailure).statusCode, 401);
    expect(sent, 0);
  });
}
