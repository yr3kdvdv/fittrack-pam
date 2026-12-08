import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/exercises_model.dart';
import '../models/workout_list_model.dart';
import '../models/workouts_model.dart';
import '../widgets/confirm_delete_dialog.dart';
import '../widgets/error_view.dart';
import '../widgets/session_card.dart';

/// Дневник тренировок. Видимый список — страницы серверного поиска из
/// WorkoutListModel, сначала самые новые; названия упражнений — из
/// ExercisesModel. Весь дневник (WorkoutsModel) по-прежнему питает badge,
/// статистику и форму, поэтому экран ждёт и показывает ошибку любой из
/// моделей, как на L4.
class WorkoutsScreen extends StatefulWidget {
  const WorkoutsScreen({super.key});

  @override
  State<WorkoutsScreen> createState() => _WorkoutsScreenState();
}

class _WorkoutsScreenState extends State<WorkoutsScreen> {
  /// Свой контроллер: текст поиска виден и во время загрузки и ошибки,
  /// а «Повторить» повторяет тот же поиск.
  final _searchController = TextEditingController();

  /// Пауза после последней буквы, прежде чем спросить сервер: без неё
  /// каждая буква отправляла бы отдельный запрос.
  static const _searchDebounce = Duration(milliseconds: 400);
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    // Экран создаётся заново (например, после выхода и входа), а модель
    // могла хранить прежний запрос.
    _searchController.text = context.read<WorkoutListModel>().query;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String text) {
    // Кнопка очистки появляется и исчезает вместе с текстом.
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(_searchDebounce, () => _search(text));
  }

  void _search(String text) {
    _debounce?.cancel();
    context.read<WorkoutListModel>().search(text);
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {});
    _search('');
  }

  /// Retry и «Обновить»: перезапросить видимый список с тем же поиском,
  /// весь дневник и каталог.
  void _reload() {
    context.read<WorkoutListModel>().retry();
    context.read<WorkoutsModel>().load();
    context.read<ExercisesModel>().load();
  }

  /// Диалог → запрос → ответ. true только при успехе: при отмене, null
  /// или ошибке сервера карточка возвращается на место.
  Future<bool> _confirmAndRemove(String id) async {
    final ok = await confirmDeleteWorkout(context);
    if (ok != true || !mounted) return false;
    final error = await context.read<WorkoutListModel>().remove(id);
    if (!mounted) return false;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error ?? 'Тренировка удалена')));
    return error == null;
  }

  @override
  Widget build(BuildContext context) {
    final list = context.watch<WorkoutListModel>();
    final workouts = context.watch<WorkoutsModel>();
    final exercises = context.watch<ExercisesModel>();
    final firstPageError = list.errorOnMore ? null : list.error;

    final Widget body;
    if (list.isLoading || workouts.isLoading || exercises.isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (firstPageError ?? workouts.error ?? exercises.error
        case final error?) {
      body = ErrorView(message: error, onRetry: _reload);
    } else if (list.items.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            list.query.isEmpty
                ? 'Пока нет тренировок. Добавьте первую кнопкой ниже.'
                : 'По запросу «${list.query}» ничего не найдено',
            textAlign: TextAlign.center,
          ),
        ),
      );
    } else {
      final sessions = list.items;
      body = ListView.separated(
        // Нижний отступ, чтобы кнопка не закрывала последнюю карточку.
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        // Последний элемент — подвал: «Показать ещё», загрузка или ошибка
        // следующей страницы.
        itemCount: sessions.length + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, index) {
          if (index == sessions.length) return _ListFooter(list: list);
          final session = sessions[index];
          return Dismissible(
            // Идентичность из данных, а не UniqueKey и не индекс: при
            // вставке и удалении Flutter сопоставляет карточки по id.
            key: ValueKey(session.id),
            direction: DismissDirection.endToStart,
            background: const _DeleteBackground(),
            // Карточка уходит, только когда сервер подтвердил удаление.
            confirmDismiss: (_) => _confirmAndRemove(session.id),
            child: SessionCard(
              session: session,
              exerciseNames: [
                for (final id in session.exerciseIds)
                  exercises.byId(id)?.name ?? 'Упражнение удалено из каталога',
              ],
              // В адрес передаётся только id; форма сама найдёт сессию.
              onTap: () => context.push('/workouts/${session.id}/edit'),
            ),
          );
        },
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Дневник'),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            onPressed: _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: SearchBar(
              controller: _searchController,
              hintText: 'Поиск по заметкам и упражнениям',
              leading: const Icon(Icons.search),
              trailing: [
                if (_searchController.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Очистить поиск',
                    onPressed: _clearSearch,
                    icon: const Icon(Icons.close),
                  ),
              ],
              elevation: const WidgetStatePropertyAll(0),
              textInputAction: TextInputAction.search,
              onChanged: _onSearchChanged,
              // Enter ищет сразу, не дожидаясь паузы.
              onSubmitted: _search,
            ),
          ),
          Expanded(child: body),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/workouts/new'),
        icon: const Icon(Icons.add),
        label: const Text('Новая тренировка'),
      ),
    );
  }
}

/// Конец списка: следующая страница по кнопке, её загрузка или ошибка.
class _ListFooter extends StatelessWidget {
  const _ListFooter({required this.list});

  final WorkoutListModel list;

  @override
  Widget build(BuildContext context) {
    if (list.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (list.errorOnMore) {
      return ErrorView(message: list.error!, onRetry: list.retry);
    }
    if (list.hasMore) {
      return Center(
        child: OutlinedButton.icon(
          onPressed: list.loadMore,
          icon: const Icon(Icons.expand_more),
          label: const Text('Показать ещё'),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Красный фон под карточкой при свайпе влево.
class _DeleteBackground extends StatelessWidget {
  const _DeleteBackground();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Icon(
            Icons.delete_outline,
            color: colorScheme.onErrorContainer,
          ),
        ),
      ),
    );
  }
}
