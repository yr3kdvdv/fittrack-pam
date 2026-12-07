import 'api/api_client.dart';
import 'api/api_errors.dart';
import 'api/json_read.dart';
import 'result.dart';
import 'workout_repository.dart';
import 'workout_session.dart';

/// Дневник на сервере: каждый метод интерфейса L4 — один REST-маршрут
/// /workout-sessions. Сервер видит только тренировки владельца JWT.
class HttpWorkoutRepository implements WorkoutRepository {
  HttpWorkoutRepository(this._api);

  final ApiClient _api;

  static const _notFound = 'Тренировка не существует';
  static const _pageLimit = 100;

  @override
  Future<Result<List<WorkoutSession>>> fetchAll() async {
    // Весь дневник: статистика, badge и профиль считают по всем
    // тренировкам, поэтому собираем все страницы сервера.
    final all = <WorkoutSession>[];
    for (var page = 1; ; page++) {
      final response = await _api.get(
        '/workout-sessions',
        query: {'page': '$page', 'limit': '$_pageLimit'},
      );
      switch (response) {
        case ApiFailure():
          return Err(describeFailure(response, notFound: _notFound));
        case ApiSuccess(:final body):
          try {
            final json = readObject(body);
            final items = readList(json, 'items');
            all.addAll(items.map((item) => sessionFromJson(readObject(item))));
            final total = readInt(json, 'total');
            if (items.isEmpty || all.length >= total) return Ok(all);
          } on FormatException {
            return const Err(_invalid);
          }
      }
    }
  }

  @override
  Future<Result<WorkoutSession>> fetchById(String id) async =>
      _session(await _api.get(_path(id)));

  @override
  Future<Result<WorkoutSession>> create(WorkoutSession session) async {
    final body = _body(session);
    if (body == null) return const Err(_unknownExercise);
    // id и userId черновика не отправляются: их выдаёт сервер.
    return _session(await _api.post('/workout-sessions', body));
  }

  @override
  Future<Result<WorkoutSession>> update(WorkoutSession session) async {
    final body = _body(session);
    if (body == null) return const Err(_unknownExercise);
    return _session(await _api.put(_path(session.id), body));
  }

  @override
  Future<Result<void>> delete(String id) async {
    switch (await _api.delete(_path(id))) {
      // 204 без тела: декодировать нечего, успех — это сам статус.
      case ApiSuccess():
        return const Ok(null);
      case final ApiFailure failure:
        return Err(describeFailure(failure, notFound: _notFound));
    }
  }

  static String _path(String id) =>
      '/workout-sessions/${Uri.encodeComponent(id)}';

  /// Ответ с одной тренировкой: три ветки — отказ, успех, непонятное тело.
  static Result<WorkoutSession> _session(ApiResponse response) {
    switch (response) {
      case final ApiFailure failure:
        return Err(describeFailure(failure, notFound: _notFound));
      case ApiSuccess(:final body):
        try {
          return Ok(sessionFromJson(readObject(body)));
        } on FormatException {
          return const Err(_invalid);
        }
    }
  }

  /// Тело POST/PUT. null — в черновике id упражнения, которого сервер
  /// знать не может (не число): запрос не отправляется.
  static Map<String, Object?>? _body(WorkoutSession session) {
    final exerciseIds = <int>[];
    for (final id in session.exerciseIds) {
      final parsed = int.tryParse(id);
      if (parsed == null) return null;
      exerciseIds.add(parsed);
    }
    return {
      'date': formatApiDate(session.date),
      'durationMin': session.durationMin,
      'exerciseIds': exerciseIds,
      'notes': session.notes,
    };
  }

  static const _invalid =
      'Сервер прислал непонятный ответ. Повторите попытку позже';
  static const _unknownExercise =
      'В тренировке есть упражнение, которого нет в каталоге';
}

/// JSON сервера → сущность. id числовые на сервере, строки в приложении.
WorkoutSession sessionFromJson(Map<String, Object?> json) => WorkoutSession(
  id: '${readInt(json, 'id')}',
  userId: '${readInt(json, 'userId')}',
  date: parseApiDate(readString(json, 'date')),
  exerciseIds: [for (final id in readIntList(json, 'exerciseIds')) '$id'],
  durationMin: readInt(json, 'durationMin'),
  notes: readString(json, 'notes'),
);

/// Календарный день без времени и пояса: «2026-10-17». Тренировка
/// привязана к дню, а не к моменту, поэтому UTC здесь не нужен.
String formatApiDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

final _apiDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

DateTime parseApiDate(String value) {
  final match = _apiDate.firstMatch(value);
  if (match == null) throw FormatException('date: $value');
  return DateTime(
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3]!),
  );
}
