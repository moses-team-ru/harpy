import 'dart:convert';
import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

import '../support/stub_http_client.dart';

void main() {
  final endpoint = Uri.parse('https://collector.example/v1/traces');
  final exporter = OtlpHttpTraces(
    endpoint: endpoint,
    serviceName: 'harpy-test',
    authorization: 'Bearer fixture',
  );
  final trace = HarpyTraceContext.root().child();
  final span = (
    trace: trace,
    method: 'GET',
    statusCode: 503,
    startedAt: DateTime.fromMicrosecondsSinceEpoch(1000, isUtc: true),
    elapsed: const Duration(microseconds: 2),
  );

  Future<void> export(StubHttpClient client, Iterable<HarpyHttpSpan> spans) =>
      HttpOverrides.runZoned(
        () => exporter.export(spans),
        createHttpClient: (_) => client,
      );

  test('OTLP exports the span as a bounded HTTPS JSON POST', () async {
    final client = StubHttpClient(responseBody: '{}');
    await export(client, [span]);

    final request = client.requests.single;
    expect(request.url, endpoint);
    expect(request.followRedirects, isFalse);
    expect(request.contentType!.mimeType, 'application/json');
    expect(request.headers[HttpHeaders.authorizationHeader], 'Bearer fixture');
    expect(jsonDecode(request.body), {
      'resourceSpans': [
        {
          'resource': {
            'attributes': [
              {
                'key': 'service.name',
                'value': {'stringValue': 'harpy-test'},
              },
            ],
          },
          'scopeSpans': [
            {
              'scope': {'name': 'harpy.http'},
              'spans': [
                {
                  'name': 'GET',
                  'kind': 2,
                  'traceId': trace.traceId,
                  'spanId': trace.spanId,
                  'parentSpanId': trace.parentId,
                  'startTimeUnixNano': '1000000',
                  'endTimeUnixNano': '1002000',
                  'attributes': [
                    {
                      'key': 'http.request.method',
                      'value': {'stringValue': 'GET'},
                    },
                    {
                      'key': 'http.response.status_code',
                      'value': {'intValue': '503'},
                    },
                  ],
                  'status': {'code': 2},
                },
              ],
            },
          ],
        },
      ],
    });
    expect(client.closed, isTrue);
  });

  test(
    'OTLP skips empty batches and refuses oversize batches locally',
    () async {
      final client = StubHttpClient();
      await export(client, []);
      await expectLater(
        export(client, List.filled(257, span)),
        throwsArgumentError,
      );
      expect(client.requests, isEmpty);
    },
  );

  test(
    'OTLP rejects insecure collectors and reports partial failures',
    () async {
      expect(
        () => OtlpHttpTraces(
          endpoint: Uri.parse('http://collector.example/v1/traces'),
          serviceName: 'harpy-test',
        ),
        throwsArgumentError,
      );
      final client = StubHttpClient(
        responseBody: '{"partialSuccess":{"rejectedSpans":"1"}}',
      );
      await expectLater(export(client, [span]), throwsA(isA<HttpException>()));
      expect(client.closed, isTrue);
    },
  );
}
