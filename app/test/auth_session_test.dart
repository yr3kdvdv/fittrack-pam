import 'package:fittrack/auth/auth_session.dart';
import 'package:fittrack/auth/token_store.dart';
import 'package:fittrack/models/workouts_model.dart';
import 'package:fittrack/screens/home_shell.dart';
import 'package:fittrack/screens/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_auth.dart';
import 'test_helpers.dart';

AuthSession _session(InMemoryTokenStore store, [FakeAuthRepository? auth]) =>
    AuthSession(
      store: store,
      repository: auth ?? FakeAuthRepository(),
      token: store.value,
    );

void main() {
  group('PrefsTokenStore', () {
    test('хранит только JWT под одним ключом и стирает его', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PrefsTokenStore(prefs);

      expect(await store.read(), isNull);
      await store.write('jwt-1');
      expect(await store.read(), 'jwt-1');
      expect(prefs.getKeys(), {'auth_token'});

      await store.clear();
      expect(await store.read(), isNull);
      expect(prefs.getKeys(), isEmpty);
    });
  });

  group('AuthSession', () {
    test('вход сохраняет токен, выход стирает его с диска', () async {
      final store = InMemoryTokenStore();
      final session = _session(store);
      expect(session.isSignedIn, isFalse);

      expect(await session.login(email: 'a@b.c', password: 'secret1'), isNull);
      expect(session.isSignedIn, isTrue);
      expect(store.value, session.token);

      await session.logout();
      expect(session.isSignedIn, isFalse);
      expect(store.value, isNull);
    });

    test('ошибка входа: сообщение, токена нет', () async {
      final store = InMemoryTokenStore();
      final auth = FakeAuthRepository()
        ..acceptAnyLogin = false
        ..accounts['a@b.c'] = 'secret1';
      final session = _session(store, auth);

      expect(
        await session.login(email: 'a@b.c', password: 'wrong1'),
        'Неверный e-mail или пароль',
      );
      expect(session.isSignedIn, isFalse);
      expect(store.value, isNull);
    });

    test('401 текущего токена: выход, пояснение, токен стёрт', () async {
      final store = InMemoryTokenStore('jwt-old');
      final session = _session(store);
      var notified = 0;
      session.addListener(() => notified++);

      await session.unauthorized('jwt-old');

      expect(session.isSignedIn, isFalse);
      expect(store.value, isNull);
      expect(session.notice, contains('Войдите снова'));
      expect(notified, 1);
    });

    test('поздний 401 старого токена не сбрасывает новую сессию', () async {
      final store = InMemoryTokenStore('jwt-old');
      final session = _session(store);
      await session.logout();
      await session.login(email: 'b@b.c', password: 'secret1');
      final fresh = session.token;

      // Ответ на запрос, отправленный ещё со старым токеном.
      await session.unauthorized('jwt-old');

      expect(session.token, fresh);
      expect(store.value, fresh);
      expect(session.notice, isNull);
    });
  });

  group('защита маршрутов', () {
    testWidgets('защищённый адрес без токена открывает вход', (tester) async {
      final router = await pumpApp(
        tester,
        location: '/workouts/new',
        backend: TestBackend(signedIn: false),
      );
      expect(currentPath(router), '/login');
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('сохранённый токен: старт сразу в каталоге, без входа', (
      tester,
    ) async {
      final router = await pumpApp(tester, backend: TestBackend());
      expect(currentPath(router), '/exercises');
      expect(find.byType(HomeShell), findsOneWidget);
    });

    testWidgets('401 из глубины вкладки: вход из корня, пояснение', (
      tester,
    ) async {
      final backend = TestBackend();
      final router = await pumpApp(
        tester,
        location: '/workouts/new',
        backend: backend,
      );

      await backend.session.unauthorized(backend.session.token!);
      await tester.pumpAndSettle();

      expect(currentPath(router), '/login');
      expect(router.canPop(), isFalse);
      expect(backend.tokens.value, isNull);
      expect(
        find.text('Сессия истекла или недействительна. Войдите снова'),
        findsOneWidget,
      );
    });

    testWidgets('новая сессия получает новые модели, старые уничтожены', (
      tester,
    ) async {
      final backend = TestBackend();
      await pumpApp(tester, location: '/workouts', backend: backend);
      final first = workoutsModel(tester);

      await backend.session.logout();
      await tester.pumpAndSettle();
      await logIn(tester);

      final second = workoutsModel(tester);
      expect(second, isNot(same(first)));
      expect(first.isDisposed, isTrue);
      expect(
        Provider.of<WorkoutsModel>(
          tester.element(find.byType(MaterialApp)),
          listen: false,
        ),
        same(second),
      );
    });
  });
}
