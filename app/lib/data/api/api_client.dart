import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_config.dart';

/// Итог одного HTTP-запроса, ещё без перевода в сообщения для экрана.
/// Три ветки отказа разделены, чтобы пользователь видел точную причину:
/// сеть/тайм-аут, HTTP-статус сервера или непонятное тело ответа.
sealed class ApiResponse {
  const ApiResponse();
}

/// 2xx. [body] — уже декодированный JSON; для 204 null: тела нет, и его
/// не пытаются декодировать.
final class ApiSuccess extends ApiResponse {
  const ApiSuccess(this.statusCode, this.body);
  final int statusCode;
  final Object? body;
}

enum ApiFailureKind {
  /// Сервер недоступен: не запущен, неверный адрес, нет сети.
  network,

  /// Ответ не пришёл за [apiTimeout].
  timeout,

  /// Сервер ответил статусом не 2xx.
  status,

  /// 2xx, но тело не JSON или не той формы, что обещает контракт.
  invalidBody,
}

final class ApiFailure extends ApiResponse {
  const ApiFailure._(this.kind, {this.statusCode, this.code});

  const ApiFailure.network() : this._(ApiFailureKind.network);
  const ApiFailure.timeout() : this._(ApiFailureKind.timeout);
  const ApiFailure.invalidBody() : this._(ApiFailureKind.invalidBody);
  const ApiFailure.status(int statusCode, String? code)
    : this._(ApiFailureKind.status, statusCode: statusCode, code: code);

  final ApiFailureKind kind;

  /// Только для [ApiFailureKind.status].
  final int? statusCode;

  /// `error.code` из конверта `{"error": {"code", "message"}}`, если сервер
  /// его прислал. Английский `message` сервера экрану не показывается.
  final String? code;
}

/// Чем клиент узнаёт текущий токен и кому сообщает, что сервер его отверг.
/// Реализует AuthSession; клиент не знает ни про экраны, ни про роутер.
abstract interface class ApiCredentials {
  String? get token;

  /// Сервер ответил 401 на запрос с [rejectedToken]. Сессия сама решает,
  /// касается ли это текущего токена.
  Future<void> unauthorized(String rejectedToken);
}

/// Единственное место, где приложение делает HTTP: адрес, заголовки,
/// Bearer, тайм-аут, разбор ответа. Repositories переводят [ApiResponse]
/// в `Result` своих сущностей.
class ApiClient {
  ApiClient({
    required String baseUrl,
    http.Client? httpClient,
    this.timeout = apiTimeout,
  }) : _baseUrl = Uri.parse(baseUrl),
       _http = httpClient ?? http.Client();

  final Uri _baseUrl;
  final http.Client _http;
  final Duration timeout;

  /// Подключается после создания сессии: сессии самой нужен клиент для
  /// входа, поэтому связь задаётся в корне композиции.
  ApiCredentials? credentials;

  /// [expect] — успешный статус по контракту маршрута: чтение и update 200,
  /// создание 201, удаление 204. Другой 2xx (200 вместо 201 или 204) —
  /// не успех: ответ не тот, что обещает сервер.
  Future<ApiResponse> get(
    String path, {
    Map<String, String>? query,
    int expect = 200,
  }) => send('GET', path, query: query, expect: expect);

  Future<ApiResponse> post(
    String path,
    Object body, {
    bool authorized = true,
    int expect = 201,
  }) => send('POST', path, body: body, authorized: authorized, expect: expect);

  Future<ApiResponse> put(String path, Object body, {int expect = 200}) =>
      send('PUT', path, body: body, expect: expect);

  Future<ApiResponse> delete(String path, {int expect = 204}) =>
      send('DELETE', path, expect: expect);

  /// [authorized] false — для входа и регистрации: токена ещё нет, и 401
  /// там означает неверный пароль, а не истёкшую сессию.
  Future<ApiResponse> send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool authorized = true,
    int? expect,
  }) async {
    // Токен читается в момент запроса и запоминается: если ответ 401
    // придёт после нового входа, сессия узнает, что отвергли старый.
    final token = authorized ? credentials?.token : null;
    if (authorized && token == null) {
      return const ApiFailure.status(401, 'UNAUTHORIZED');
    }

    final request = http.Request(method, _resolve(path, query));
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      return const ApiFailure.timeout();
    } on http.ClientException {
      // IOClient заворачивает SocketException (сервер не запущен, отказ в
      // соединении) в ClientException.
      return const ApiFailure.network();
    }

    final status = response.statusCode;
    if (status >= 200 && status < 300) {
      if (expect != null && status != expect) {
        return const ApiFailure.invalidBody();
      }
      // 204 No Content: тела нет по определению, decode бросил бы ошибку.
      if (status == 204) return ApiSuccess(status, null);
      try {
        // Только bodyBytes + utf8: сервер не пишет charset, и
        // response.body прочитал бы кириллицу как latin1.
        return ApiSuccess(status, jsonDecode(utf8.decode(response.bodyBytes)));
      } on FormatException {
        return const ApiFailure.invalidBody();
      }
    }

    if (status == 401 && token != null) {
      await credentials?.unauthorized(token);
    }
    return ApiFailure.status(status, _errorCode(response.bodyBytes));
  }

  Uri _resolve(String path, Map<String, String>? query) {
    final uri = _baseUrl.resolve(path);
    return query == null || query.isEmpty
        ? uri
        : uri.replace(queryParameters: query);
  }

  /// Код из конверта ошибки или null, если тело не JSON (например, HTML
  /// прокси) или другой формы.
  static String? _errorCode(List<int> bytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map && decoded['error'] is Map) {
        final code = (decoded['error'] as Map)['code'];
        return code is String ? code : null;
      }
      return null;
    } on FormatException {
      return null;
    }
  }
}
