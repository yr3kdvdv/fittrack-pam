import 'api_client.dart';
import 'api_config.dart';

/// Единственный перевод отказов API на русский. Экраны получают готовую
/// фразу через `Err.msg`; английский `message` сервера и технические
/// подробности (адрес, токен, тело) пользователю не показываются.
String describeFailure(
  ApiFailure failure, {
  String notFound = 'Запись не найдена',
}) {
  switch (failure.kind) {
    case ApiFailureKind.network:
      return 'Нет связи с сервером. Проверьте, что он запущен, '
          'и повторите попытку';
    case ApiFailureKind.timeout:
      return 'Сервер не ответил за ${apiTimeout.inSeconds} с. '
          'Повторите попытку';
    case ApiFailureKind.invalidBody:
      return 'Сервер прислал непонятный ответ. Повторите попытку позже';
    case ApiFailureKind.status:
      return _describeStatus(failure.statusCode!, failure.code, notFound);
  }
}

String _describeStatus(int status, String? code, String notFound) {
  // Сначала известный код из контракта: он точнее статуса.
  switch (code) {
    case 'VALIDATION_ERROR':
      return 'Сервер не принял данные. Проверьте поля и повторите';
    case 'UNAUTHORIZED':
      return 'Сессия истекла. Войдите снова';
    case 'NOT_FOUND':
      return notFound;
    case 'EMAIL_TAKEN':
      return 'Этот e-mail уже зарегистрирован. Войдите или укажите другой';
    case 'EXERCISE_IN_USE':
      return 'Упражнение используется в тренировках, удалить его нельзя';
  }
  // Код неизвестен или его нет (не-JSON ответ): судим по статусу.
  return switch (status) {
    400 => 'Сервер не принял данные. Проверьте поля и повторите',
    401 => 'Сессия истекла. Войдите снова',
    403 => 'Нет доступа к этим данным',
    404 => notFound,
    409 => 'Данные изменились на сервере. Обновите и повторите',
    >= 500 => 'Ошибка сервера ($status). Повторите попытку позже',
    _ => 'Неожиданный ответ сервера ($status)',
  };
}
