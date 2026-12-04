import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

Future<bool> hasTable(Database db, String table) async {
  final result = await db.query(
    'SELECT name FROM sqlite_master WHERE type = ? AND name = ?',
    ['table', table],
  );
  return result.rows.isNotEmpty;
}

void main() {
  late Database db;
  late MigrationManager manager;

  setUp(() async {
    db = await Database.connect({'type': 'sqlite'});
    addTearDown(db.close);
    manager = MigrationManager(db.connection);
  });

  test('failed apply keeps earlier versions and permits retry', () async {
    var failApply = true;
    manager
      ..addMigration(Migration(
        version: '001',
        description: 'Create first table',
        up: (schema) =>
            schema.createTable('first_table', (table) => table.id()),
      ))
      ..addMigration(Migration(
        version: '002',
        description: 'Create second table',
        up: (schema) async {
          await schema.createTable('second_table', (table) => table.id());
          if (failApply) throw StateError('apply failed');
        },
      ));

    await expectLater(manager.migrate(), throwsStateError);
    expect(await hasTable(db, 'first_table'), isTrue);
    expect(await hasTable(db, 'second_table'), isFalse);
    expect(await manager.getExecutedMigrations(), {'001'});

    failApply = false;
    expect(await manager.migrate(), ['002']);
    expect(await hasTable(db, 'second_table'), isTrue);
  });

  test('failed history insert rolls back schema changes', () async {
    await manager.initialize();
    await db.query("""
      CREATE TRIGGER reject_version BEFORE INSERT ON _harpy_migrations
      BEGIN SELECT RAISE(ABORT, 'reject version'); END
    """);
    manager.addMigration(Migration(
      version: '001',
      description: 'Create table',
      up: (schema) => schema.createTable('items', (table) => table.id()),
    ));

    await expectLater(manager.migrate(), throwsA(isA<QueryException>()));
    expect(await hasTable(db, 'items'), isFalse);
    expect(await manager.getExecutedMigrations(), isEmpty);
  });

  test('failed rollback leaves the schema and history applied', () async {
    manager.addMigration(Migration(
      version: '001',
      description: 'Create table',
      up: (schema) => schema.createTable('items', (table) => table.id()),
      down: (schema) async {
        await schema.dropTable('items');
        throw const FormatException('rollback failed');
      },
    ));
    await manager.migrate();

    await expectLater(manager.rollback(), throwsFormatException);
    expect(await hasTable(db, 'items'), isTrue);
    expect(await manager.getExecutedMigrations(), {'001'});
  });

  test(
    'reports status as a named table and index migrate and roll back',
    () async {
      await db.query(
        'CREATE TABLE old_items (id INTEGER PRIMARY KEY, name TEXT)',
      );
      await manager.initialize();
      final migration = Migration(
        version: '001',
        description: 'Rename items and enforce unique names',
        up: (schema) async {
          await schema.renameTable('old_items', 'items');
          await schema.createIndex('items_name', 'items', [
            'name',
          ], unique: true);
        },
        down: (schema) async {
          await schema.dropIndex('items_name');
          await schema.renameTable('items', 'old_items');
        },
      );
      manager.addMigration(migration);

      final pending = (await manager.getStatus()).single;
      expect(pending.migration, same(migration));
      expect(pending.isExecuted, isFalse);

      expect(await manager.migrate(), ['001']);
      expect((await manager.getStatus()).single.isExecuted, isTrue);
      expect(await hasTable(db, 'old_items'), isFalse);
      final result = await db.query(
        'SELECT name, "unique" FROM pragma_index_list(?)',
        ['items'],
      );
      final index = result.rows.single;
      expect(index['name'], 'items_name');
      expect(index['unique'], 1);

      expect(await manager.rollback(), ['001']);
      expect((await manager.getStatus()).single.isExecuted, isFalse);
      expect(await hasTable(db, 'items'), isFalse);
      expect(await hasTable(db, 'old_items'), isTrue);
      final oldIndexes = await db.query(
        'SELECT name FROM pragma_index_list(?)',
        ['old_items'],
      );
      expect(oldIndexes.rows, isEmpty);
    },
  );

  test('invalid migration history stops apply before executing callbacks',
      () async {
    await db.query('CREATE TABLE _harpy_migrations (wrong_column TEXT)');
    manager.addMigration(Migration(
      version: '001',
      description: 'Create table',
      up: (_) async => fail('the migration must not run'),
    ));

    await expectLater(manager.migrate(), throwsA(isA<QueryException>()));
  });
}
