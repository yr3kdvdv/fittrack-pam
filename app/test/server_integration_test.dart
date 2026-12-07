// Сквозная проверка клиента против настоящего сервера из ../server.
// Обычный test(), не testWidgets: в widget-тестах Flutter подменяет
// HttpClient заглушкой, а здесь нужны реальные запросы на localhost.
// Без `dart pub get` в server/ тесты пропускаются с пояснением.

import 'dart:io';

import 'package:fittrack/auth/auth_repository.dart';
import 'package:fittrack/auth/auth_session.dart';
import 'package:fittrack/data/api/api_client.dart';
import 'package:fittrack/data/http_exercise_repository.dart';
import 'package:fittrack/data/http_profile_repository.dart';
import 'package:fittrack/data/http_workout_repository.dart';
import 'package:fittrack/data/result.dart';
import 'package:fittrack/data/workout_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_auth.dart';
import 'support/local_server.dart';

/// Клиент одного «устройства»: свой токен, своя сессия.
class _Device {
  _Device(String baseUrl) : api = ApiClient(baseUrl: baseUrl) {
    session = AuthSession(store: tokens, repository: HttpAuthRepository(api));
    api.credentials = session;
  }

  final ApiClient api;
  final tokens = InMemoryTokenStore();
  late final AuthSession session;
  late final workouts = HttpWorkoutRepository(api);
  late final exercises = HttpExerciseRepository(api);
  late final profile = HttpProfileRepository(api);
}

T _ok<T>(Result<T> result) => switch (result) {
  Ok(:final value) => value,
  Err(:final msg) => throw TestFailure('ожидался Ok, пришло Err($msg)'),
};

String _err<T>(Result<T> result) => switch (result) {
  Ok() => throw TestFailure('ожидался Err'),
  Err(:final msg) => msg,
};

String _email(String who) =>
    '$who-${DateTime.now().microsecondsSinceEpoch}@example.com';

WorkoutSession _draft(List<String> exerciseIds, {String notes = ''}) =>
    WorkoutSession(
      id: '',
      userId: '',
      date: DateTime(2026, 10, 17),
      exerciseIds: exerciseIds,
      durationMin: 45,
      notes: notes,
    );

void main() {
  final skip = LocalServer.available
      ? null
      : 'нет ../server/.dart_tool: выполните dart pub get в server/';

  late Directory workDir;
  late LocalServer server;

  setUp(() async {
    workDir = await Directory.systemTemp.createTemp('fittrack_client_');
    server = await LocalServer.start(workDir: workDir);
  });

  tearDown(() async {
    await server.stop();
    await workDir.delete(recursive: true);
  });

  test('регистрация, профиль /me, каталог и CRUD дневника', () async {
    final device = _Device(server.baseUrl);
    final email = _email('anna');
    expect(
      await device.session.register(
        name: 'Анна',
        email: email,
        password: 'secret1',
      ),
      isNull,
    );
    expect(device.tokens.value, isNotNull);

    final me = _ok(await device.profile.fetchProfile());
    expect(me.fullName, 'Анна');
    expect(me.email, email);
    expect(me.age, isNull);

    final catalog = _ok(await device.exercises.fetchAll());
    expect(catalog, hasLength(10));
    expect(catalog.first.name, 'Приседания со штангой на спине');
    expect(_ok(await device.exercises.fetchTechnique(catalog.first.id)), [
      isNotEmpty,
      isNotEmpty,
      isNotEmpty,
      isNotEmpty,
    ]);

    // Новый пользователь — пустой дневник, а не демо-тренировки L4.
    expect(_ok(await device.workouts.fetchAll()), isEmpty);

    final created = _ok(
      await device.workouts.create(
        _draft([catalog[4].id, catalog[0].id], notes: 'Подтягивания 4×8'),
      ),
    );
    expect(created.id, isNot(isEmpty));
    expect(created.exerciseIds, [catalog[4].id, catalog[0].id]);

    final updated = _ok(
      await device.workouts.update(created.copyWith(durationMin: 70)),
    );
    expect(updated.durationMin, 70);
    expect(_ok(await device.workouts.fetchById(created.id)).durationMin, 70);
    expect(_ok(await device.workouts.fetchAll()).single.id, created.id);

    expect(await device.workouts.delete(created.id), isA<Ok<void>>());
    expect(
      _err(await device.workouts.fetchById(created.id)),
      'Тренировка не существует',
    );
  }, skip: skip);

  test('тренировки другого аккаунта не видны и не меняются', () async {
    final anna = _Device(server.baseUrl);
    final boris = _Device(server.baseUrl);
    await anna.session.register(
      name: 'Анна',
      email: _email('anna'),
      password: 'secret1',
    );
    await boris.session.register(
      name: 'Борис',
      email: _email('boris'),
      password: 'secret1',
    );
    final created = _ok(await anna.workouts.create(_draft(['1'])));

    expect(_ok(await boris.workouts.fetchAll()), isEmpty);
    expect(
      _err(await boris.workouts.fetchById(created.id)),
      'Тренировка не существует',
    );
    expect(
      _err(await boris.workouts.delete(created.id)),
      'Тренировка не существует',
    );
    expect(_ok(await anna.workouts.fetchById(created.id)).id, created.id);
  }, skip: skip);

  test('вход: неверный пароль и занятый e-mail — русский текст', () async {
    final device = _Device(server.baseUrl);
    final email = _email('pass');
    await device.session.register(
      name: 'Анна',
      email: email,
      password: 'secret1',
    );
    await device.session.logout();

    expect(
      await device.session.login(email: email, password: 'wrong-1'),
      'Неверный e-mail или пароль',
    );
    expect(
      await device.session.register(
        name: 'Анна',
        email: email,
        password: 'secret1',
      ),
      'Этот e-mail уже зарегистрирован. Войдите или укажите другой',
    );
    expect(
      await device.session.login(email: email, password: 'secret1'),
      isNull,
    );
  }, skip: skip);

  test(
    'сервер с новым JWT_SECRET: 401 стирает токен и закрывает сессию',
    () async {
      final device = _Device(server.baseUrl);
      await device.session.register(
        name: 'Анна',
        email: _email('rotate'),
        password: 'secret1',
      );
      final port = server.port;
      await server.stop();
      server = await LocalServer.start(
        workDir: workDir,
        port: port,
        jwtSecret: 'client-test-secret-rotated',
      );

      expect(
        _err(await device.workouts.fetchAll()),
        'Сессия истекла. Войдите снова',
      );
      expect(device.session.isSignedIn, isFalse);
      expect(device.tokens.value, isNull);
      expect(device.session.notice, isNotNull);
    },
    skip: skip,
  );

  test(
    'остановленный сервер — ошибка сети, после запуска retry даёт данные',
    () async {
      final device = _Device(server.baseUrl);
      await device.session.register(
        name: 'Анна',
        email: _email('retry'),
        password: 'secret1',
      );
      _ok(await device.workouts.create(_draft(['2'])));
      final port = server.port;
      await server.stop();

      expect(
        _err(await device.workouts.fetchAll()),
        startsWith('Нет связи с сервером'),
      );
      // Сессия при сетевой ошибке сохраняется: это не 401.
      expect(device.session.isSignedIn, isTrue);

      server = await LocalServer.start(workDir: workDir, port: port);
      expect(_ok(await device.workouts.fetchAll()), hasLength(1));
    },
    skip: skip,
  );
}
