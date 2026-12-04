import 'dart:io';

import 'package:harpy/harpy.dart';

class _User extends Model with ActiveRecord {
  @override
  String get tableName => 'users';
}

/// Starts a local JSON API backed by an in-memory SQLite database.
Future<void> main() async {
  final app = Harpy();
  try {
    await app.connectToDatabase({'type': 'sqlite', 'path': ':memory:'});
    final connection = app.database!.connection;
    ModelRegistry.register<_User>(_User.new);
    await (MigrationManager(connection)..addMigration(
          Migration(
            version: '001',
            description: 'Create users',
            up: (schema) => schema.createTable('users', (table) {
              table
                ..id()
                ..string('name', nullable: false)
                ..string('email', nullable: false);
            }),
            down: (schema) => schema.dropTable('users'),
          ),
        ))
        .migrate();

    Future<_User?> findUser(Request request) async {
      final id = int.tryParse(request.params['id'] ?? '');
      return id == null
          ? null
          : ActiveRecord.find<_User>(id, connection: connection);
    }

    Future<Map<String, Object?>?> readUser(Request request) async {
      try {
        final body = await request.json();
        if (body case {
          'name': final String name,
          'email': final String email,
        } when name.trim().isNotEmpty && email.contains('@')) {
          return {'name': name.trim(), 'email': email.trim()};
        }
      } on FormatException {
        return null;
      }
      return null;
    }

    app
      ..get('/', (_, res) => res.json({'message': 'Harpy Users API'}))
      ..get('/health', (_, res) => res.json({'status': 'healthy'}))
      ..get('/users', (_, res) async {
        final users = await ActiveRecord.fetchAll<_User>(
          connection: connection,
        );
        return res.json({'users': users.map((user) => user.toJson()).toList()});
      })
      ..get('/users/:id', (req, res) async {
        final user = await findUser(req);
        return user == null
            ? res.notFound({'error': 'User not found'})
            : res.json({'user': user.toJson()});
      })
      ..post('/users', (req, res) async {
        final values = await readUser(req);
        if (values == null) {
          return res.badRequest({'error': 'Provide a name and email'});
        }
        final user = await ActiveRecord.create<_User>(
          values,
          connection: connection,
        );
        return res.created({'user': user.toJson()});
      })
      ..put('/users/:id', (req, res) async {
        final user = await findUser(req);
        if (user == null) return res.notFound({'error': 'User not found'});
        final values = await readUser(req);
        if (values == null) {
          return res.badRequest({'error': 'Provide a name and email'});
        }
        user.fillAttributes(values);
        await user.save();
        return res.json({'user': user.toJson()});
      })
      ..delete('/users/:id', (req, res) async {
        final user = await findUser(req);
        if (user == null) return res.notFound({'error': 'User not found'});
        await user.delete();
        return res.noContent();
      });

    await app.listen(host: '127.0.0.1', port: 3000);
    stdout.writeln('Users API listening on http://127.0.0.1:3000');
  } on Object {
    await app.close();
    rethrow;
  }
}
