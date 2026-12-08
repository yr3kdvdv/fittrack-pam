import '../data/api/api_client.dart';
import '../data/api/api_errors.dart';
import '../data/api/json_read.dart';
import '../data/result.dart';

/// Вход и регистрация: оба отдают JWT. Профиль после входа читает
/// ProfileRepository через GET /me.
abstract interface class AuthRepository {
  /// POST /auth/login.
  Future<Result<String>> login({
    required String email,
    required String password,
  });

  /// POST /auth/register: сервер сразу выдаёт токен, отдельный вход не нужен.
  Future<Result<String>> register({
    required String name,
    required String email,
    required String password,
  });
}

class HttpAuthRepository implements AuthRepository {
  HttpAuthRepository(this._api);

  final ApiClient _api;

  @override
  Future<Result<String>> login({
    required String email,
    required String password,
  }) => _auth('/auth/login', {'email': email, 'password': password}, 200);

  @override
  Future<Result<String>> register({
    required String name,
    required String email,
    required String password,
  }) => _auth('/auth/register', {
    'name': name,
    'email': email,
    'password': password,
  }, 201);

  /// [status] — успешный статус маршрута: login 200, register 201.
  Future<Result<String>> _auth(
    String path,
    Map<String, String> body,
    int status,
  ) async {
    // authorized: false — 401 здесь значит «неверный пароль», а не
    // «сессия истекла», и выход из аккаунта не запускает.
    switch (await _api.post(path, body, authorized: false, expect: status)) {
      case ApiSuccess(:final body):
        try {
          final token = readString(readObject(body), 'token');
          if (token.isEmpty) return const Err(_badReply);
          return Ok(token);
        } on FormatException {
          return const Err(_badReply);
        }
      case ApiFailure(statusCode: 401):
        return const Err('Неверный e-mail или пароль');
      case final ApiFailure failure:
        return Err(describeFailure(failure));
    }
  }

  static const _badReply =
      'Сервер прислал непонятный ответ. Повторите попытку позже';
}
