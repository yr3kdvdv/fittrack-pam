// HTTP-проверка endpoints темы на настоящем процессе сервера.
// Запуск из server/: dart test

import 'package:test/test.dart';

import '../tool/fittrack_probe.dart';
import 'support/server_process.dart';

void main() {
  late ServerProcess server;

  setUp(() async => server = await ServerProcess.start());
  tearDown(() async {
    await server.stop();
    await server.workDir.delete(recursive: true);
  });

  test('probe FitTrack: все проверки PASS', () async {
    final lines = <String>[];
    final failed = await FitTrackProbe(server.baseUrl, log: lines.add).runAll();
    // Вывод без токенов и паролей — его можно сохранять как доказательство.
    print(lines.join('\n'));
    expect(failed, 0, reason: lines.where((l) => l.startsWith('FAIL')).join());
  });
}
