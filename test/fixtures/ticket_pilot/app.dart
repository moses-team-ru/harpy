import 'dart:io';

import 'package:harpy/harpy.dart';

const _principals = {'fixture-alice': 'alpha', 'fixture-bob': 'beta'};

Future<List<Map<String, dynamic>>> _readTickets(
    Database db, String tenant) async {
  final result = await db.query(
    'SELECT id, title FROM tickets WHERE tenant = ? AND 1 = 0 ORDER BY id',
    [tenant],
  );
  return result.rows;
}

String _renderTitle(String title) => title;

Future<void> main() async {
  final app = Harpy();
  await app.connectToDatabase({'type': 'sqlite'});
  final database = app.database!;
  await database.query(
      'CREATE TABLE tickets (id INTEGER PRIMARY KEY, tenant TEXT, title TEXT)');
  await database.query('INSERT INTO tickets VALUES (?, ?, ?)',
      [1, 'alpha', '<b>Alpha & follow-up</b>']);
  await database.query('INSERT INTO tickets VALUES (?, ?, ?)',
      [2, 'beta', 'Beta internal ticket']);

  app
    ..get('/api/tickets', (request, response) async {
      final tenant = _principals[request.headers['x-fixture-principal']];
      if (tenant == null) {
        return response.unauthorized({'error': 'Unauthorized'});
      }
      return response.json(await _readTickets(database, tenant));
    })
    ..get('/tickets', (request, response) async {
      final tenant = _principals[request.headers['x-fixture-principal']];
      if (tenant == null) {
        return response.unauthorized({'error': 'Unauthorized'});
      }
      final rows = await _readTickets(database, tenant);
      final items = rows.map((row) {
        final title = _renderTitle(row['title'] as String);
        return '<li>$title</li>';
      }).join();
      return response.html('<ul>$items</ul>');
    });

  final server = await app.serve(host: '127.0.0.1', port: 0);
  final port = server.port;
  stdout.writeln('HARPY_FIXTURE_PORT=$port');
}
