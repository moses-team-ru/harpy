import 'dart:async';
import 'dart:io';

import 'package:harpy/src/runs/frozen_run_plan.dart';
import 'package:harpy/src/runs/run_events_http.dart';
import 'package:harpy/src/runs/run_store.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  test(
    'protected replay resumes after the given sequence for the same run',
    () async {
      final dir = Directory.systemTemp.createTempSync('harpy-run-replay-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = RunStore(databasePath: '${dir.path}/runs.sqlite');
      addTearDown(store.close);
      const root = '/fixture';
      final run = store.recordUnavailable(
        root,
        FrozenRunPlan.fromResolved({
          'version': 1,
          'revision': 'c' * 40,
          'documents': {'manifest.json': 'a' * 64},
          'checks': {
            'verify': ['dart', 'test'],
          },
          'acceptance': [
            {
              'id': 'check',
              'checks': ['verify'],
            },
          ],
        }),
      );
      final service = RunEventsHttp(
        store: store,
        root: root,
        authorize: (request, _) =>
            request.headers['authorization'] == 'Bearer fixture',
      );
      final uri = Uri.parse('http://localhost/runs/$run/events');
      expect((await service.handle(Request('GET', uri), run)).statusCode, 404);
      final response = await service.handle(
        Request('GET', uri, headers: {'authorization': 'Bearer fixture'}),
        run,
      );
      final content = await response.readAsString();
      expect(content, contains('event: run'));
      expect(content, contains('"runId":"$run"'));
      final lines = content.split('\n');
      final cursor = lines
          .firstWhere((line) => line.startsWith('id: '))
          .substring(4);
      final replay = await service.handle(
        Request(
          'GET',
          uri,
          headers: {'authorization': 'Bearer fixture', 'last-event-id': cursor},
        ),
        run,
      );
      final body = await replay.readAsString();
      expect(body, isNot(contains('id: $cursor\n')));
      expect(body, contains('event: run'));
    },
  );

  test('expired replay releases capacity while a client is paused', () async {
    final dir = Directory.systemTemp.createTempSync('harpy-run-expiry-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = RunStore(databasePath: '${dir.path}/runs.sqlite');
    addTearDown(store.close);
    const root = '/fixture';
    final run = store.recordUnavailable(
      root,
      FrozenRunPlan.fromResolved({
        'version': 1,
        'revision': 'c' * 40,
        'documents': {'manifest.json': 'a' * 64},
        'checks': {
          'verify': ['dart', 'test'],
        },
        'acceptance': [
          {
            'id': 'check',
            'checks': ['verify'],
          },
        ],
      }),
    );
    final service = RunEventsHttp(
      store: store,
      root: root,
      authorize: (_, _) => true,
      maxConcurrent: 1,
      pollInterval: const Duration(milliseconds: 100),
      lifetime: const Duration(milliseconds: 150),
    );
    final uri = Uri.parse('http://localhost/runs/$run/events');
    final response = await service.handle(Request('GET', uri), run);
    late final StreamSubscription<List<int>> subscription;
    final received = Completer<void>();
    subscription = response.read().listen((_) {
      if (received.isCompleted) fail('Expired response delivered a new event');
      subscription.pause();
      received.complete();
    });
    addTearDown(subscription.cancel);
    await received.future;
    expect((await service.handle(Request('GET', uri), run)).statusCode, 503);
    await Future<void>.delayed(const Duration(milliseconds: 180));
    final replay = await service.handle(Request('GET', uri), run);
    expect(replay.statusCode, 200);
    expect(await replay.readAsString(), contains('event: run'));
    subscription.resume();
    await Future<void>.delayed(Duration.zero);
  });
}
