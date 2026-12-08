import 'api/api_client.dart';
import 'api/api_errors.dart';
import 'api/json_read.dart';
import 'profile_repository.dart';
import 'result.dart';
import 'user_profile.dart';

/// Профиль текущего пользователя — GET /me шаблона: id, имя и e-mail.
class HttpProfileRepository implements ProfileRepository {
  HttpProfileRepository(this._api);

  final ApiClient _api;

  @override
  Future<Result<UserProfile>> fetchProfile() async {
    switch (await _api.get('/me')) {
      case final ApiFailure failure:
        return Err(describeFailure(failure));
      case ApiSuccess(:final body):
        try {
          final json = readObject(body);
          // Остальные поля UserProfile сервер не хранит — они остаются null.
          return Ok(
            UserProfile(
              id: '${readInt(json, 'id')}',
              fullName: readString(json, 'name'),
              email: readString(json, 'email'),
            ),
          );
        } on FormatException {
          return const Err(
            'Сервер прислал непонятный ответ. Повторите попытку позже',
          );
        }
    }
  }
}
