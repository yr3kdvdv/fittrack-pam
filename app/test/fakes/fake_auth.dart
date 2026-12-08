import 'dart:async';

import 'package:fittrack/auth/auth_repository.dart';
import 'package:fittrack/auth/token_store.dart';
import 'package:fittrack/data/api/api_client.dart';
import 'package:fittrack/data/api/api_errors.dart';
import 'package:fittrack/data/result.dart';

/// JWT в памяти вместо shared_preferences.
class InMemoryTokenStore implements TokenStore {
  InMemoryTokenStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String token) async => value = token;

  @override
  Future<void> clear() async => value = null;
}

/// Сервер авторизации в памяти. По умолчанию [acceptAnyLogin]: L3/L4-тесты
/// входят любой парой, прошедшей проверку формы. Для проверки ошибок
/// аккаунты задаются явно.
class FakeAuthRepository implements AuthRepository {
  bool acceptAnyLogin = true;

  /// e-mail → пароль зарегистрированных пользователей.
  final accounts = <String, String>{};

  /// Ответ, если задан, возвращается вместо обычной логики (сеть и т. п.).
  String? forcedError;

  /// Пока не завершён, ответ «в пути»: так видно состояние загрузки.
  Completer<void>? gate;

  int calls = 0;
  var _issued = 0;

  @override
  Future<Result<String>> login({
    required String email,
    required String password,
  }) async {
    calls++;
    await gate?.future;
    if (forcedError case final error?) return Err(error);
    if (accounts[email] == password ||
        (acceptAnyLogin && !accounts.containsKey(email))) {
      return Ok('token-${++_issued}');
    }
    return const Err('Неверный e-mail или пароль');
  }

  @override
  Future<Result<String>> register({
    required String name,
    required String email,
    required String password,
  }) async {
    calls++;
    await gate?.future;
    if (forcedError case final error?) return Err(error);
    if (accounts.containsKey(email)) {
      return Err(describeFailure(const ApiFailure.status(409, 'EMAIL_TAKEN')));
    }
    accounts[email] = password;
    return Ok('token-${++_issued}');
  }
}
