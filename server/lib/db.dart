// SQLite setup. The database file is created automatically on first start.
//
// To add your own entity: add a CREATE TABLE below, then copy the pattern
// of lib/notes.dart for its routes.

import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'exercise_seed.dart';

/// The single database connection, opened once at startup by [initDb].
/// Не `final`: проверка перезапуска открывает базу повторно в том же процессе.
late Database db;

/// Opens (and creates, on first run) the database and its schema.
///
/// FitTrack: схема и начальный каталог создаются ОДНОЙ транзакцией. Если
/// запуск прервётся между CREATE TABLE exercises и seed, откатится и
/// таблица: следующий старт снова увидит «каталога нет» и заполнит его, а
/// не получит пустую таблицу вместо десяти упражнений. [betweenSchemaAndSeed]
/// нужен только тестам — имитировать прерывание в этой точке.
void initDb(String path, {void Function()? betweenSchemaAndSeed}) {
  db = sqlite3.open(path);
  // FitTrack: SQLite по умолчанию не проверяет REFERENCES; включаем, чтобы
  // связи тренировок с упражнениями не могли указывать в пустоту.
  db.execute('PRAGMA foreign_keys = ON');
  // LIKE в SQLite игнорирует регистр только для латиницы; «жим» не нашёл бы
  // «Жим». Функция на Dart сравнивает в нижнем регистре любой алфавит.
  db.createFunction(
    functionName: 'ci_contains',
    argumentCount: const AllowedArgumentCount(2),
    deterministic: true,
    function: (args) {
      final text = args[0];
      final term = args[1];
      if (text is! String || term is! String) return 0;
      return text.toLowerCase().contains(term.toLowerCase()) ? 1 : 0;
    },
  );
  db.execute('BEGIN IMMEDIATE');
  try {
    _createSchemaAndSeed(betweenSchemaAndSeed);
    db.execute('COMMIT');
  } catch (_) {
    db.execute('ROLLBACK');
    rethrow;
  }
}

void _createSchemaAndSeed(void Function()? betweenSchemaAndSeed) {
  // Seed каталога только при первом создании таблицы: если пользователь
  // потом удалит упражнения, перезапуск сервера их не воскресит.
  final catalogIsNew = db
      .select(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'exercises'",
      )
      .isEmpty;
  db.execute('''
    CREATE TABLE IF NOT EXISTS users (
      id            INTEGER PRIMARY KEY AUTOINCREMENT,
      email         TEXT    NOT NULL UNIQUE,
      password_hash TEXT    NOT NULL,
      name          TEXT    NOT NULL,
      created_at    TEXT    NOT NULL
    );

    CREATE TABLE IF NOT EXISTS notes (
      id         INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id    INTEGER NOT NULL REFERENCES users (id),
      title      TEXT    NOT NULL,
      content    TEXT    NOT NULL DEFAULT '',
      created_at TEXT    NOT NULL
    );

    CREATE TABLE IF NOT EXISTS files (
      id         INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id    INTEGER NOT NULL REFERENCES users (id),
      name       TEXT    NOT NULL,
      mime_type  TEXT    NOT NULL,
      size       INTEGER NOT NULL,
      path       TEXT    NOT NULL,
      created_at TEXT    NOT NULL
    );

    -- FitTrack: общий каталог упражнений, без user_id — один на всех.
    -- technique — JSON-массив строк: шаги нужны только экрану деталей.
    CREATE TABLE IF NOT EXISTS exercises (
      id           INTEGER PRIMARY KEY AUTOINCREMENT,
      name         TEXT    NOT NULL,
      muscle_group TEXT    NOT NULL,
      description  TEXT    NOT NULL DEFAULT '',
      image_url    TEXT    NOT NULL DEFAULT '',
      technique    TEXT    NOT NULL DEFAULT '[]',
      created_at   TEXT    NOT NULL
    );

    -- FitTrack: тренировки принадлежат пользователю, как notes.
    -- date — календарный день 'YYYY-MM-DD' без часового пояса.
    CREATE TABLE IF NOT EXISTS workout_sessions (
      id           INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id      INTEGER NOT NULL REFERENCES users (id),
      date         TEXT    NOT NULL,
      duration_min INTEGER NOT NULL,
      notes        TEXT    NOT NULL DEFAULT '',
      created_at   TEXT    NOT NULL
    );

    -- exerciseIds тренировки: связь многие-ко-многим с порядком.
    -- Удаление тренировки удаляет её связи; упражнение со связями
    -- удалить нельзя (exercises.dart отвечает 409 EXERCISE_IN_USE).
    CREATE TABLE IF NOT EXISTS workout_session_exercises (
      session_id  INTEGER NOT NULL
                  REFERENCES workout_sessions (id) ON DELETE CASCADE,
      exercise_id INTEGER NOT NULL REFERENCES exercises (id),
      position    INTEGER NOT NULL,
      PRIMARY KEY (session_id, exercise_id)
    );
  ''');
  betweenSchemaAndSeed?.call();
  if (catalogIsNew) _seedExercises();
}

/// Вставки каталога L4; транзакцию открывает и закрывает [initDb].
void _seedExercises() {
  for (final e in exerciseSeed) {
    db.execute(
      'INSERT INTO exercises '
      '(name, muscle_group, description, image_url, technique, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [
        e.name,
        e.muscleGroup,
        e.description,
        e.imageUrl,
        jsonEncode(e.technique),
        nowIso(),
      ],
    );
  }
}

/// Current UTC time in ISO-8601, the format used for all timestamps.
String nowIso() => DateTime.now().toUtc().toIso8601String();
