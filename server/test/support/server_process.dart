// Настоящий процесс сервера для HTTP-тестов: тот же bin/server.dart, что
// запускает студент, но во временном каталоге (свежий app.db) и на свободном
// порту localhost. Тесты общаются с ним только по HTTP.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class ServerProcess {
  ServerProcess._(this._process, this.port, this.workDir);

  final Process _process;
  final int port;
  final Directory workDir;

  Uri get baseUrl => Uri.parse('http://127.0.0.1:$port');

  /// Запускает сервер в [workDir] (по умолчанию новый временный каталог).
  /// Повторный запуск с тем же каталогом открывает тот же app.db — так
  /// проверяется сохранность данных после перезапуска.
  static Future<ServerProcess> start({
    Directory? workDir,
    String jwtSecret = 'test-secret-1',
  }) async {
    final dir = workDir ?? await Directory.systemTemp.createTemp('fittrack_');
    final port = await _freePort();
    final serverRoot =
        Directory.current.path; // dart test запускается в server/
    final process = await Process.start(
      Platform.resolvedExecutable,
      [
        '--packages=$serverRoot/.dart_tool/package_config.json',
        '$serverRoot/bin/server.dart',
      ],
      workingDirectory: dir.path,
      environment: {'PORT': '$port', 'JWT_SECRET': jwtSecret},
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
    unawaited(process.exitCode.then((code) {
      if (!ready.isCompleted) {
        ready.completeError(StateError('server exited $code: $errors'));
      }
    }));
    await ready.future.timeout(const Duration(seconds: 60));
    return ServerProcess._(process, port, dir);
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
