import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth/auth_repository.dart';
import 'auth/auth_session.dart';
import 'auth/token_store.dart';
import 'data/api/api_client.dart';
import 'data/api/api_config.dart';
import 'data/exercise_repository.dart';
import 'data/http_exercise_repository.dart';
import 'data/http_profile_repository.dart';
import 'data/http_workout_repository.dart';
import 'data/profile_repository.dart';
import 'data/workout_repository.dart';
import 'models/exercises_model.dart';
import 'models/profile_model.dart';
import 'models/workout_list_model.dart';
import 'models/workouts_model.dart';
import 'router.dart';
import 'theme.dart';

/// Корень композиции: ЗДЕСЬ (и только здесь) выбирается источник данных.
/// Асинхронный старт: до первого кадра читается сохранённый JWT, чтобы
/// сразу открыть вход или каталог, без мигания чужого экрана.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = PrefsTokenStore(await SharedPreferences.getInstance());

  final api = ApiClient(baseUrl: apiBaseUrl);
  final session = AuthSession(
    store: store,
    repository: HttpAuthRepository(api),
    // Сохранённый JWT принимается как есть. Если сервер его уже не
    // признаёт, первый же запрос получит 401 и вернёт на вход.
    token: await store.read(),
  );
  // Клиент берёт токен из сессии и сообщает ей о 401.
  api.credentials = session;

  // Единственное место, где выбран источник данных: http-реализации тех же
  // интерфейсов L4. Экраны и модели об этой замене не знают.
  runApp(
    FitTrackProviders(
      session: session,
      workouts: HttpWorkoutRepository(api),
      exercises: HttpExerciseRepository(api),
      profile: HttpProfileRepository(api),
      child: FitTrackApp(router: createRouter(session: session)),
    ),
  );
}

/// Сессия и модели над роутером: их видят все экраны всех вкладок.
/// Repositories приходят готовыми — тесты подставляют свои экземпляры.
///
/// Модели живут ровно одну сессию: при входе, выходе или 401 создаётся
/// новый набор, а старый уничтожается. Так данные прежнего аккаунта не
/// показываются следующему, а поздние ответы старых запросов попадают в
/// уничтоженную модель и тихо отбрасываются (SafeNotifier).
class FitTrackProviders extends StatefulWidget {
  const FitTrackProviders({
    super.key,
    required this.session,
    required this.workouts,
    required this.exercises,
    required this.profile,
    required this.child,
  });

  final AuthSession session;
  final WorkoutRepository workouts;
  final ExerciseRepository exercises;
  final ProfileRepository profile;
  final Widget child;

  @override
  State<FitTrackProviders> createState() => _FitTrackProvidersState();
}

/// Модели одной сессии.
class _SessionModels {
  _SessionModels(this.workouts, this.list, this.exercises, this.profile);

  /// Весь дневник: badge, статистика, профиль, форма.
  final WorkoutsModel workouts;

  /// Видимые страницы дневника с серверным поиском.
  final WorkoutListModel list;
  final ExercisesModel exercises;
  final ProfileModel profile;

  void load() {
    workouts.load();
    list.load();
    exercises.load();
    profile.load();
  }

  void dispose() {
    // Список подписан на дневник: отписывается первым.
    list.dispose();
    workouts.dispose();
    exercises.dispose();
    profile.dispose();
  }
}

class _FitTrackProvidersState extends State<FitTrackProviders> {
  late _SessionModels _models;
  String? _token;

  @override
  void initState() {
    super.initState();
    _token = widget.session.token;
    _models = _createModels();
    widget.session.addListener(_onSessionChanged);
  }

  _SessionModels _createModels() {
    final workouts = WorkoutsModel(widget.workouts);
    final models = _SessionModels(
      workouts,
      WorkoutListModel(widget.workouts, workouts),
      ExercisesModel(widget.exercises),
      ProfileModel(widget.profile),
    );
    // Без токена грузить нечего: сервер ответил бы 401.
    if (widget.session.isSignedIn) models.load();
    return models;
  }

  void _onSessionChanged() {
    final token = widget.session.token;
    // Сессия извещает и о смене пояснения на входе — модели это не касается.
    if (token == _token) return;
    _token = token;
    final old = _models;
    setState(() => _models = _createModels());
    // Экраны отпишутся от старых моделей при перестройке этого кадра;
    // уничтожаем их после неё.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChanged);
    _models.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        // .value: сессию и модели создаёт и уничтожает этот State, а не
        // Provider; при смене сессии подписанные экраны получат новые.
        ChangeNotifierProvider<AuthSession>.value(value: widget.session),
        ChangeNotifierProvider<WorkoutsModel>.value(value: _models.workouts),
        ChangeNotifierProvider<WorkoutListModel>.value(value: _models.list),
        ChangeNotifierProvider<ExercisesModel>.value(value: _models.exercises),
        ChangeNotifierProvider<ProfileModel>.value(value: _models.profile),
      ],
      child: widget.child,
    );
  }
}

class FitTrackApp extends StatelessWidget {
  const FitTrackApp({super.key, required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'FitTrack',
      debugShowCheckedModeBanner: false,
      theme: buildFitTrackTheme(),
      routerConfig: router,
    );
  }
}
