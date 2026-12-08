// HTTP-проверка endpoints темы на настоящем процессе сервера.
// Запуск из server/: dart test

import 'dart:io';

import 'package:test/test.dart';

import '../tool/fittrack_probe.dart';
import 'support/server_process.dart';

void main() {
  late ServerProcess server;
  late Directory workDir;

  setUp(() async {
    workDir = await Directory.systemTemp.createTemp('fittrack_');
    server = await ServerProcess.start(workDir: workDir);
  });
  tearDown(() async {
    await server.stop();
    await workDir.delete(recursive: true);
  });

  test('probe FitTrack: все проверки PASS', () async {
    final lines = <String>[];
    final failed = await FitTrackProbe(server.baseUrl, log: lines.add).runAll();
    // Вывод без токенов и паролей — его можно сохранять как доказательство.
    print(lines.join('\n'));
    expect(failed, 0, reason: lines.where((l) => l.startsWith('FAIL')).join());
  });

  test('тренировка переживает перезапуск сервера (тот же app.db)', () async {
    var probe = FitTrackProbe(server.baseUrl, log: (_) {});
    final token = await probe.register('restart');
    final created =
        await probe.call('POST', '/workout-sessions', token: token, body: {
      'date': '2026-10-17',
      'durationMin': 40,
      'exerciseIds': [1],
      'notes': 'До перезапуска',
    });
    expect(created.status, 201);

    await server.stop();
    server = await ServerProcess.start(workDir: workDir);
    probe = FitTrackProbe(server.baseUrl, log: (_) {});

    final again = await probe
        .call('GET', '/workout-sessions/${created.map['id']}', token: token);
    expect(again.status, 200);
    expect(again.map['notes'], 'До перезапуска');
    final catalog = await probe.call('GET', '/exercises', token: token);
    // Seed не повторяется при втором старте: каталог не удвоился.
    expect(catalog.map['total'], 10);
  });

  test('после смены JWT_SECRET старый токен получает 401', () async {
    var probe = FitTrackProbe(server.baseUrl, log: (_) {});
    final token = await probe.register('secret');
    expect((await probe.call('GET', '/me', token: token)).status, 200);

    await server.stop();
    server = await ServerProcess.start(
        workDir: workDir, jwtSecret: 'test-secret-rotated');
    probe = FitTrackProbe(server.baseUrl, log: (_) {});

    for (final path in ['/me', '/exercises', '/workout-sessions']) {
      final reply = await probe.call('GET', path, token: token);
      expect(reply.status, 401, reason: path);
      expect(reply.errorCode, 'UNAUTHORIZED', reason: path);
    }
  });
}
