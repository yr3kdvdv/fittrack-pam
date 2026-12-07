/// «Сеть» для тестовых fake repositories: задержка и одна общая авария.
/// До L5 это был MockNetwork приложения; на L5 он живёт только в тестах:
/// приложение ходит в настоящий сервер, а тесты L4 проверяют те же
/// сценарии (загрузка, ошибка, retry) без сервера.
class MockNetwork {
  MockNetwork({this.latency = const Duration(milliseconds: 800)});

  /// Тесты передают Duration.zero или 800 мс, чтобы увидеть «грузится».
  final Duration latency;

  /// Авария: включена → любой вызов любого fake repository проваливается.
  bool simulateError = false;

  static const errorMessage = 'Сервер не отвечает — повторите попытку';

  /// Общий пролог каждого метода fake: ждём, как настоящая сеть, затем
  /// проверяем аварию. true — запрос «упал», метод возвращает Err.
  Future<bool> requestFails() async {
    await Future<void>.delayed(latency);
    return simulateError;
  }
}
