import 'package:collection/collection.dart';
import 'package:harpy/src/database/postgres_read_only.dart';
import 'package:postgres/postgres.dart' as pg;

typedef _Json = Map<String, Object?>;

const _maxCatalogRows = 10000;
const _version = 1;

const _relations = '''
WITH relations AS (
  SELECT r.oid, n.nspname::text AS schema, r.relname::text AS name,
    r.relkind::text AS kind,
    has_table_privilege(r.oid, 'SELECT') AS readable,
    EXISTS (
      SELECT 1 FROM pg_attribute a
      WHERE a.attrelid = r.oid AND a.attnum > 0 AND NOT a.attisdropped
        AND NOT has_column_privilege(r.oid, a.attnum, 'SELECT')
    ) AS hidden_columns
  FROM pg_class r JOIN pg_namespace n ON n.oid = r.relnamespace
  WHERE n.nspname::text = ANY(?::text[])
    AND has_schema_privilege(n.oid, 'USAGE')
    AND r.relkind IN ('r', 'p', 'v', 'm', 'f')
), visible AS (
  SELECT * FROM relations WHERE readable AND NOT hidden_columns
)
''';

/// Captures selected PostgreSQL schemas without reading application rows.
///
/// A schema is unavailable without USAGE and partial when relation metadata
/// is withheld. Connection and catalog errors omit driver messages and DSNs.
Future<Map<String, Object?>> inspectPostgresSchema(
  String connectionUri, {
  required Iterable<String> schemas,
}) async {
  final names = schemas.toSet().toList()..sort();
  if (names.isEmpty ||
      names.length > 16 ||
      names.any(
        (name) =>
            name.isEmpty ||
            name.codeUnits.length > 63 ||
            name.contains('\u0000') ||
            name.startsWith('pg_') ||
            name == 'information_schema',
      )) {
    throw const FormatException('Specify 1–16 application schema names.');
  }

  try {
    return await withReadOnlyPostgres(connectionUri, (session) async {
      await session.execute('SET LOCAL search_path = pg_catalog');
      Future<pg.Result> read(String sql) async {
        final rows = await session.execute(
          pg.Sql.indexed(
            '$sql LIMIT ${_maxCatalogRows + 1}',
            substitution: '?',
          ),
          parameters: [pg.TypedValue(pg.Type.textArray, names)],
        );
        if (rows.length > _maxCatalogRows) throw const _CatalogLimit();
        return rows;
      }

      final visibleSchemas = await read('''
        SELECT nspname::text
        FROM pg_namespace
        WHERE nspname::text = ANY(?::text[]) AND has_schema_privilege(oid, 'USAGE')
      ''');
      final statuses = {
        for (final name in names) name: 'unavailable',
        for (final row in visibleSchemas) row[0]! as String: 'complete',
      };
      final tables = {for (final name in names) name: <String, _Json>{}};
      final relations = await read('''
        $_relations
        SELECT schema, name, kind, readable AND NOT hidden_columns
        FROM relations ORDER BY schema COLLATE "C", name COLLATE "C"
      ''');
      for (final row in relations) {
        final schema = row[0]! as String;
        if (row[3] == false) {
          statuses[schema] = 'partial';
          continue;
        }
        tables[schema]![row[1]! as String] = {
          'kind': switch (row[2]) {
            'r' => 'table',
            'p' => 'partitionedTable',
            'v' => 'view',
            'm' => 'materializedView',
            _ => 'foreignTable',
          },
          'columns': <String, _Json>{},
          'keys': <String, _Json>{},
          'indexes': <String, _Json>{},
        };
      }

      Future<void> collect(String category, String sql) async {
        final rows = await read(sql);
        for (final row in rows) {
          final relation = tables[row[0]]![row[1]]!;
          final items = relation[category]! as Map<String, _Json>;
          final fields = row.toColumnMap()
            ..removeWhere(
              (key, _) => key == 'schema' || key == 'relation' || key == 'name',
            );
          items[row[2]! as String] = fields;
        }
      }

      await collect('columns', '''
        $_relations
        SELECT v.schema, v.name AS relation, a.attname::text AS name,
          format_type(a.atttypid, a.atttypmod) AS type,
          NOT a.attnotnull AS nullable
        FROM visible v JOIN pg_attribute a ON a.attrelid = v.oid
        WHERE a.attnum > 0 AND NOT a.attisdropped
        ORDER BY v.schema COLLATE "C", v.name COLLATE "C", a.attnum
      ''');
      await collect('keys', '''
        $_relations
        SELECT v.schema, v.name AS relation, c.conname::text AS name,
          CASE c.contype WHEN 'p' THEN 'primary' ELSE 'foreign' END AS kind,
          ARRAY(
            SELECT a.attname::text
            FROM unnest(c.conkey) WITH ORDINALITY AS k(attnum, position)
            JOIN pg_attribute a ON a.attrelid = v.oid AND a.attnum = k.attnum
            ORDER BY k.position
          ) AS columns,
          target.schema AS "referencedSchema",
          target.name AS "referencedRelation",
          CASE WHEN target.oid IS NOT NULL THEN ARRAY(
            SELECT a.attname::text
            FROM unnest(c.confkey) WITH ORDINALITY AS k(attnum, position)
            JOIN pg_attribute a ON a.attrelid = target.oid AND a.attnum = k.attnum
            ORDER BY k.position
          ) END AS "referencedColumns",
          CASE WHEN c.contype = 'p' OR target.oid IS NOT NULL
            THEN pg_get_constraintdef(c.oid) END AS definition
        FROM visible v JOIN pg_constraint c ON c.conrelid = v.oid
        LEFT JOIN visible target ON target.oid = c.confrelid
        WHERE c.contype IN ('p', 'f')
        ORDER BY v.schema COLLATE "C", v.name COLLATE "C", c.conname COLLATE "C"
      ''');
      await collect('indexes', '''
        $_relations
        SELECT v.schema, v.name AS relation, r.relname::text AS name,
          i.indisunique AS "unique", i.indisvalid AS valid,
          pg_get_indexdef(i.indexrelid) AS definition
        FROM visible v JOIN pg_index i ON i.indrelid = v.oid
        JOIN pg_class r ON r.oid = i.indexrelid
        ORDER BY v.schema COLLATE "C", v.name COLLATE "C", r.relname COLLATE "C"
      ''');

      return <String, Object?>{
        'version': _version,
        'engine': 'postgresql',
        'schemas': {
          for (final name in names)
            name: {'status': statuses[name], 'relations': tables[name]},
        },
      };
    }, isolationLevel: pg.IsolationLevel.repeatableRead);
  } on _CatalogLimit {
    throw const FormatException(
      'PostgreSQL schema exceeds the inspection limit. Select fewer schemas.',
    );
  } on Object {
    throw const FormatException(
      'PostgreSQL metadata unavailable. Check the URI, TLS, connectivity, and permissions.',
    );
  }
}

class _CatalogLimit implements Exception {
  const _CatalogLimit();
}

_Json _object(Object? value) {
  if (value is _Json) return value;
  throw const FormatException('Invalid PostgreSQL schema snapshot.');
}

_Json _readSnapshot(Object? value) {
  final root = _object(value);
  if (root['version'] != _version || root['engine'] != 'postgresql') {
    throw const FormatException('Unsupported PostgreSQL schema snapshot.');
  }
  final schemas = _object(root['schemas']);
  for (final value in schemas.values) {
    final schema = _object(value);
    if (!const {
      'complete',
      'partial',
      'unavailable',
    }.contains(schema['status'])) {
      throw const FormatException('Invalid PostgreSQL schema status.');
    }
    final relations = _object(schema['relations']);
    if (schema['status'] == 'unavailable' && relations.isNotEmpty) {
      throw const FormatException(
        'Unavailable PostgreSQL schemas cannot include relations.',
      );
    }
    for (final value in relations.values) {
      final relation = _object(value);
      if (relation['kind'] is! String) {
        throw const FormatException('Invalid PostgreSQL relation.');
      }
      for (final value in _object(relation['columns']).values) {
        final column = _object(value);
        if (column['type'] is! String || column['nullable'] is! bool) {
          throw const FormatException('Invalid PostgreSQL column.');
        }
      }
      for (final category in ['keys', 'indexes']) {
        _object(relation[category]).values.forEach(_object);
      }
    }
  }
  return schemas;
}

/// Compares two snapshots offline and flags potential data loss.
Map<String, Object?> comparePostgresSchemas(
  Object? baseline,
  Object? proposed,
) {
  final before = _readSnapshot(baseline);
  final after = _readSnapshot(proposed);
  final changes = <_Json>[];
  final incomplete = <String>{};
  const equals = DeepCollectionEquality();

  void add(String change, List<String> path, {bool risk = false}) =>
      changes.add({'change': change, 'path': path, 'potentialDataLoss': risk});

  List<String> union(_Json before, _Json after) =>
      {...before.keys, ...after.keys}.toList()..sort();

  for (final name in union(before, after)) {
    final left = _object(before[name] ?? const <String, Object?>{});
    final right = _object(after[name] ?? const <String, Object?>{});
    final complete =
        left['status'] == 'complete' && right['status'] == 'complete';
    if (!complete) incomplete.add(name);
    final old = _object(left['relations'] ?? const <String, Object?>{});
    final next = _object(right['relations'] ?? const <String, Object?>{});
    for (final relation in union(old, next)) {
      final path = [name, relation];
      if (!old.containsKey(relation) || !next.containsKey(relation)) {
        if (complete) {
          final removed = !next.containsKey(relation);
          add(
            removed ? 'relationRemoved' : 'relationAdded',
            path,
            risk: removed,
          );
        }
        continue;
      }
      final previous = _object(old[relation]);
      final current = _object(next[relation]);
      if (previous['kind'] != current['kind']) {
        add('relationKindChanged', path, risk: true);
      }
      for (final (category, singular) in [
        ('columns', 'column'),
        ('keys', 'key'),
        ('indexes', 'index'),
      ]) {
        final from = _object(previous[category]);
        final to = _object(current[category]);
        for (final item in union(from, to)) {
          if (category == 'keys' &&
              [
                from[item],
                to[item],
              ].whereType<_Json>().any((key) => key['definition'] == null)) {
            incomplete.add(name);
          }
          final itemPath = [...path, item];
          if (!to.containsKey(item)) {
            add('${singular}Removed', itemPath, risk: category == 'columns');
          } else if (!from.containsKey(item)) {
            add('${singular}Added', itemPath);
          } else if (!equals.equals(from[item], to[item])) {
            final oldItem = _object(from[item]);
            final newItem = _object(to[item]);
            if (category == 'keys' &&
                (oldItem['definition'] == null ||
                    newItem['definition'] == null)) {
              continue;
            }
            add(
              '${singular}Changed',
              itemPath,
              risk:
                  category == 'columns' &&
                  (oldItem['type'] != newItem['type'] ||
                      newItem['nullable'] == false),
            );
          }
        }
      }
    }
  }
  return {
    'version': _version,
    'incompleteSchemas': incomplete.toList()..sort(),
    'changes': changes,
  };
}
