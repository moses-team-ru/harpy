import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/observability/http_tracing.dart';

/// Explicit OTLP/HTTP JSON sink for bounded batches of Harpy request spans.
final class OtlpHttpTraces {
  /// Configures a fixed HTTPS collector URL, such as an OTLP /v1/traces endpoint.
  OtlpHttpTraces({
    required this.endpoint,
    required this.serviceName,
    this.timeout = const Duration(seconds: 5),
    this.authorization,
  }) {
    if (endpoint.scheme != 'https' ||
        endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment ||
        serviceName.trim().isEmpty ||
        serviceName.length > 128 ||
        timeout <= Duration.zero) {
      throw ArgumentError('Invalid OTLP collector configuration.');
    }
  }

  /// Opt-in trusted collector endpoint.
  final Uri endpoint;

  /// Static resource identity.
  final String serviceName;

  /// Request-wide transport deadline.
  final Duration timeout;

  /// Optional credentials for the configured collector.
  final String? authorization;

  /// Sends a single bounded batch. Transport errors propagate without retries.
  Future<void> export(Iterable<HarpyHttpSpan> batch) async {
    final spans = batch.take(257).toList(growable: false);
    if (spans.isEmpty) return;
    if (spans.length > 256) {
      throw ArgumentError('OTLP batch exceeds 256 spans.');
    }
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      await _send(client, spans).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _send(HttpClient client, List<HarpyHttpSpan> spans) async {
    final request = await client.postUrl(endpoint);
    request
      ..followRedirects = false
      ..headers.contentType = ContentType.json;
    if (authorization case final credential?) {
      request.headers.set(HttpHeaders.authorizationHeader, credential);
    }
    request.write(
      jsonEncode({
        'resourceSpans': [
          {
            'resource': {
              'attributes': [_attribute('service.name', serviceName)],
            },
            'scopeSpans': [
              {
                'scope': {'name': 'harpy.http'},
                'spans': [for (final span in spans) _span(span)],
              },
            ],
          },
        ],
      }),
    );
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw const HttpException('OTLP collector declined the trace batch');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 16 * 1024) {
        throw const FormatException('OTLP response exceeded limits');
      }
      bytes.addAll(chunk);
    }
    if (bytes.isEmpty) return;
    final document = jsonDecode(utf8.decode(bytes));
    if (document is! Map<String, Object?>) {
      throw const FormatException('Invalid OTLP response');
    }
    if (document['partialSuccess'] case {'rejectedSpans': final rejected}) {
      if (rejected != 0 && rejected != '0') {
        throw const HttpException('OTLP collector rejected part of the batch');
      }
    }
  }

  Map<String, Object?> _span(HarpyHttpSpan span) {
    final start = span.startedAt.microsecondsSinceEpoch;
    final end = start + span.elapsed.inMicroseconds;
    return {
      'name': span.method,
      'kind': 2,
      'traceId': span.trace.traceId,
      'spanId': span.trace.spanId,
      if (span.trace.parentId case final parent?) 'parentSpanId': parent,
      'startTimeUnixNano': '${start}000',
      'endTimeUnixNano': '${end}000',
      'attributes': [
        _attribute('http.request.method', span.method),
        {
          'key': 'http.response.status_code',
          'value': {'intValue': '${span.statusCode}'},
        },
      ],
      if (span.statusCode >= 500) 'status': {'code': 2},
    };
  }

  Map<String, Object?> _attribute(String key, String value) => {
    'key': key,
    'value': {'stringValue': value},
  };
}
