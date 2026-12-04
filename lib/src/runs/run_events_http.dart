import 'dart:async';
import 'dart:convert';

import 'package:harpy/src/runs/run_store.dart';
import 'package:shelf/shelf.dart';

/// Authenticated event replay for one server-configured workspace.
final class RunEventsHttp {
  /// Sets a trusted root and access policy checked on admission and replay.
  ///
  /// The callback must authenticate the request before granting run access.
  RunEventsHttp({
    required this.store,
    required this.root,
    required this.authorize,
    this.maxConcurrent = 16,
    this.pollInterval = const Duration(seconds: 1),
    this.lifetime = const Duration(seconds: 20),
  }) {
    if (maxConcurrent < 1 ||
        pollInterval < const Duration(milliseconds: 100) ||
        lifetime <= pollInterval ||
        lifetime > const Duration(minutes: 1)) {
      throw ArgumentError('Invalid run streaming limits.');
    }
  }

  /// Shared durable state containing the run.
  final RunStore store;

  /// Canonical, trusted workspace root for this endpoint.
  final String root;

  /// Verifies credentials and current authorization for the selected run.
  final FutureOr<bool> Function(Request request, String run) authorize;

  /// Maximum simultaneous event stream reservations.
  final int maxConcurrent;

  /// Refresh interval used when a run has no new events.
  final Duration pollInterval;

  /// Maximum time before the client reconnects and reauthorizes.
  final Duration lifetime;
  int _active = 0;

  /// Replays the requested run with `Last-Event-ID` reconnection support.
  Future<Response> handle(Request request, String run) async {
    if (request.method != 'GET') {
      return Response(405, headers: {'allow': 'GET'});
    }
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(run)) return Response.notFound('');
    final cursor = _cursor(run, request.headers['last-event-id']);
    if (cursor == null) return Response(400);
    if (_active >= maxConcurrent) return Response(503);
    _active++;
    try {
      if (!await _authorized(request, run) || store.status(root, run) == null) {
        _active--;
        return Response.notFound('', headers: {'cache-control': 'no-store'});
      }
    } on Object {
      _active--;
      return Response(503);
    }
    var reserved = true;
    void release() {
      if (reserved) {
        reserved = false;
        _active--;
      }
    }

    // An absolute deadline also covers an unsubscribed or paused consumer.
    final deadline = Timer(lifetime, release);
    Stream<List<int>> replay() async* {
      if (!reserved) return;
      var after = cursor;
      try {
        while (reserved && await _authorized(request, run)) {
          if (!reserved) return;
          final snapshot = store.status(root, run);
          if (snapshot == null) return;
          final page = store.events(root, run, after: after);
          if (page.isEmpty) {
            if (snapshot['finished'] != null &&
                (snapshot['outcome'] != RunOutcome.completed.name ||
                    snapshot['verdict'] != null)) {
              return;
            }
            yield utf8.encode(': keep-alive\n\n');
            await Future<void>.delayed(pollInterval);
            continue;
          }
          for (final event in page) {
            if (!reserved) return;
            final sequence = event['sequence']! as int;
            final time = DateTime.fromMillisecondsSinceEpoch(
              event['time']! as int,
              isUtc: true,
            );
            final envelope = jsonEncode({
              'version': 1,
              'runId': run,
              'seq': sequence,
              'kind': event['kind'],
              'time': time.toIso8601String(),
              'producer': 'harpy-run-store',
              'payload': {if (event['value'] != null) 'value': event['value']},
            });
            after = sequence;
            yield utf8.encode(
              'id: $run:$sequence\nevent: run\ndata: $envelope\n\n',
            );
          }
        }
      } on TimeoutException {
        // Reconnection repeats authorization before receiving more data.
      } finally {
        deadline.cancel();
        release();
      }
    }

    return Response.ok(
      replay(),
      headers: {
        'content-type': 'text/event-stream',
        'cache-control': 'no-store',
        'x-accel-buffering': 'no',
      },
    );
  }

  Future<bool> _authorized(Request request, String run) =>
      Future.sync(() => authorize(request, run)).timeout(pollInterval);

  int? _cursor(String run, String? raw) {
    if (raw == null) return 0;
    if (!raw.startsWith('$run:') || raw.length > run.length + 20) return null;
    final value = int.tryParse(raw.substring(run.length + 1));
    return value != null && value >= 0 ? value : null;
  }
}
