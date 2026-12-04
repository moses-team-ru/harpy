import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

class _Item extends Model with ActiveRecord {
  @override
  String get tableName => 'items';
}

class _Items with Repository<_Item> {
  _Items(this.connection);

  @override
  final DatabaseConnection connection;

  @override
  _Item Function() get modelConstructor => _Item.new;

  @override
  String get tableName => 'items';
}

void main() {
  test('updates and deletes repository models by their bound ID', () async {
    final database = await Database.connect({'type': 'sqlite'});
    addTearDown(database.close);
    await database.query(
      'CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT)',
    );
    final items = _Items(database.connection);
    final original = await items.create({'name': 'First'});
    final second = await items.create({'name': 'Second'});

    expect((await items.findOrFail(original.id!)).get<String>('name'), 'First');
    expect(await items.updateById(original.id!, {}), isFalse);

    const name = "O'Reilly";
    expect(await items.updateById(original.id!, {'name': name}), isTrue);
    expect((await items.findOrFail(original.id!)).get<String>('name'), name);
    expect((await items.findOrFail(second.id!)).get<String>('name'), 'Second');

    expect(await items.deleteById(original.id!), isTrue);
    expect(await items.deleteById(original.id!), isFalse);
    expect(await items.updateById(original.id!, {'name': name}), isFalse);
    await expectLater(
      items.findOrFail(original.id!),
      throwsA(isA<DatabaseException>()),
    );
    expect((await items.all()).single.id, second.id);
  });

  test(
    'hydrates repository queries using their constructor and table',
    () async {
      final database = await Database.connect({'type': 'sqlite'});
      addTearDown(database.close);
      await database.query(
        'CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT)',
      );
      final items = _Items(database.connection);

      const attributes = {'name': "O'Reilly"};
      final created = await items.query().insert(attributes);
      expect(created.id, isNotNull);
      expect(created.exists, isTrue);
      expect(attributes, hasLength(1));

      final matches = await items
          .query()
          .where('name', attributes['name'])
          .get();
      expect(matches, [created]);
      final loaded = matches.single;
      expect(loaded.get<String>('name'), attributes['name']);
      expect(loaded.exists, isTrue);
      expect(loaded.isDirty, isFalse);

      loaded.setAttribute('name', 'Revised');
      expect(await loaded.save(), isTrue);
      expect(
        (await items.findOrFail(created.id!)).get<String>('name'),
        'Revised',
      );

      final rawQuery = QueryBuilder<_Item>(_Item, database.connection)
        ..table('items');
      await expectLater(
        rawQuery.insert(attributes),
        throwsA(isA<ModelNotRegisteredException>()),
      );
      expect(await items.query().count(), 1);

      ModelRegistry.register<_Item>(_Item.new);
      addTearDown(ModelRegistry.clear);
      expect(await rawQuery.get(), [created]);
    },
  );
}
