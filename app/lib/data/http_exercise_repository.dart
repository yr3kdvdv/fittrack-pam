import 'api/api_client.dart';
import 'api/api_errors.dart';
import 'api/json_read.dart';
import 'exercise.dart';
import 'exercise_repository.dart';
import 'result.dart';

/// Каталог с сервера: GET /exercises и GET /exercises/{id}. Пишущие
/// маршруты каталога есть на сервере, но приложение их не вызывает.
class HttpExerciseRepository implements ExerciseRepository {
  HttpExerciseRepository(this._api);

  final ApiClient _api;

  static const _notFound = 'Упражнение не существует';

  /// Наибольшая страница, которую разрешает сервер.
  static const _pageLimit = 100;

  @override
  Future<Result<List<Exercise>>> fetchAll() async {
    // Сервер всегда отдаёт страницы; «весь каталог» — это все страницы
    // подряд, пока не набрано total.
    final all = <Exercise>[];
    for (var page = 1; ; page++) {
      final response = await _api.get(
        '/exercises',
        query: {'page': '$page', 'limit': '$_pageLimit'},
      );
      switch (response) {
        case ApiFailure():
          return Err(describeFailure(response, notFound: _notFound));
        case ApiSuccess(:final body):
          try {
            final json = readObject(body);
            final items = readList(json, 'items');
            all.addAll(items.map((item) => _exercise(readObject(item))));
            final total = readInt(json, 'total');
            if (items.isEmpty || all.length >= total) return Ok(all);
          } on FormatException {
            return const Err(_invalid);
          }
      }
    }
  }

  @override
  Future<Result<Exercise>> fetchById(String id) async {
    return _one(id, (json) => _exercise(json));
  }

  /// Шаги техники приходят полем `technique` того же GET /exercises/{id}:
  /// в модели темы их нет, поэтому сущность Exercise они не расширяют.
  @override
  Future<Result<List<String>>> fetchTechnique(String exerciseId) async {
    return _one(exerciseId, (json) => readStringList(json, 'technique'));
  }

  Future<Result<T>> _one<T>(
    String id,
    T Function(Map<String, Object?> json) map,
  ) async {
    final response = await _api.get('/exercises/${Uri.encodeComponent(id)}');
    switch (response) {
      case ApiFailure():
        return Err(describeFailure(response, notFound: _notFound));
      case ApiSuccess(:final body):
        try {
          return Ok(map(readObject(body)));
        } on FormatException {
          return const Err(_invalid);
        }
    }
  }

  /// JSON сервера → сущность. id на сервере целый, в приложении строка:
  /// адреса экранов и ключи списков работают со строками с L2.
  static Exercise _exercise(Map<String, Object?> json) => Exercise(
    id: '${readInt(json, 'id')}',
    name: readString(json, 'name'),
    muscleGroup: readString(json, 'muscleGroup'),
    description: readString(json, 'description'),
    imageUrl: readString(json, 'imageUrl'),
  );

  static const _invalid =
      'Сервер прислал непонятный ответ. Повторите попытку позже';
}
