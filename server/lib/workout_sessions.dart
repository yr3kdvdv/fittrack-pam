// FitTrack: тренировки дневника (тема T2), построены по образцу notes.dart.
//
// Каждая тренировка принадлежит пользователю из JWT: чужая неотличима от
// несуществующей (404), userId и id выдаёт сервер, клиентские значения
// игнорируются. Список упражнений хранится в workout_session_exercises.
//
// JSON: {id, userId, date: 'YYYY-MM-DD', exerciseIds: [int], durationMin,
//        notes}

import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:sqlite3/sqlite3.dart';

import 'auth.dart';
import 'db.dart';
import 'errors.dart';

/// id упражнений каждой тренировки из [sessionIds], в сохранённом порядке.
Map<int, List<int>> _exerciseIdsOf(List<int> sessionIds) {
  final result = {for (final id in sessionIds) id: <int>[]};
  if (sessionIds.isEmpty) return result;
  final placeholders = List.filled(sessionIds.length, '?').join(', ');
  final rows = db.select(
    'SELECT session_id, exercise_id FROM workout_session_exercises '
    'WHERE session_id IN ($placeholders) ORDER BY session_id, position',
    sessionIds,
  );
  for (final row in rows) {
    result[row['session_id'] as int]!.add(row['exercise_id'] as int);
  }
  return result;
}

Map<String, Object?> _toJson(Row row, List<int> exerciseIds) => {
      'id': row['id'],
      'userId': row['user_id'],
      'date': row['date'],
      'exerciseIds': exerciseIds,
      'durationMin': row['duration_min'],
      'notes': row['notes'],
    };

/// Тренировка только среди тренировок текущего пользователя.
Row? _find(int userId, String? idParam) {
  final id = int.tryParse(idParam ?? '');
  if (id == null) return null;
  final rows = db.select(
    'SELECT * FROM workout_sessions WHERE id = ? AND user_id = ?',
    [id, userId],
  );
  return rows.isEmpty ? null : rows.first;
}

Response _single(int userId, int id, {int status = 200}) {
  final row = _find(userId, '$id')!;
  return jsonResponse(_toJson(row, _exerciseIdsOf([id])[id]!), status: status);
}

/// Проверенные поля тела POST/PUT.
class _SessionInput {
  _SessionInput(this.date, this.durationMin, this.exerciseIds, this.notes);

  final String date;
  final int durationMin;
  final List<int> exerciseIds;
  final String notes;
}

final _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Те же границы, что у формы приложения: существующий календарный день,
/// целое число минут больше нуля, хотя бы одно упражнение без повторов,
/// заметка необязательна. Возвращает либо поля, либо ответ 400.
Future<(_SessionInput?, Response?)> _readInput(Request request) async {
  final body = await readJsonBody(request);
  if (body == null) {
    return (null, validationError('Body must be a JSON object'));
  }

  final date = body['date'];
  final match = date is String ? _datePattern.firstMatch(date) : null;
  if (match == null) {
    return (null, validationError('date must be a YYYY-MM-DD string'));
  }
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  // DateTime переносит лишнее (31.02 -> 3 марта): совпадение частей после
  // сборки означает, что такой день есть в календаре.
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return (null, validationError('date is not a real calendar day'));
  }

  // jsonDecode даёт double для 45.0 и для чисел за пределами int — оба
  // случая отклоняются, как поле формы, пропускающее только цифры.
  final durationMin = body['durationMin'];
  if (durationMin is! int || durationMin <= 0) {
    return (null, validationError('durationMin must be a positive integer'));
  }

  final exerciseIds = body['exerciseIds'];
  if (exerciseIds is! List ||
      exerciseIds.isEmpty ||
      exerciseIds.any((id) => id is! int)) {
    return (
      null,
      validationError('exerciseIds must be a non-empty array of integers'),
    );
  }
  final ids = exerciseIds.cast<int>();
  if (ids.toSet().length != ids.length) {
    return (null, validationError('exerciseIds must not repeat'));
  }
  final placeholders = List.filled(ids.length, '?').join(', ');
  final known = db
      .select('SELECT COUNT(*) AS n FROM exercises WHERE id IN ($placeholders)',
          ids)
      .first['n'] as int;
  if (known != ids.length) {
    return (null, validationError('exerciseIds contains an unknown exercise'));
  }

  final notes = body['notes'] ?? '';
  if (notes is! String) {
    return (null, validationError('notes must be a string'));
  }

  return (_SessionInput(date as String, durationMin, ids, notes.trim()), null);
}

/// Заменяет связи тренировки [sessionId] списком [exerciseIds].
void _writeExercises(int sessionId, List<int> exerciseIds) {
  db.execute(
    'DELETE FROM workout_session_exercises WHERE session_id = ?',
    [sessionId],
  );
  for (var i = 0; i < exerciseIds.length; i++) {
    db.execute(
      'INSERT INTO workout_session_exercises '
      '(session_id, exercise_id, position) VALUES (?, ?, ?)',
      [sessionId, exerciseIds[i], i],
    );
  }
}

/// Тренировка и её связи пишутся вместе или не пишутся вовсе.
T _transaction<T>(T Function() body) {
  db.execute('BEGIN');
  try {
    final result = body();
    db.execute('COMMIT');
    return result;
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

/// GET /workout-sessions?page=1&limit=20&search=
///   -> {items, page, limit, total}, сначала новые.
/// search ищет подстроку без учёта регистра в заметке и в названиях
/// упражнений тренировки.
Future<Response> listWorkoutSessions(Request request) async {
  final query = request.url.queryParameters;
  final page = max(int.tryParse(query['page'] ?? '') ?? 1, 1);
  final limit = (int.tryParse(query['limit'] ?? '') ?? 20).clamp(1, 100);
  final search = (query['search'] ?? '').trim();

  const where = "s.user_id = ?1 AND (?2 = '' OR ci_contains(s.notes, ?2) "
      'OR EXISTS (SELECT 1 FROM workout_session_exercises l '
      'JOIN exercises e ON e.id = l.exercise_id '
      'WHERE l.session_id = s.id AND ci_contains(e.name, ?2)))';
  final userId = currentUserId(request);

  final total = db.select(
      'SELECT COUNT(*) AS n FROM workout_sessions s WHERE $where',
      [userId, search]).first['n'] as int;
  // id DESC при равной дате: новая запись того же дня выше, порядок
  // стабилен между страницами.
  final rows = db.select(
    'SELECT s.* FROM workout_sessions s WHERE $where '
    'ORDER BY s.date DESC, s.id DESC LIMIT ?3 OFFSET ?4',
    [userId, search, limit, (page - 1) * limit],
  );
  final links = _exerciseIdsOf([for (final row in rows) row['id'] as int]);

  return jsonResponse({
    'items': [for (final row in rows) _toJson(row, links[row['id'] as int]!)],
    'page': page,
    'limit': limit,
    'total': total,
  });
}

/// POST /workout-sessions -> 201 session
Future<Response> createWorkoutSession(Request request) async {
  final (input, error) = await _readInput(request);
  if (error != null) return error;
  final userId = currentUserId(request);
  final id = _transaction(() {
    db.execute(
      'INSERT INTO workout_sessions '
      '(user_id, date, duration_min, notes, created_at) VALUES (?, ?, ?, ?, ?)',
      [userId, input!.date, input.durationMin, input.notes, nowIso()],
    );
    final id = db.lastInsertRowId;
    _writeExercises(id, input.exerciseIds);
    return id;
  });
  return _single(userId, id, status: 201);
}

/// GET /workout-sessions/{id} -> 200 session | 404
Future<Response> getWorkoutSession(Request request) async {
  final userId = currentUserId(request);
  final row = _find(userId, request.params['id']);
  if (row == null) return notFound('Workout session not found');
  return _single(userId, row['id'] as int);
}

/// PUT /workout-sessions/{id} -> 200 updated session | 404
Future<Response> updateWorkoutSession(Request request) async {
  final userId = currentUserId(request);
  final row = _find(userId, request.params['id']);
  if (row == null) return notFound('Workout session not found');
  final (input, error) = await _readInput(request);
  if (error != null) return error;
  final id = row['id'] as int;
  _transaction(() {
    db.execute(
      'UPDATE workout_sessions SET date = ?, duration_min = ?, notes = ? '
      'WHERE id = ?',
      [input!.date, input.durationMin, input.notes, id],
    );
    _writeExercises(id, input.exerciseIds);
  });
  return _single(userId, id);
}

/// DELETE /workout-sessions/{id} -> 204 | 404
Future<Response> deleteWorkoutSession(Request request) async {
  final row = _find(currentUserId(request), request.params['id']);
  if (row == null) return notFound('Workout session not found');
  // Связи уходят каскадом (ON DELETE CASCADE, foreign_keys = ON).
  db.execute('DELETE FROM workout_sessions WHERE id = ?', [row['id']]);
  return Response(204);
}
