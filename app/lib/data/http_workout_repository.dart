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

  /// Наибольшая страница, которую разрешает сервер.
  static const _pageLimit = 100;

  /// Размер страницы сервера по умолчанию.
  static const defaultPageSize = 20;

  @override
  Future<Result<List<WorkoutSession>>> fetchAll({
    int? page,
    int? limit,
    String? search,
  }) async {
    final term = search?.trim() ?? '';
    if (page != null) {
      // Одна страница для списка дневника: её размер выбирает экран.
      final result = await _page(page, limit ?? defaultPageSize, term);
      return switch (result) {
        Ok(:final value) => Ok(value.$1),
        Err(:final msg) => Err(msg),
      };
    }
    // Весь дневник: статистика, badge и профиль считают по всем
    // тренировкам, поэтому собираем все страницы сервера.
    final all = <WorkoutSession>[];
    for (var next = 1; ; next++) {
      switch (await _page(next, _pageLimit, term)) {
        case Err(:final msg):
          return Err(msg);
        case Ok(value: (final items, final total)):
          all.addAll(items);
          if (items.isEmpty || all.length >= total) return Ok(all);
      }
    }
  }

  /// Одна страница: тренировки и `total` всех совпадений на сервере.
  Future<Result<(List<WorkoutSession>, int)>> _page(
    int page,
    int limit,
    String search,
  ) async {
    final response = await _api.get(
      '/workout-sessions',
      query: {
        'page': '$page',
        'limit': '$limit',
        if (search.isNotEmpty) 'search': search,
      },
    );
    switch (response) {
      case final ApiFailure failure:
        return Err(describeFailure(failure, notFound: _notFound));
      case ApiSuccess(:final body):
        try {
          final json = readObject(body);
          final items = [
            for (final item in readList(json, 'items'))
              sessionFromJson(readObject(item)),
          ];
          return Ok((items, readInt(json, 'total')));
        } on FormatException {
          return const Err(_invalid);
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
      // Только 204 без тела (статус сверяет ApiClient): 200 с «{}» — не успех.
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
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime(year, month, day);
  // DateTime молча нормализует 2026-02-31 в 3 марта: такого дня нет, и
  // ответ с ним — ошибка, а не другая дата.
  if (date.year != year || date.month != month || date.day != day) {
    throw FormatException('date: $value');
  }
  return date;
}
