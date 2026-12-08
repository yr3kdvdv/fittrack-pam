// Схема и начальный каталог создаются атомарно.
// Запуск из server/: dart test

import 'dart:io';

import 'package:server/db.dart';
import 'package:test/test.dart';

int _catalogSize() =>
    db.select('SELECT COUNT(*) AS n FROM exercises').first['n'] as int;

void main() {
  late Directory dir;
  late String path;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('fittrack_db_');
    path = '${dir.path}/app.db';
  });
  tearDown(() async {
    db.dispose();
    await dir.delete(recursive: true);
  });

  test('прерывание между CREATE TABLE и seed: следующий старт даёт 10', () {
    expect(
      () => initDb(path, betweenSchemaAndSeed: () => throw StateError('kill')),
      throwsStateError,
    );
    db.dispose();

    // Таблица откатилась вместе с seed, а не осталась пустой.
    initDb(path);
    expect(_catalogSize(), 10);
  });

  test('нормальный перезапуск не воскрешает удалённые упражнения', () {
    initDb(path);
    db.execute('DELETE FROM exercises');
    db.dispose();

    initDb(path);
    expect(_catalogSize(), 0);
  });
}
