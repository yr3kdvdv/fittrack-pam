import 'package:fittrack/auth/auth_session.dart';
import 'package:fittrack/main.dart';
import 'package:fittrack/models/exercises_model.dart';
import 'package:fittrack/models/workouts_model.dart';
import 'package:fittrack/router.dart';
import 'package:fittrack/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'fakes/fake_auth.dart';
import 'fakes/mock_exercise_repository.dart';
import 'fakes/mock_network.dart';
import 'fakes/mock_profile_repository.dart';
import 'fakes/mock_workout_repository.dart';

/// Тестовые fake repositories на seed-е L4 вместо HTTP: экраны и модели
/// проверяются без сервера, по умолчанию без задержки. Свежий экземпляр на
/// тест — мутации одного теста не видны другому. [network] — тестовая
/// «авария» для сценариев ошибки и retry.
/// [signedIn] — сессия с сохранённым токеном, как после прошлого входа.
class TestBackend {
  TestBackend({Duration latency = Duration.zero, bool signedIn = true})
    : network = MockNetwork(latency: latency),
      tokens = InMemoryTokenStore(signedIn ? 'saved-token' : null) {
    workouts = MockWorkoutRepository(network);
    exercises = MockExerciseRepository(network);
    profile = MockProfileRepository(network);
    session = AuthSession(store: tokens, repository: auth, token: tokens.value);
  }

  final MockNetwork network;
  final InMemoryTokenStore tokens;
  final auth = FakeAuthRepository();
  late final AuthSession session;
  late final MockWorkoutRepository workouts;
  late final MockExerciseRepository exercises;
  late final MockProfileRepository profile;

  Widget wrap(Widget child) => FitTrackProviders(
    session: session,
    workouts: workouts,
    exercises: exercises,
    profile: profile,
    child: child,
  );

  GoRouter router({String initialLocation = '/login'}) =>
      createRouter(session: session, initialLocation: initialLocation);
}

/// Модели над приложением, как в main.dart.
Widget withModels(Widget child, {TestBackend? backend}) =>
    (backend ?? TestBackend()).wrap(child);

/// Модель дневника, видимая из [finder] (по умолчанию — из MaterialApp).
WorkoutsModel workoutsModel(WidgetTester tester, [Finder? finder]) =>
    Provider.of<WorkoutsModel>(
      tester.element(finder ?? find.byType(MaterialApp)),
      listen: false,
    );

ExercisesModel exercisesModel(WidgetTester tester) =>
    Provider.of<ExercisesModel>(
      tester.element(find.byType(MaterialApp)),
      listen: false,
    );

/// Показывает отдельный экран в теме FitTrack, без маршрутизатора, и ждёт
/// окончания загрузки. Подходит для вёрстки и состояний, не для переходов.
Future<void> pumpScreen(
  WidgetTester tester,
  Widget screen, {
  TestBackend? backend,
}) async {
  await tester.pumpWidget(
    withModels(
      MaterialApp(theme: buildFitTrackTheme(), home: screen),
      backend: backend,
    ),
  );
  await tester.pumpAndSettle();
}

/// Запускает всё приложение со свежим роутером, открытым по [location].
/// Свой экземпляр на тест: стек одного теста не влияет на другой.
/// Без [backend] сессия есть для защищённого адреса и нет для /login.
Future<GoRouter> pumpApp(
  WidgetTester tester, {
  String location = '/login',
  TestBackend? backend,
}) async {
  backend ??= TestBackend(signedIn: location != '/login');
  final router = backend.router(initialLocation: location);
  addTearDown(router.dispose);
  await tester.pumpWidget(backend.wrap(FitTrackApp(router: router)));
  await tester.pumpAndSettle();
  return router;
}

/// Заполняет форму входа и нажимает «Войти». По умолчанию данные валидны;
/// fake-сервер принимает любую пару, прошедшую проверку формы.
Future<void> logIn(
  WidgetTester tester, {
  String email = 'student@example.com',
  String password = 'secret1',
}) async {
  await logInFields(tester, email: email, password: password);
  await tester.tap(find.widgetWithText(FilledButton, 'Войти'));
  await tester.pumpAndSettle();
}

/// Только заполняет e-mail и пароль, ничего не отправляя.
Future<void> logInFields(
  WidgetTester tester, {
  String email = 'student@example.com',
  String password = 'secret1',
}) async {
  await tester.enterText(find.widgetWithText(TextFormField, 'E-mail'), email);
  await tester.enterText(
    find.widgetWithText(TextFormField, 'Пароль'),
    password,
  );
}

/// Путь верхнего экрана, например /exercises/ex-01.
String currentPath(GoRouter router) => router.state.uri.path;

/// Худший проверяемый случай вёрстки: экран 320×640, крупный шрифт 1.3
/// и открытая клавиатура высотой 280 логических пикселей.
void useNarrowScreenWithKeyboard(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = const FakeViewPadding(bottom: 280);
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}
