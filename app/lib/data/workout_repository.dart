import 'result.dart';
import 'workout_session.dart';

/// Контракт хранилища тренировок: ЧТО можно просить, а не КАК.
/// На L5 каждый метод — REST-запрос к backend-у (HttpWorkoutRepository).
abstract class WorkoutRepository {
  /// GET /workout-sessions (все страницы).
  Future<Result<List<WorkoutSession>>> fetchAll();

  /// GET /workout-sessions/{id}; нет такой или чужая — Err («404»).
  Future<Result<WorkoutSession>> fetchById(String id);

  /// POST /workout-sessions; id новой сессии выдаёт сервер, а не экран.
  Future<Result<WorkoutSession>> create(WorkoutSession session);

  /// PUT /workout-sessions/{id}: заменяет сессию с тем же id.
  Future<Result<WorkoutSession>> update(WorkoutSession session);

  /// DELETE /workout-sessions/{id}: 204 без тела, поэтому `Result<void>`.
  Future<Result<void>> delete(String id);
}
