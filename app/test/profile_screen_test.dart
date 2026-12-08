import 'package:fittrack/data/user_profile.dart';
import 'package:fittrack/screens/home_shell.dart';
import 'package:fittrack/screens/login_screen.dart';
import 'package:fittrack/screens/profile_screen.dart';
import 'package:fittrack/widgets/error_view.dart';
import 'package:fittrack/widgets/metric_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'fakes/mock_data.dart';
import 'test_helpers.dart';

/// Открывает профиль в полном приложении и нажимает «Выйти» на экране.
Future<GoRouter> _openLogoutDialog(WidgetTester tester) async {
  final router = await pumpApp(tester, location: '/profile');
  final button = find.widgetWithText(OutlinedButton, 'Выйти');
  await tester.scrollUntilVisible(button, 200);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
  return router;
}

Finder _dialogButton(String label) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(TextButton, label),
);

/// Диалог закрыт, а пользователь остался в профиле внутри оболочки.
void _expectStillInProfile(GoRouter router) {
  expect(find.byType(AlertDialog), findsNothing);
  expect(currentPath(router), '/profile');
  expect(find.byType(ProfileScreen), findsOneWidget);
  expect(find.byType(HomeShell), findsOneWidget);
  expect(find.byType(LoginScreen), findsNothing);
}

void main() {
  testWidgets('профиль: имя, e-mail, итоги и личные данные', (tester) async {
    await pumpScreen(tester, const ProfileScreen());

    expect(find.text(mockUser.fullName), findsOneWidget);
    expect(find.text(mockUser.email), findsOneWidget);
    expect(find.text('АЧ'), findsOneWidget);
    expect(find.byType(MetricCard), findsNWidgets(2));
    expect(find.text('${mockSessions.length}'), findsOneWidget);

    await tester.scrollUntilVisible(find.text(mockUser.goal!), 200);
    expect(find.text('${mockUser.heightCm} см'), findsOneWidget);
  });

  testWidgets('итоги профиля следуют за дневником без перезагрузки', (
    tester,
  ) async {
    await pumpScreen(tester, const ProfileScreen());
    final model = workoutsModel(tester);

    final removing = model.remove(model.sessions.first.id);
    await tester.pump(Duration.zero);
    expect(await removing, isNull);
    await tester.pump();

    expect(find.text('${mockSessions.length - 1}'), findsOneWidget);
  });

  testWidgets('авария: ошибка с retry, настройки и выход остаются', (
    tester,
  ) async {
    final backend = TestBackend()..network.simulateError = true;
    await pumpScreen(tester, const ProfileScreen(), backend: backend);

    expect(find.byType(ErrorView), findsOneWidget);
    expect(find.text(mockUser.fullName), findsNothing);
    expect(find.text('Настройки'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Выйти'), findsOneWidget);

    backend.network.simulateError = false;
    await tester.tap(find.text('Повторить'));
    await tester.pumpAndSettle();
    expect(find.byType(ErrorView), findsNothing);
    expect(find.text(mockUser.fullName), findsOneWidget);
  });

  testWidgets('выключателя аварии на L5 нет: сбой — это настоящий сервер', (
    tester,
  ) async {
    await pumpApp(tester, location: '/profile');
    await tester.scrollUntilVisible(
      find.widgetWithText(OutlinedButton, 'Выйти'),
      200,
    );
    expect(find.text('Симулировать сбой сети'), findsNothing);
  });

  testWidgets('профиль только из /me: имя и e-mail, без чужих данных', (
    tester,
  ) async {
    final backend = TestBackend();
    backend.profile.user = const UserProfile(
      id: '7',
      fullName: 'мария  иванова',
      email: 'maria@example.com',
    );
    await pumpScreen(tester, const ProfileScreen(), backend: backend);

    expect(find.text('мария  иванова'), findsOneWidget);
    expect(find.text('maria@example.com'), findsOneWidget);
    // Двойной пробел в имени не ломает инициалы.
    expect(find.text('МИ'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Возраст, рост, вес и цель пока не указаны'),
      200,
    );
    expect(find.text(mockUser.fullName), findsNothing);
    expect(find.text(mockUser.goal!), findsNothing);
    expect(find.text('${mockUser.heightCm} см'), findsNothing);
    expect(find.text('Возраст'), findsNothing);
  });

  testWidgets('выход и вход другим аккаунтом: профиль загружен заново', (
    tester,
  ) async {
    final backend = TestBackend();
    final router = await pumpApp(
      tester,
      location: '/profile',
      backend: backend,
    );
    expect(find.text(mockUser.fullName), findsOneWidget);

    final logout = find.widgetWithText(OutlinedButton, 'Выйти');
    await tester.scrollUntilVisible(logout, 200);
    await tester.pumpAndSettle();
    await tester.tap(logout);
    await tester.pumpAndSettle();
    await tester.tap(_dialogButton('Выйти'));
    await tester.pumpAndSettle();
    expect(backend.tokens.value, isNull);

    // «Сервер» теперь отвечает за другого пользователя.
    backend.profile.user = const UserProfile(
      id: '8',
      fullName: 'Борис',
      email: 'boris@example.com',
    );
    await logIn(tester, email: 'boris@example.com');
    router.go('/profile');
    await tester.pumpAndSettle();
    expect(find.text('Борис'), findsOneWidget);
    expect(find.text(mockUser.fullName), findsNothing);
  });

  testWidgets('переключатель напоминаний честно сообщает, что не сохраняется', (
    tester,
  ) async {
    await pumpScreen(tester, const ProfileScreen());
    final tile = find.widgetWithText(
      SwitchListTile,
      'Напоминания о тренировках',
    );
    await tester.scrollUntilVisible(tile, 200);
    await tester.pumpAndSettle();

    await tester.tap(tile);
    await tester.pump();

    expect(find.text('Настройка пока не сохраняется'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
  });

  testWidgets('«Выйти» сначала спрашивает подтверждение', (tester) async {
    final router = await _openLogoutDialog(tester);

    expect(find.text('Выйти из профиля?'), findsOneWidget);
    expect(_dialogButton('Отмена'), findsOneWidget);
    expect(_dialogButton('Выйти'), findsOneWidget);
    // Пока диалог открыт, профиль и адрес не меняются.
    expect(currentPath(router), '/profile');
    expect(find.byType(ProfileScreen), findsOneWidget);
  });

  testWidgets('«Отмена» закрывает диалог и оставляет профиль', (tester) async {
    final router = await _openLogoutDialog(tester);

    await tester.tap(_dialogButton('Отмена'));
    await tester.pumpAndSettle();

    _expectStillInProfile(router);
  });

  testWidgets('тап мимо диалога (результат null) не выходит', (tester) async {
    final router = await _openLogoutDialog(tester);

    // Угол экрана — затемнённый фон за диалогом.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    _expectStillInProfile(router);
  });

  testWidgets('системное «Назад» закрывает только диалог', (tester) async {
    final router = await _openLogoutDialog(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    _expectStillInProfile(router);
  });

  testWidgets('подтверждение открывает вход и убирает оболочку из стека', (
    tester,
  ) async {
    final router = await _openLogoutDialog(tester);

    await tester.tap(_dialogButton('Выйти'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(currentPath(router), '/login');
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.byType(HomeShell), findsNothing);
    expect(find.byType(ProfileScreen), findsNothing);
    expect(router.canPop(), isFalse);
  });

  testWidgets('профиль и диалог выхода без overflow на узком экране', (
    tester,
  ) async {
    useNarrowScreenWithKeyboard(tester);
    await pumpScreen(tester, const ProfileScreen());

    final button = find.widgetWithText(OutlinedButton, 'Выйти');
    await tester.scrollUntilVisible(button, 200);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
