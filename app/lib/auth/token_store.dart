import 'package:shared_preferences/shared_preferences.dart';

/// Где живёт JWT между запусками. Только токен: пароль, e-mail и данные
/// дневника на устройстве не сохраняются (локальное хранение данных — L6).
abstract interface class TokenStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> clear();
}

class PrefsTokenStore implements TokenStore {
  PrefsTokenStore(this._prefs);

  final SharedPreferences _prefs;

  static const _key = 'auth_token';

  @override
  Future<String?> read() async => _prefs.getString(_key);

  @override
  Future<void> write(String token) async {
    await _prefs.setString(_key, token);
  }

  @override
  Future<void> clear() async {
    await _prefs.remove(_key);
  }
}
