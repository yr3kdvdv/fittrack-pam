import 'package:flutter/foundation.dart';

import '../data/api/api_client.dart';
import '../data/result.dart';
import 'auth_repository.dart';
import 'token_store.dart';

/// Текущая сессия: есть ли JWT и какой. Её слушают роутер (защита
/// маршрутов) и корень композиции (новые модели на каждую сессию).
/// ApiClient берёт отсюда токен и сообщает о 401.
class AuthSession extends ChangeNotifier implements ApiCredentials {
  /// [token] — JWT, уже прочитанный из [store] при старте (см. main), или
  /// null, если сохранённой сессии нет.
  ///
  /// `this._store` в именованном параметре: снаружи он называется `store:`,
  /// а поле остаётся приватным.
  AuthSession({required this._store, required this._repository, this._token});

  final TokenStore _store;
  final AuthRepository _repository;

  String? _token;

  /// Пояснение для экрана входа, почему пользователь снова на нём.
  String? _notice;

  @override
  String? get token => _token;

  bool get isSignedIn => _token != null;

  String? get notice => _notice;

  /// null — вход выполнен; иначе готовое русское сообщение.
  Future<String?> login({required String email, required String password}) =>
      _signIn(_repository.login(email: email, password: password));

  Future<String?> register({
    required String name,
    required String email,
    required String password,
  }) => _signIn(
    _repository.register(name: name, email: email, password: password),
  );

  Future<String?> _signIn(Future<Result<String>> request) async {
    switch (await request) {
      case Ok(:final value):
        // Сначала на диск, потом в память: если приложение закроется
        // между шагами, следующий запуск всё равно найдёт токен.
        await _store.write(value);
        _token = value;
        _notice = null;
        notifyListeners();
        return null;
      case Err(:final msg):
        return msg;
    }
  }

  Future<void> logout() async {
    // Сначала стираем с диска: выход переживает немедленное закрытие.
    await _store.clear();
    _token = null;
    _notice = null;
    notifyListeners();
  }

  /// 401 на защищённый запрос. Поздний ответ на запрос со СТАРЫМ токеном
  /// (после выхода и нового входа) новую сессию не сбрасывает.
  @override
  Future<void> unauthorized(String rejectedToken) async {
    if (rejectedToken != _token) return;
    _token = null;
    _notice = 'Сессия истекла или недействительна. Войдите снова';
    notifyListeners();
    await _store.clear();
  }

  /// Экран входа показал пояснение и больше его не держит.
  void clearNotice() {
    if (_notice == null) return;
    _notice = null;
    notifyListeners();
  }
}
