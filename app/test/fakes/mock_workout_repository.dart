import 'package:fittrack/data/result.dart';
import 'package:fittrack/data/workout_repository.dart';
import 'package:fittrack/data/workout_session.dart';

import 'mock_data.dart';
import 'mock_network.dart';

/// Тестовый дневник в памяти, с повадками сети. Каждый тест получает свою
/// копию seed-а L4.
class MockWorkoutRepository implements WorkoutRepository {
  MockWorkoutRepository(this._network);

  final MockNetwork _network;

  /// Копия seed-а: изменения не трогают общий список mock_data.
  final List<WorkoutSession> _sessions = List.of(mockSessions);

  /// Выше любого номера seed-а (ws-01…ws-13).
  int _nextId = 1000;

  static const _errNotFound = 'Тренировка не существует';

  /// Параметры каждого fetchAll — тесты проверяют, что ушло «на сервер».
  final requests = <({int? page, int? limit, String? search})>[];

  @override
  Future<Result<List<WorkoutSession>>> fetchAll({
    int? page,
    int? limit,
    String? search,
  }) async {
    requests.add((page: page, limit: limit, search: search));
    if (await _network.requestFails()) {
      return const Err(MockNetwork.errorMessage);
    }
    final term = search?.trim().toLowerCase() ?? '';
    // Без страницы и поиска — как на L4: копия всего списка.
    if (page == null && term.isEmpty) return Ok(List.of(_sessions));

    // Как сервер: совпадение в заметке или названии упражнения без учёта
    // регистра, сначала новые (при равной дате — позже созданная выше).
    final order = {for (var i = 0; i < _sessions.length; i++) _sessions[i]: i};
    final matches =
        _sessions.where((s) => term.isEmpty || _matches(s, term)).toList()
          ..sort((a, b) {
            final byDate = b.date.compareTo(a.date);
            return byDate != 0 ? byDate : order[b]!.compareTo(order[a]!);
          });
    if (page == null) return Ok(matches);
    final size = limit ?? 20;
    return Ok(matches.skip((page - 1) * size).take(size).toList());
  }

  static bool _matches(WorkoutSession session, String term) {
    if (session.notes.toLowerCase().contains(term)) return true;
    return session.exerciseIds.any(
      (id) =>
          mockExercises
              .where((e) => e.id == id)
              .firstOrNull
              ?.name
              .toLowerCase()
              .contains(term) ??
          false,
    );
  }

  @override
  Future<Result<WorkoutSession>> fetchById(String id) async {
    if (await _network.requestFails()) {
      return const Err(MockNetwork.errorMessage);
    }
    final index = _sessions.indexWhere((s) => s.id == id);
    if (index == -1) return const Err(_errNotFound);
    return Ok(_sessions[index]);
  }

  @override
  Future<Result<WorkoutSession>> create(WorkoutSession session) async {
    if (await _network.requestFails()) {
      return const Err(MockNetwork.errorMessage);
    }
    // Идентичность и владельца даёт хранилище, как сервер по JWT.
    final created = session.copyWith(id: 'ws-${_nextId++}', userId: mockUserId);
    _sessions.add(created);
    return Ok(created);
  }

  @override
  Future<Result<WorkoutSession>> update(WorkoutSession session) async {
    if (await _network.requestFails()) {
      return const Err(MockNetwork.errorMessage);
    }
    final index = _sessions.indexWhere((s) => s.id == session.id);
    if (index == -1) return const Err(_errNotFound);
    _sessions[index] = session;
    return Ok(session);
  }

  @override
  Future<Result<void>> delete(String id) async {
    if (await _network.requestFails()) {
      return const Err(MockNetwork.errorMessage);
    }
    final index = _sessions.indexWhere((s) => s.id == id);
    if (index == -1) return const Err(_errNotFound);
    _sessions.removeAt(index);
    // «Удалил, отдать нечего» — как 204 без тела.
    return const Ok(null);
  }
}
