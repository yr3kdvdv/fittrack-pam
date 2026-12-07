import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Настоящий сервер из ../server для сквозных тестов клиента: свой процесс,
/// временный каталог (свежий app.db), свободный порт localhost.
class LocalServer {
  LocalServer._(this._process, this.port, this.workDir);

  final Process _process;
  final int port;
  final Directory workDir;

  String get baseUrl => 'http://127.0.0.1:$port';

  /// Каталог сервера относительно app/ (flutter test запускается в app/).
  static final serverRoot = Directory('../server').absolute.path;

  /// Сервер готов к запуску: зависимости получены (`dart pub get`).
  static bool get available =>
      File('$serverRoot/.dart_tool/package_config.json').existsSync();

  static Future<LocalServer> start({
    required Directory workDir,
    int? port,
    String jwtSecret = 'client-test-secret-1',
  }) async {
    final chosen = port ?? await _freePort();
    final process = await Process.start(
      'dart',
      [
        '--packages=$serverRoot/.dart_tool/package_config.json',
        '$serverRoot/bin/server.dart',
      ],
      workingDirectory: workDir.path,
      environment: {'PORT': '$chosen', 'JWT_SECRET': jwtSecret},
    );
    final ready = Completer<void>();
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (!ready.isCompleted && line.contains('Backend listening')) {
            ready.complete();
          }
        });
    final errors = StringBuffer();
    process.stderr.transform(utf8.decoder).listen(errors.write);
    unawaited(
      process.exitCode.then((code) {
        if (!ready.isCompleted) {
          ready.completeError(StateError('server exited $code: $errors'));
        }
      }),
    );
    await ready.future.timeout(const Duration(seconds: 60));
    return LocalServer._(process, chosen, workDir);
  }

  Future<void> stop() async {
    _process.kill();
    await _process.exitCode;
  }

  static Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }
}
