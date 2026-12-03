import 'package:harpy/harpy.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

shelf.Request request(String path) =>
    shelf.Request('GET', Uri.parse('http://localhost$path'));

void main() {
  test('nested mounts preserve middleware order and isolate sibling routes',
      () async {
    final calls = <String>[];
    shelf.Middleware record(String name) => (next) => (request) {
          calls.add(name);
          return next(request);
        };

    final leaf = Router()
      ..use(record('leaf'))
      ..get('/items/:id', (request, response) {
        calls.add(request.params['id']!);
        return response.empty();
      });
    final child = Router()
      ..use(record('child'))
      ..mount('/leaf', leaf);
    final root = Router()
      ..use(record('root'))
      ..mount('/child', child)
      ..get('/sibling', (_, response) => response.empty());
    final handler = record('application')(root.toHandler());

    await handler(request('/child/leaf/items/one'));
    expect(calls, ['application', 'root', 'child', 'leaf', 'one']);
    calls.clear();
    await handler(request('/sibling'));
    expect(calls, ['application', 'root']);
    calls.clear();
    expect((await handler(request('/missing'))).statusCode, 404);
    expect(calls, ['application']);
  });

  test('matched middleware can answer without invoking the route', () async {
    final router = Router()
      ..use((_) => (_) => shelf.Response.forbidden('blocked'))
      ..get('/', (_, __) => fail('the route must not run'));
    expect((await router.toHandler()(request('/'))).statusCode, 403);
  });
}
