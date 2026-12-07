// FitTrack: каталог упражнений (тема T2), построен по образцу notes.dart.
//
// Отличие от notes: каталог общий для всех пользователей, поэтому в таблице
// нет user_id. Маршруты всё равно под requireAuth — каталог читает только
// вошедший пользователь, как и остальные данные приложения.
//
// JSON: {id, name, muscleGroup, description, imageUrl, technique: [строки]}

import 'dart:convert';
import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:sqlite3/sqlite3.dart';

import 'db.dart';
import 'errors.dart';

Map<String, Object?> _toJson(Row row) => {
      'id': row['id'],
      'name': row['name'],
      'muscleGroup': row['muscle_group'],
      'description': row['description'],
      'imageUrl': row['image_url'],
      'technique': jsonDecode(row['technique'] as String),
    };

Row? _find(String? idParam) {
  final id = int.tryParse(idParam ?? '');
  if (id == null) return null;
  final rows = db.select('SELECT * FROM exercises WHERE id = ?', [id]);
  return rows.isEmpty ? null : rows.first;
}

/// Проверенные поля тела POST/PUT. PUT заменяет упражнение целиком, как в
/// notes: необязательные поля без значения становятся пустыми.
class _ExerciseInput {
  _ExerciseInput(this.name, this.muscleGroup, this.description, this.imageUrl,
      this.technique);

  final String name;
  final String muscleGroup;
  final String description;
  final String imageUrl;
  final List<String> technique;
}

/// Либо готовые поля, либо ответ 400 — одна проверка для POST и PUT.
Future<(_ExerciseInput?, Response?)> _readInput(Request request) async {
  final body = await readJsonBody(request);
  if (body == null) {
    return (null, validationError('Body must be a JSON object'));
  }
  final name = stringField(body, 'name');
  if (name == null) return (null, validationError('name is required'));
  final muscleGroup = stringField(body, 'muscleGroup');
  if (muscleGroup == null) {
    return (null, validationError('muscleGroup is required'));
  }
  final description = body['description'] ?? '';
  if (description is! String) {
    return (null, validationError('description must be a string'));
  }
  final imageUrl = body['imageUrl'] ?? '';
  if (imageUrl is! String) {
    return (null, validationError('imageUrl must be a string'));
  }
  final technique = body['technique'] ?? const <Object?>[];
  if (technique is! List ||
      technique.any((step) => step is! String || step.trim().isEmpty)) {
    return (
      null,
      validationError('technique must be an array of non-empty strings'),
    );
  }
  return (
    _ExerciseInput(
      name,
      muscleGroup,
      description.trim(),
      imageUrl.trim(),
      [for (final step in technique) (step as String).trim()],
    ),
    null,
  );
}

/// GET /exercises?page=1&limit=20&search=  -> {items, page, limit, total}
/// search ищет подстроку без учёта регистра в названии, группе и описании.
Future<Response> listExercises(Request request) async {
  final query = request.url.queryParameters;
  final page = max(int.tryParse(query['page'] ?? '') ?? 1, 1);
  final limit = (int.tryParse(query['limit'] ?? '') ?? 20).clamp(1, 100);
  final search = (query['search'] ?? '').trim();

  const where = "(?1 = '' OR ci_contains(name, ?1) "
      'OR ci_contains(muscle_group, ?1) OR ci_contains(description, ?1))';
  final total = db.select('SELECT COUNT(*) AS n FROM exercises WHERE $where',
      [search]).first['n'] as int;
  // Каталог читается в порядке id: это порядок seed-а L4 и групп в фильтре.
  final rows = db.select(
    'SELECT * FROM exercises WHERE $where ORDER BY id LIMIT ?2 OFFSET ?3',
    [search, limit, (page - 1) * limit],
  );

  return jsonResponse({
    'items': rows.map(_toJson).toList(),
    'page': page,
    'limit': limit,
    'total': total,
  });
}

/// POST /exercises  -> 201 exercise
Future<Response> createExercise(Request request) async {
  final (input, error) = await _readInput(request);
  if (error != null) return error;
  db.execute(
    'INSERT INTO exercises '
    '(name, muscle_group, description, image_url, technique, created_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      input!.name,
      input.muscleGroup,
      input.description,
      input.imageUrl,
      jsonEncode(input.technique),
      nowIso(),
    ],
  );
  return jsonResponse(_toJson(_find('${db.lastInsertRowId}')!), status: 201);
}

/// GET /exercises/{id} -> 200 exercise | 404
Future<Response> getExercise(Request request) async {
  final row = _find(request.params['id']);
  if (row == null) return notFound('Exercise not found');
  return jsonResponse(_toJson(row));
}

/// PUT /exercises/{id} -> 200 updated exercise | 404
Future<Response> updateExercise(Request request) async {
  final row = _find(request.params['id']);
  if (row == null) return notFound('Exercise not found');
  final (input, error) = await _readInput(request);
  if (error != null) return error;
  db.execute(
    'UPDATE exercises SET name = ?, muscle_group = ?, description = ?, '
    'image_url = ?, technique = ? WHERE id = ?',
    [
      input!.name,
      input.muscleGroup,
      input.description,
      input.imageUrl,
      jsonEncode(input.technique),
      row['id'],
    ],
  );
  return jsonResponse(_toJson(_find('${row['id']}')!));
}

/// DELETE /exercises/{id} -> 204 | 404 | 409 EXERCISE_IN_USE
///
/// Упражнение, на которое ссылается хоть одна тренировка (любого
/// пользователя), не удаляется: иначе в дневниках остались бы ссылки в
/// пустоту. Сначала нужно убрать его из тренировок.
Future<Response> deleteExercise(Request request) async {
  final row = _find(request.params['id']);
  if (row == null) return notFound('Exercise not found');
  final used = db.select(
    'SELECT 1 FROM workout_session_exercises WHERE exercise_id = ? LIMIT 1',
    [row['id']],
  );
  if (used.isNotEmpty) return exerciseInUse();
  db.execute('DELETE FROM exercises WHERE id = ?', [row['id']]);
  return Response(204);
}
