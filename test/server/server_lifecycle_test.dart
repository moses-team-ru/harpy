import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

void main() {
  test('serve tracks the server and close releases its port', () async {
    final app = Harpy();
    addTearDown(() => app.close(force: true));
    final server = await app.serve(host: '127.0.0.1', port: 0);

    expect(app.isRunning, isTrue);
    final port = server.port;
    await app.close(force: true);
    expect(app.isRunning, isFalse);
    final rebound = await ServerSocket.bind('127.0.0.1', port);
    await rebound.close();
  });

  test('rejects a second start while the first bind is pending', () async {
    final app = Harpy();
    addTearDown(() => app.close(force: true));
    final start = app.serve(host: '127.0.0.1', port: 0);
    await expectLater(
        app.listen(host: '127.0.0.1', port: 8080), throwsStateError);
    await start;
  });

  test('close waits for a pending bind and releases its port', () async {
    final app = Harpy();
    addTearDown(() => app.close(force: true));
    final start = app.serve(host: '127.0.0.1', port: 0);
    final close = app.close(force: true);
    expect(app.close(force: true), same(close));
    final port = (await start).port;
    await close;
    expect(app.isRunning, isFalse);
    final rebound = await ServerSocket.bind('127.0.0.1', port);
    await rebound.close();
  });

  test('a failed bind allows a subsequent start', () async {
    final app = Harpy();
    addTearDown(() => app.close(force: true));
    final occupied = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(occupied.close);

    await expectLater(
      app.listen(host: '127.0.0.1', port: occupied.port),
      throwsA(isA<SocketException>()),
    );
    expect(app.isRunning, isFalse);
    await app.serve(host: '127.0.0.1', port: 0);
    expect(app.isRunning, isTrue);
  });
}
