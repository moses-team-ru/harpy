import 'package:harpy/src/observability/http_tracing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

void main() {
  const traceId = '4bf92f3577b34da6a3ce929d0e0e4736';
  const parent = '00f067aa0ba902b7';
  final uri = Uri.parse('http://localhost/path?state=private-value');

  test(
    'accepts W3C context on a trusted boundary and strips baggage',
    () async {
      final spans = <HarpyHttpSpan>[];
      final outer = traceHttp(onSpan: spans.add, acceptIncomingTrace: true);
      final handler = outer((request) {
        expect(request.headers['baggage'], isNull);
        expect(request.headers['tracestate'], isNull);
        expect(request.headers['traceparent'], isNull);
        final context = HarpyTraceContext.of(request)!;
        expect(context.traceId, traceId);
        expect(context.parentId, parent);
        expect(context.child().parentId, context.spanId);
        return Response.ok('ok');
      });
      await handler(
        Request(
          'GET',
          uri,
          headers: {
            'traceparent': '00-$traceId-$parent-01',
            'baggage': 'private-key=private-value',
            'tracestate': 'external=private-value',
          },
        ),
      );
      expect(spans.single.statusCode, 200);
      expect(spans.single.trace.traceparent, startsWith('00-$traceId-'));
      expect(spans.single.method, 'GET');
    },
  );

  test(
    'sampling stays local and exporter failure preserves the response',
    () async {
      final middleware = traceHttp(
        onSpan: (_) => throw StateError('exporter unavailable'),
      );
      final handler = middleware((request) {
        expect(HarpyTraceContext.of(request)!.parentId, isNull);
        return Response.ok('ok');
      });
      final response = await handler(
        Request('GET', uri, headers: {'traceparent': '00-$traceId-$parent-01'}),
      );
      expect(response.statusCode, 200);
    },
  );

  test('a failed sampler leaves request processing available', () async {
    final handler =
        traceHttp(
          onSpan: (_) => fail('An unsampled request should not be reported'),
          sample: () => throw StateError('sample unavailable'),
        )((request) {
          expect(HarpyTraceContext.of(request)!.sampled, isFalse);
          return Response.ok('ok');
        });
    expect((await handler(Request('GET', uri))).statusCode, 200);
  });
}
