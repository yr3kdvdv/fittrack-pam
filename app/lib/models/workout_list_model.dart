import 'package:flutter/foundation.dart';

import '../data/result.dart';
import '../data/workout_repository.dart';
import '../data/workout_session.dart';
import 'safe_notifier.dart';
import 'workouts_model.dart';

/// Что сейчас показывает экран дневника: страницы серверного поиска.
///
/// Отдельно от WorkoutsModel намеренно: badge, статистика и профиль
/// считают ВСЕ тренировки и не должны сужаться поиском или первой
/// страницей. Эта модель отвечает только за видимый список.
class WorkoutListModel extends ChangeNotifier with SafeNotifier {
  WorkoutListModel(this._repository, this._workouts, {this.pageSize = 20}) {
    _seenRevision = _workouts.revision;
    _knownIds = _idsOf(_workouts.sessions);
    _workouts.addListener(_onWorkoutsChanged);
  }

  final WorkoutRepository _repository;
  final WorkoutsModel _workouts;
  final int pageSize;

  String _query = '';
  List<WorkoutSession> _items = const [];

  /// Последняя загруженная страница; 0 — ещё ни одной.
  int _page = 0;
  bool _hasMore = false;
  bool _loaded = false;

  /// Грузится первая страница по запросу пользователя (новый поиск,
  /// «Обновить», retry) — экран показывает индикатор.
  bool _loading = false;

  /// Тихо перезапрашивается первая страница после мутации: список остаётся
  /// на экране.
  bool _refreshing = false;

  /// Грузится следующая страница.
  bool _loadingMore = false;

  String? _error;

  /// Ошибка случилась на следующей странице: retry догружает её же.
  bool _errorOnMore = false;

  /// Номер «поколения» запроса. Новый поиск, обновление и мутация
  /// увеличивают его, и ответы старых запросов отбрасываются: страница
  /// прежнего поиска не попадёт в новый список.
  int _generation = 0;

  late int _seenRevision;

  /// id полного дневника на прошлом извещении: по разнице видно, что
  /// именно удалено, даже если полный список загружен не целиком.
  late Set<String> _knownIds;

  String get query => _query;
  List<WorkoutSession> get items => List.unmodifiable(_items);
  bool get hasMore => _hasMore;
  bool get hasData => _loaded;
  bool get isLoading => _loading;
  bool get isLoadingMore => _loadingMore;
  String? get error => _error;

  /// Ошибка следующей страницы: показанные страницы остаются на экране.
  bool get errorOnMore => _error != null && _errorOnMore;

  /// Первая страница текущего поиска («Обновить», retry, первый показ).
  Future<void> load() => _loadFirst(clear: false, visible: true);

  /// Новый поисковый запрос — серверный, с первой страницы. Тот же запрос
  /// повторно не отправляется, если список уже загружен без ошибки.
  Future<void> search(String text) async {
    final query = text.trim();
    if (query == _query && _loaded && _error == null) return;
    _query = query;
    await _loadFirst(clear: true, visible: true);
  }

  /// Следующая страница. Повторный вызов, пока страница в пути, и вызов
  /// во время загрузки первой страницы ничего не делают: дубля не будет.
  Future<void> loadMore() async {
    if (_loading || _refreshing || _loadingMore || !_hasMore) return;
    _loadingMore = true;
    _error = null;
    notifyListeners();
    await _fetch(_page + 1, _generation);
  }

  /// Повтор после ошибки с тем же поиском: упавшую следующую страницу
  /// догружает, иначе перезапрашивает первую.
  Future<void> retry() => errorOnMore ? loadMore() : load();

  Future<void> _loadFirst({required bool clear, required bool visible}) async {
    final generation = ++_generation;
    _loading = visible;
    _refreshing = !visible;
    _loadingMore = false;
    _error = null;
    if (clear) {
      _items = const [];
      _loaded = false;
      _hasMore = false;
    }
    notifyListeners();
    await _fetch(1, generation);
  }

  Future<void> _fetch(int page, int generation) async {
    final result = await _repository.fetchAll(
      page: page,
      limit: pageSize,
      search: _query.isEmpty ? null : _query,
    );
    // Модель уничтожена (выход) или запрос устарел: его место занял новый.
    if (isDisposed || generation != _generation) return;
    switch (result) {
      case Ok(:final value):
        if (page == 1) {
          _items = value;
        } else {
          // Если между страницами на сервере появилась запись, сдвиг
          // повторил бы последнюю тренировку прошлой страницы: пропускаем
          // уже показанные id.
          final shown = {for (final s in _items) s.id};
          _items = [..._items, ...value.where((s) => !shown.contains(s.id))];
        }
        _page = page;
        // Неполная страница — последняя.
        _hasMore = value.length == pageSize;
        _loaded = true;
        _error = null;
        _errorOnMore = false;
      case Err(:final msg):
        _error = msg;
        _errorOnMore = page > 1;
    }
    _loading = false;
    _refreshing = false;
    _loadingMore = false;
    notifyListeners();
  }

  /// Удаление из списка (свайп): запрос идёт через WorkoutsModel, чтобы
  /// badge и статистика тоже узнали. При успехе карточка исчезает сразу,
  /// ещё до ответа обновлённой страницы — этого требует Dismissible.
  Future<String?> remove(String id) async {
    final error = await _workouts.remove(id);
    if (error == null && !isDisposed) {
      _items = [
        for (final s in _items)
          if (s.id != id) s,
      ];
      notifyListeners();
    }
    return error;
  }

  /// Мутация на любом экране (форма, свайп). Сначала синхронно убираем
  /// удалённые и подменяем изменённые записи, затем перезапрашиваем первую
  /// страницу: только сервер знает, куда встанет новая или изменённая
  /// тренировка и подходит ли она под поиск. Загрузка, которая летела до
  /// мутации, устаревает и отбрасывается.
  void _onWorkoutsChanged() {
    final current = _idsOf(_workouts.sessions);
    final removed = _knownIds.difference(current);
    _knownIds = current;
    if (_workouts.revision == _seenRevision) return;
    _seenRevision = _workouts.revision;
    _items = [
      for (final s in _items)
        if (!removed.contains(s.id)) _workouts.byId(s.id) ?? s,
    ];
    notifyListeners();
    _loadFirst(clear: false, visible: false);
  }

  static Set<String> _idsOf(List<WorkoutSession> sessions) => {
    for (final s in sessions) s.id,
  };

  @override
  void dispose() {
    _workouts.removeListener(_onWorkoutsChanged);
    super.dispose();
  }
}
