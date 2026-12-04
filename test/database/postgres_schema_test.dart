import 'dart:convert';
import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

Map<String, Object?> snapshot({
  required String status,
  required Map<String, Object?> columns,
}) => {
  'version': 1,
  'engine': 'postgresql',
  'schemas': {
    'application': {
      'status': status,
      'relations': {
        'tickets': {
          'kind': 'table',
          'columns': columns,
          'keys': <String, Object?>{},
          'indexes': <String, Object?>{},
        },
      },
    },
  },
};

void main() {
  test('flags removed columns and narrowing without executing a migration', () {
    final report = comparePostgresSchemas(
      snapshot(
        status: 'complete',
        columns: {
          'obsolete': {'type': 'text', 'nullable': true},
          'title': {'type': 'character varying(120)', 'nullable': true},
        },
      ),
      snapshot(
        status: 'complete',
        columns: {
          'title': {'type': 'character varying(80)', 'nullable': true},
        },
      ),
    );
    expect(report['changes'], [
      {
        'change': 'columnRemoved',
        'path': ['application', 'tickets', 'obsolete'],
        'potentialDataLoss': true,
      },
      {
        'change': 'columnChanged',
        'path': ['application', 'tickets', 'title'],
        'potentialDataLoss': true,
      },
    ]);
  });

  test('does not infer relation removal from reduced visibility', () {
    final before = snapshot(status: 'complete', columns: {});
    final after = {
      ...before,
      'schemas': {
        'application': {'status': 'partial', 'relations': <String, Object?>{}},
      },
    };
    final report = comparePostgresSchemas(before, after);
    expect(report['changes'], isEmpty);
    expect(report['incompleteSchemas'], ['application']);
  });

  test(
    'rejects unsupported snapshots and sanitizes invalid connection details',
    () async {
      expect(
        () => comparePostgresSchemas({'version': 2}, {}),
        throwsFormatException,
      );
      await expectLater(
        inspectPostgresSchema(
          'postgresql://user:fixture-secret@127.0.0.1/catalog?unsupported=1',
          schemas: ['application'],
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'PostgreSQL metadata unavailable. Check the URI, TLS, connectivity, and permissions.',
          ),
        ),
      );
    },
  );

  final uri = Platform.environment['HARPY_TEST_POSTGRES_SCHEMA_DSN'];
  test(
    'reads scoped PostgreSQL catalog metadata with a restricted role',
    () async {
      final result = await inspectPostgresSchema(
        uri!,
        schemas: [
          'harpy_catalog_private',
          'harpy_catalog',
          'harpy_catalog_partial',
        ],
      );
      final serialized = jsonEncode(result);
      expect(serialized, contains('PRIMARY KEY (tenant_id, id)'));
      expect(serialized, contains('FOREIGN KEY (tenant_id, team_id)'));
      expect(serialized, contains('"referencedRelation":"teams"'));
      expect(
        serialized,
        contains('"referencedColumns":["tenant_id","team_id"]'),
      );
      expect(serialized, contains('tickets_team'));
      expect(serialized, contains('ticket_ids'));
      expect(serialized, contains('character varying(120)'));
      expect(
        serialized,
        contains('"harpy_catalog_partial":{"status":"partial"'),
      );
      expect(
        serialized,
        contains('"harpy_catalog_private":{"status":"unavailable"'),
      );
      expect(serialized, isNot(contains('withheld')));
      expect(serialized, isNot(contains('SYNTHETIC_ROW_NOT_METADATA')));
      expect(
        await inspectPostgresSchema(
          uri,
          schemas: [
            'harpy_catalog_partial',
            'harpy_catalog_private',
            'harpy_catalog',
          ],
        ),
        result,
      );
    },
    skip: uri == null
        ? 'Requires the disposable PostgreSQL fixture and its reader URI.'
        : null,
  );
}
