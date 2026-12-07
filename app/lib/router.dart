import 'package:go_router/go_router.dart';

import 'auth/auth_session.dart';
import 'screens/exercise_detail_screen.dart';
import 'screens/exercises_screen.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/stats_screen.dart';
import 'screens/workout_edit_screen.dart';
import 'screens/workouts_screen.dart';

/// Фабрика карты маршрутов. Приложение создаёт роутер один раз в main
/// (а не в build: иначе каждая перестройка сбрасывала бы стек); тесты —
/// свой экземпляр, чтобы начинать с чистого стека и любого адреса.
///
/// Роутер слушает [session]: вход, выход и 401 сразу пересчитывают
/// redirect, поэтому ни экранам, ни repositories не нужно знать о навигации.
GoRouter createRouter({
  required AuthSession session,
  String initialLocation = '/login',
}) {
  return GoRouter(
    initialLocation: initialLocation,
    refreshListenable: session,
    redirect: (context, state) {
      final atLogin = state.matchedLocation == '/login';
      // Без токена открыт только вход: защищённый адрес ведёт на него.
      if (!session.isSignedIn) return atLogin ? null : '/login';
      // С токеном вход не нужен: после входа или при старте с сохранённым
      // JWT — в каталог. Возврат на вход «Назад» невозможен: redirect
      // заменяет адрес, а не добавляет его в стек.
      if (atLogin) return '/exercises';
      return null;
    },
    routes: [
      // Вход вне оболочки: на нём нет нижней панели.
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      // indexedStack держит все четыре вкладки в дереве: у каждой свой
      // Navigator, поэтому стек и прокрутка сохраняются при переключении.
      // Порядок веток совпадает с порядком кнопок нижней панели.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            HomeShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/exercises',
                builder: (context, state) => const ExercisesScreen(),
                routes: [
                  GoRoute(
                    path: ':id',
                    // В адресе только id; экран сам находит упражнение в модели.
                    builder: (context, state) => ExerciseDetailScreen(
                      exerciseId: state.pathParameters['id']!,
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/workouts',
                builder: (context, state) => const WorkoutsScreen(),
                routes: [
                  // new — отдельный адрес: редактирование требует сегмент
                  // /edit, поэтому «new» никогда не попадает в параметр id.
                  GoRoute(
                    path: 'new',
                    builder: (context, state) => const WorkoutEditScreen(),
                  ),
                  GoRoute(
                    path: ':id/edit',
                    builder: (context, state) => WorkoutEditScreen(
                      sessionId: state.pathParameters['id'],
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/stats',
                builder: (context, state) => const StatsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => const ProfileScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
