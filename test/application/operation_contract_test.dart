import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/application/contract_projection.dart';
import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/application/operation_http.dart';
import 'package:harpy/src/routing/router.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

void main() {
  final principal = VerifiedPrincipal(
    subject: 'alice',
    issuer: 'https://identity.example',
    tenantId: 'support',
  );
  late Router router;
  late HttpOperationRegistry registry;
  late HttpOperationBinding<Map<String, Object?>, Map<String, Object?>> binding;
  late int writes;

  setUp(() {
    writes = 0;
    router = Router();
    registry = HttpOperationRegistry();
    final schema = OperationSchema({
      'id': OperationField(OperationFieldKind.integer, required: true),
      'compact': OperationField(OperationFieldKind.boolean),
      'label': OperationField(
        OperationFieldKind.text,
        maxLength: 12,
        nullable: true,
      ),
      'details': OperationField(
        OperationFieldKind.object,
        properties: OperationSchema({
          'flags': OperationField(
            OperationFieldKind.array,
            nullable: true,
            items: OperationField(
              OperationFieldKind.object,
              nullable: true,
              properties: OperationSchema({
                'active': OperationField(OperationFieldKind.boolean),
              }),
            ),
          ),
        }),
      ),
    });
    final operation =
        ApplicationOperation<Map<String, Object?>, Map<String, Object?>>(
          id: 'tickets.edit',
          version: 1,
          input: schema,
          output: schema,
          decode: (value) => value,
          authorize: (context) => context.principal?.tenantId == 'support',
          execute: (_, values) {
            writes++;
            if (values['label'] == 'internal') {
              throw StateError('private-db-password');
            }
            return values;
          },
          encode: (value) => value,
        );
    binding = HttpOperationBinding(
      operation: operation,
      method: 'PATCH',
      path: '/tickets/:id',
      queryFields: ['compact'],
      resolveIdentity: (request) =>
          request.headers['authorization'] == 'Bearer verified'
          ? principal
          : null,
    );
    registry.register(router, binding);
  });

  test('serializes a versioned diagnostic with bounded field issues', () {
    final problem = OperationProblem(
      'input.invalid',
      422,
      'Invalid input',
      issues: List.generate(
        25,
        (index) => FieldIssue('field.invalid', '/$index'),
      ),
    );

    expect(problem.toDiagnostic('correlation-fixture'), {
      'schemaVersion': 1,
      'error': {
        'type': 'urn:harpy:problem:input.invalid',
        'title': 'Invalid input',
        'status': 422,
        'code': 'input.invalid',
        'correlationId': 'correlation-fixture',
        'errors': [
          for (var index = 0; index < 24; index++)
            {'code': 'field.invalid', 'path': '/$index'},
        ],
      },
    });
  });

  test('HTTP safe methods require an explicitly reviewed read operation', () {
    ApplicationOperation<Map<String, Object?>, Map<String, Object?>> status({
      OperationEffect effect = OperationEffect.mutation,
    }) => ApplicationOperation(
      id: 'tickets.status',
      version: 1,
      input: OperationSchema({}),
      output: OperationSchema({}),
      requiresPrincipal: false,
      effect: effect,
      decode: (input) => input,
      execute: (_, input) => input,
      encode: (output) => output,
    );
    expect(
      () => HttpOperationBinding(
        operation: status(),
        method: 'GET',
        path: '/status',
      ),
      throwsA(isA<OperationProblem>()),
    );
    final read = HttpOperationBinding(
      operation: status(effect: OperationEffect.readOnly),
      method: 'GET',
      path: '/status',
    );
    expect(read.operation.readOnly, isTrue);
  });

  Future<shelf.Response> request(
    String path,
    String body, {
    bool authenticated = true,
  }) async => router.toHandler()(
    shelf.Request(
      'PATCH',
      Uri.parse('https://app.example$path'),
      body: body,
      headers: {
        'content-type': 'application/json',
        if (authenticated) 'authorization': 'Bearer verified',
      },
    ),
  );

  test(
    'HTTP and direct invocation preserve omitted, null, and empty values',
    () async {
      for (final values in [
        {'id': 2, 'compact': true},
        {'id': 2, 'compact': true, 'label': null},
        {'id': 2, 'compact': true, 'label': ''},
      ]) {
        final body = Map.of(values)
          ..removeWhere((key, _) => key == 'id' || key == 'compact');
        final response = await request(
          '/tickets/2?compact=true',
          jsonEncode(body),
        );
        expect(response.statusCode, 200);
        final direct = await binding.operation.invoke(
          values,
          principal: principal,
        );
        expect(jsonDecode(await response.readAsString()), direct);
        expect(direct, values);
      }
      expect(writes, 6);
    },
  );

  test(
    'prevents ambiguity, rejects mass assignment and redacts exception output',
    () async {
      expect(
        (await request('/tickets/2', '{}', authenticated: false)).statusCode,
        401,
      );
      expect(
        (await request(
          '/tickets/2?compact=true&compact=false',
          '{}',
        )).statusCode,
        422,
      );
      expect(
        (await request(
          '/tickets/2',
          r'{"details":{"flags":[], "fl\u0061gs":[]}}',
        )).statusCode,
        400,
      );
      expect(
        (await request('/tickets/2', '{"label":"x","id":3}')).statusCode,
        422,
      );
      final bad = await request(
        '/tickets/2',
        '{"tenant_with_secret":"example","label":"123456789012345"}',
      );
      final badBody = await bad.readAsString();
      expect(bad.statusCode, 422);
      expect(
        bad.headers['content-type'],
        startsWith('application/problem+json'),
      );
      expect(badBody, contains('field.too_long'));
      expect(badBody, isNot(contains('tenant_with_secret')));
      expect(writes, 0);
      final failure = await request('/tickets/2', '{"label":"internal"}');
      final failureBody = await failure.readAsString();
      expect(failure.statusCode, 500);
      expect(failureBody, contains('operation.failed'));
      expect(failureBody, isNot(contains('private-db-password')));
    },
  );

  test(
    'reports legacy routes and exports stable, compilable clients',
    () async {
      router.get('/health', (_, response) => response.text('ok'));
      expect(registry.undocumentedRoutes(router), [
        {
          'code': 'contract.undocumented_route',
          'method': 'GET',
          'path': '/health',
        },
      ]);
      final projection = OperationContractProjection(
        registry.bindings,
        title: 'Help Desk',
        version: '1',
      );
      expect(projection.openApi()['openapi'], '3.1.1');
      expect(projection.digest, hasLength(64));
      expect(
        projection.schemaBundle()[r'$defs'],
        contains('tickets.edit.input'),
      );
      expect(projection.openApi()['paths'], contains('/tickets/{id}'));
      expect(projection.breakingChanges(projection), isEmpty);

      final temp = await Directory.systemTemp.createTemp(
        'harpy-projection-test',
      );
      addTearDown(() => temp.delete(recursive: true));
      final client = File('${temp.path}/client.dart')
        ..writeAsStringSync(projection.dartClient());
      final check = File('${temp.path}/check.dart')
        ..writeAsStringSync(r'''
import 'client.dart';

Future<void> main() async {
  final client = HarpyClient(Uri.parse('https://app.example'), (method, uri, headers, body) async {
    if (method != 'PATCH' ||
        uri.toString() != 'https://app.example/tickets/2?compact=true' ||
        headers['authorization'] != 'Bearer test' ||
        body != '{"label":null}') {
      throw StateError('Unexpected wire payload: $method $uri $headers $body');
    }
    return (statusCode: 200, body: '{"id":2,"compact":true,"label":null}');
  }, bearerToken: 'test');
  final result = await client.call_tickets$edit(const Harpy_tickets$edit_Input(
    field_id: 2,
    field_compact: HarpyField(true),
    field_label: HarpyField<String?>(null),
  ));
  if (result.field_id != 2 || result.field_label == null) {
    throw StateError('Unexpected result values');
  }
}
''');
      final result = await Process.run(Platform.resolvedExecutable, [
        check.path,
      ]);
      expect(result.exitCode, 0, reason: '${client.path}: ${result.stderr}');
      expect(
        projection.typeScriptClient(),
        contains(r'async call_tickets$edit'),
      );
      final ts = File('${temp.path}/client.mts')
        ..writeAsStringSync(projection.typeScriptClient());
      if (await _hasNodeTypeStrip()) {
        final nodeCheck = File('${temp.path}/check.mts')
          ..writeAsStringSync(r'''
import { HarpyClient } from './client.mts';

const client = new HarpyClient('https://app.example', async (url, init) => {
  if (String(url) !== 'https://app.example/tickets/2?compact=true' ||
      init?.method !== 'PATCH' ||
      new Headers(init.headers).get('authorization') !== 'Bearer test' ||
      init.body !== '{"label":null}') {
    throw new Error('Unexpected wire payload');
  }
  return Response.json({id: 2, compact: true, label: null});
}, 'test');
const result = await client.call_tickets$edit({id: 2, compact: true, label: null});
if (result.id !== 2 || result.label !== null) throw new Error('Unexpected result');
''');
        final result = await Process.run('node', [nodeCheck.path]);
        expect(result.exitCode, 0, reason: '${ts.path}: ${result.stderr}');
      }
    },
  );
}

Future<bool> _hasNodeTypeStrip() async {
  try {
    final version = await Process.run('node', ['--version']);
    final major = RegExp('^v([0-9]+)').firstMatch(version.stdout as String)?[1];
    return (int.tryParse(major ?? '') ?? 0) >= 23;
  } on ProcessException {
    return false;
  }
}
