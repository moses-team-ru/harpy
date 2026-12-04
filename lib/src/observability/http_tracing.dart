import 'dart:async';
import 'dart:math';

import 'package:shelf/shelf.dart';

final _random = Random.secure();
final _traceParent = RegExp(
  r'^([\da-f]{2})-([\da-f]{32})-([\da-f]{16})-([\da-f]{2})(.*)$',
);
final _zeros = RegExp(r'^0+$');

String _id(int bytes) {
  String id;
  do {
    id = List.generate(
      bytes,
      (_) => _random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  } while (_zeros.hasMatch(id));
  return id;
}

/// W3C Trace Context for the active request.
final class HarpyTraceContext {
  HarpyTraceContext._(this.traceId, this.spanId, this.parentId, this.sampled);

  /// Creates a fresh context for work outside a traced request.
  factory HarpyTraceContext.root({bool sampled = false}) =>
      HarpyTraceContext._(_id(16), _id(8), null, sampled);

  static const _contextKey = 'harpy.trace.context';

  /// Globally correlates work across services.
  final String traceId;

  /// Identifies the current span.
  final String spanId;

  /// Identifies the parent span when incoming propagation was accepted.
  final String? parentId;

  /// Indicates that the application selected the trace for export.
  final bool sampled;

  /// Reads tracing context from the safe Shelf request context.
  static HarpyTraceContext? of(Request request) =>
      request.context[_contextKey] as HarpyTraceContext?;

  /// Propagates this span to a trusted downstream service.
  String get traceparent => '00-$traceId-$spanId-${sampled ? '01' : '00'}';

  /// Creates a child span context for a trusted internal operation.
  HarpyTraceContext child() =>
      HarpyTraceContext._(traceId, _id(8), spanId, sampled);
}

/// Transport data suitable for an OpenTelemetry exporter adapter.
typedef HarpyHttpSpan = ({
  HarpyTraceContext trace,
  String method,
  int statusCode,
  DateTime startedAt,
  Duration elapsed,
});

/// Records low-cardinality request spans without payloads or URL attributes.
///
/// Enable propagation only where upstream infrastructure is trusted. Sampling
/// is local policy and never authorizes a request or suppresses audit events.
Middleware traceHttp({
  required FutureOr<void> Function(HarpyHttpSpan) onSpan,
  bool acceptIncomingTrace = false,
  bool Function()? sample,
}) =>
    (next) => (request) async {
      final startedAt = DateTime.now().toUtc();
      final stopwatch = Stopwatch()..start();
      final parent = acceptIncomingTrace
          ? _parse(request.headers['traceparent'])
          : null;
      var sampled = false;
      try {
        sampled = sample?.call() ?? true;
      } on Object {
        // Sampling failures leave the request unsampled.
      }
      final trace = HarpyTraceContext._(
        parent?.traceId ?? _id(16),
        _id(8),
        parent?.parentId,
        sampled,
      );
      const knownMethods = {
        'CONNECT',
        'DELETE',
        'GET',
        'HEAD',
        'OPTIONS',
        'PATCH',
        'POST',
        'PUT',
        'TRACE',
      };
      final method = knownMethods.contains(request.method)
          ? request.method
          : '_OTHER';
      var status = 500;
      try {
        final response = await next(
          request.change(
            context: {HarpyTraceContext._contextKey: trace},
            headers: {'baggage': null, 'tracestate': null, 'traceparent': null},
          ),
        );
        status = response.statusCode;
        return response;
      } finally {
        if (sampled) {
          Future<void>.sync(
            () => onSpan((
              trace: trace,
              method: method,
              statusCode: status,
              startedAt: startedAt,
              elapsed: stopwatch.elapsed,
            )),
          ).ignore();
        }
      }
    };

({String traceId, String parentId})? _parse(String? raw) {
  if (raw == null || raw.length > 256) return null;
  final parts = _traceParent.firstMatch(raw);
  if (parts == null ||
      parts[1] == 'ff' ||
      _zeros.hasMatch(parts[2]!) ||
      _zeros.hasMatch(parts[3]!) ||
      (parts[1] == '00'
          ? parts[5]!.isNotEmpty
          : parts[5]!.isNotEmpty && !parts[5]!.startsWith('-'))) {
    return null;
  }
  return (traceId: parts[2]!, parentId: parts[3]!);
}
