part of 'resource_command.dart';

Map<String, String> _resourceTemplates(_ResourceDefinition definition) {
  final (:name, :fields) = definition;
  final prefix = 'lib/resources/$name';
  final columns = fields.map((field) => '"$field"').join(', ');
  final textFields = fields.map((field) => '"$field" TEXT NOT NULL').join(', ');
  final fieldLiterals = fields.map((field) => "'$field'").join(', ');
  final placeholders = List.filled(fields.length + 2, '?').join(', ');
  final change = 'openspec/changes/add-$name-resource';
  return {
    '$prefix/migration.dart':
        '''
import 'package:harpy/harpy.dart';

/// Creates the $name table for the resource.
final resourceMigration = Migration(
  version: 'resource_$name',
  description: 'Create the $name resource',
  up: (schema) => schema.execute(
    'CREATE TABLE "$name" ('
    '"id" INTEGER PRIMARY KEY, "tenant_id" TEXT NOT NULL, '
    '$textFields)',
  ),
);
''',
    '$prefix/read.dart':
        '''
import 'package:harpy/harpy.dart';

/// Text fields exposed by the resource.
const resourceFields = [$fieldLiterals];

/// A resource record available to the verified tenant.
typedef ResourceRow = ({int id, Map<String, String> fields});

/// Reads a bounded list of records scoped to the verified tenant.
Future<List<ResourceRow>> readResource(Database database, String tenant) async {
  if (tenant.trim().isEmpty) return [];
  final result = await database.query(
    'SELECT "id", $columns FROM "$name" '
    'WHERE "tenant_id" = ? ORDER BY "id" LIMIT 100',
    [tenant],
  );
  return [
    for (final row in result.rows)
      (
        id: row['id'] as int,
        fields: {
          for (final field in resourceFields) field: row[field] as String,
        },
      ),
  ];
}
''',
    '$prefix/view.dart':
        '''
import 'dart:convert';

import 'read.dart';

/// Renders resource fields as escaped HTML text.
String renderResource(List<ResourceRow> rows) {
  final html = StringBuffer(
    '<!doctype html><html lang="en"><meta charset="utf-8">'
    '<title>$name</title><h1>$name</h1>'
    '<table><thead><tr><th scope="col">id</th>',
  );
  for (final field in resourceFields) {
    html
      ..write('<th scope="col">')
      ..write(const HtmlEscape(HtmlEscapeMode.element).convert(field))
      ..write('</th>');
  }
  html.write('</tr></thead><tbody>');
  for (final row in rows) {
    html
      ..write('<tr><td>')
      ..write(row.id)
      ..write('</td>');
    for (final field in resourceFields) {
      html
        ..write('<td>')
        ..write(const HtmlEscape(HtmlEscapeMode.element).convert(row.fields[field]!))
        ..write('</td>');
    }
    html.write('</tr>');
  }
  html.write('</tbody></table></html>');
  return html.toString();
}
''',
    '$prefix/routes.dart':
        '''
import 'dart:async';

import 'package:harpy/harpy.dart';

import 'read.dart';
import 'view.dart';

/// Mounts read-only JSON and HTML routes.
///
/// Resolve the tenant from a verified application identity. Return null when
/// the request is unauthorized.
void mountResource(
  Harpy app,
  Database database, {
  required FutureOr<String?> Function(Request) resolveTenant,
}) {
  Future<List<ResourceRow>?> authorizedRecords(Request request) async {
    final tenant = await resolveTenant(request);
    if (tenant == null || tenant.trim().isEmpty) return null;
    return readResource(database, tenant);
  }

  app
    ..get('/api/$name', (request, response) async {
      final rows = await authorizedRecords(request);
      if (rows == null) return response.empty(statusCode: 401);
      return response.json([
        for (final row in rows) {'id': row.id, ...row.fields},
      ]);
    })
    ..get('/$name', (request, response) async {
      final rows = await authorizedRecords(request);
      if (rows == null) return response.empty(statusCode: 401);
      return response.html(renderResource(rows));
    });
}
''',
    'test/resources/${name}_test.dart':
        '''
import 'dart:convert';
import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

import '../../$prefix/migration.dart';
import '../../$prefix/routes.dart';

void main() {
  test('resource routes scope data to the verified tenant and escape HTML',
      () async {
    final app = Harpy();
    addTearDown(() => app.close(force: true));
    await app.connectToDatabase({'type': 'sqlite'});
    final database = app.database!;
    await (MigrationManager(database.connection)
          ..addMigration(resourceMigration))
        .migrate();

    const insert = 'INSERT INTO "$name" ("id", "tenant_id", $columns) '
        'VALUES ($placeholders)';
    const alpha = '<b>Alpha & follow-up</b>';
    const beta = 'Beta private resource';
    await database.query(insert, [1, 'alpha', ...List.filled(${fields.length}, alpha)]);
    await database.query(insert, [2, 'beta', ...List.filled(${fields.length}, beta)]);

    mountResource(
      app,
      database,
      resolveTenant: (request) => switch (request.headers['x-test-principal']) {
        'alice' => 'alpha',
        'bob' => 'beta',
        _ => null,
      },
    );
    final server = await app.serve(host: '127.0.0.1', port: 0);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    Future<(int, String)> get(String route, [String? principal]) async {
      final request = await client.get('127.0.0.1', server.port, route);
      if (principal != null) request.headers.set('x-test-principal', principal);
      final response = await request.close();
      return (response.statusCode, await utf8.decoder.bind(response).join());
    }

    expect((await get('/api/$name')).\$1, 401);
    expect((await get('/$name')).\$1, 401);

    final (apiStatus, apiBody) = await get('/api/$name', 'alice');
    expect(apiStatus, 200);
    expect(jsonDecode(apiBody), [
      {'id': 1, for (final field in [$fieldLiterals]) field: alpha},
    ]);

    final (htmlStatus, html) = await get('/$name', 'alice');
    expect(htmlStatus, 200);
    expect(html, contains('&lt;b&gt;Alpha &amp; follow-up&lt;/b&gt;'));
    expect(html, isNot(contains(alpha)));
    expect(html, isNot(contains(beta)));

    final (betaApiStatus, betaApiBody) = await get('/api/$name', 'bob');
    expect(betaApiStatus, 200);
    expect(jsonDecode(betaApiBody), [
      {'id': 2, for (final field in [$fieldLiterals]) field: beta},
    ]);
    final (betaStatus, betaHtml) = await get('/$name', 'bob');
    expect(betaStatus, 200);
    expect(betaHtml, contains(beta));
    expect(betaHtml, isNot(contains('Alpha')));
  });
}
''',
    '$change/proposal.md':
        '''
# Add the $name resource

Add a read-only JSON endpoint and HTML view backed by the same tenant-scoped
query. Mount the routes only after configuring the application's verified
identity resolver and applying the generated SQLite migration.
''',
    '$change/specs/$name-resource/spec.md':
        '''
## ADDED Requirements

### Requirement: Display the current tenant's $name records

The resource SHALL expose the declared fields through JSON and HTML.
Both endpoints SHALL require a verified tenant and return only its records.

#### Scenario: The caller belongs to one tenant

- **WHEN** a verified caller requests its resource list
- **THEN** both routes return only records for that tenant
- **AND** the HTML route escapes field values

#### Scenario: The caller has no verified tenant

- **WHEN** an unauthorized caller requests either route
- **THEN** the route responds with HTTP 401
''',
    '$change/tasks.md':
        '''
## 1. Integrate the generated resource

- [ ] Apply the SQLite migration in the application.
- [ ] Mount the routes with the application's verified tenant resolver.
- [ ] Run `dart test test/resources/${name}_test.dart` in a clean checkout.
''',
  };
}
