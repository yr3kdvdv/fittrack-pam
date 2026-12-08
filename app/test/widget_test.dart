import 'package:fittrack/main.dart';
import 'package:fittrack/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  test('тема FitTrack — Material 3 с палитрой из seed-цвета домена', () {
    final theme = buildFitTrackTheme();
    final expected = ColorScheme.fromSeed(seedColor: fitTrackSeedColor);

    expect(theme.useMaterial3, isTrue);
    expect(theme.colorScheme.primary, expected.primary);
    expect(theme.colorScheme.primaryContainer, expected.primaryContainer);
  });

  testWidgets('приложение применяет тему FitTrack', (tester) async {
    await pumpApp(tester);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.title, 'FitTrack');
    expect(
      app.theme!.colorScheme.primary,
      buildFitTrackTheme().colorScheme.primary,
    );
  });

  testWidgets('перестройка приложения не создаёт новый роутер, старт /login', (
    tester,
  ) async {
    final backend = TestBackend(signedIn: false);
    final router = backend.router();
    addTearDown(router.dispose);
    await tester.pumpWidget(backend.wrap(FitTrackApp(router: router)));
    await tester.pumpWidget(backend.wrap(FitTrackApp(router: router)));

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    // Роутер создаётся один раз в main, а не в build: стек не сбрасывается.
    expect(app.routerConfig, same(router));
    expect(currentPath(router), '/login');
  });
}
