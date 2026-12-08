import 'result.dart';
import 'workout_session.dart';

/// Контракт хранилища тренировок: ЧТО можно просить, а не КАК.
/// На L5 каждый метод — REST-запрос к backend-у (HttpWorkoutRepository).
abstract class WorkoutRepository {
  /// GET /workout-sessions?page&limit&search.
  ///
  /// Без [page] — все тренировки (все страницы сервера): так дневник,
  /// badge и статистика по-прежнему видят всё, как на L4. С [page] — одна
  /// страница размером [limit] (по умолчанию 20), сначала новые. [search] —
  /// поиск на сервере по заметке и названиям упражнений; пустой — без
  /// фильтра. Именованные необязательные параметры: вызовы L4 не меняются.
  Future<Result<List<WorkoutSession>>> fetchAll({
    int? page,
    int? limit,
    String? search,
  });

  /// GET /workout-sessions/{id}; нет такой или чужая — Err («404»).
  Future<Result<WorkoutSession>> fetchById(String id);

  /// POST /workout-sessions; id новой сессии выдаёт сервер, а не экран.
  Future<Result<WorkoutSession>> create(WorkoutSession session);

  /// PUT /workout-sessions/{id}: заменяет сессию с тем же id.
  Future<Result<WorkoutSession>> update(WorkoutSession session);

  /// DELETE /workout-sessions/{id}: 204 без тела, поэтому `Result<void>`.
  Future<Result<void>> delete(String id);
}
