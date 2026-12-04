import 'dart:io';

import 'package:harpy/harpy.dart';

Future<void> main() async {
  stdout.writeln(
    '🗄️  Testing SQLite Adapter with real sqlite3 implementation',
  );

  final sqlite = await SqliteAdapter.create({'path': ':memory:'});
  try {
    stdout.writeln('✅ SQLite connection created successfully');

    // Get database info
    final Map<String, dynamic> info = await sqlite.getDatabaseInfo();
    stdout
      ..writeln('📊 Database Info:')
      ..writeln('   Type: ${info['type']}')
      ..writeln('   Version: ${info['version']}')
      ..writeln('   Path: ${info['path']}')
      ..writeln('   Connected: ${info['connected']}');

    // Create a test table
    await sqlite.execute('''
      CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        email TEXT UNIQUE NOT NULL,
        created_at DATETIME DEFAULT CURRENT_TIMESTAMP
      )
    ''');

    stdout.writeln('📝 Created users table');

    // Insert test data
    await sqlite.execute(
      'INSERT INTO users (name, email) VALUES (?, ?)',
      <Object?>['John Doe', 'john@example.com'],
    );

    await sqlite.execute(
      'INSERT INTO users (name, email) VALUES (?, ?)',
      <Object?>['Jane Smith', 'jane@example.com'],
    );

    stdout.writeln('➕ Inserted test data');

    // Select data
    final DatabaseResult result = await sqlite.execute(
      'SELECT * FROM users ORDER BY id',
    );

    stdout.writeln('📋 Users in database:');
    for (final Map<String, dynamic> row in result.rows) {
      stdout.writeln(
        '   - ID: ${row['id']}, Name: ${row['name']}, Email: ${row['email']}',
      );
    }

    // Test transaction
    final DatabaseTransaction? transaction = await sqlite.beginTransaction();
    if (transaction != null) {
      stdout.writeln('🔄 Starting transaction...');

      try {
        await transaction.execute(
          'INSERT INTO users (name, email) VALUES (?, ?)',
          <Object?>['Transaction User', 'transaction@example.com'],
        );

        // Count users before commit
        final DatabaseResult beforeCommit = await transaction.execute(
          'SELECT COUNT(*) as count FROM users',
        );
        stdout.writeln(
          '   Users before commit: ${beforeCommit.rows.firstOrNull?['count']}',
        );

        await transaction.commit();
        stdout.writeln('✅ Transaction committed');

        // Count users after commit
        final DatabaseResult afterCommit = await sqlite.execute(
          'SELECT COUNT(*) as count FROM users',
        );
        stdout.writeln(
          '   Users after commit: ${afterCommit.rows.firstOrNull?['count']}',
        );
      } on Object {
        await transaction.rollback();
        rethrow;
      }
    }

    // Test update
    await sqlite.execute('UPDATE users SET name = ? WHERE email = ?', <Object?>[
      'John Updated',
      'john@example.com',
    ]);

    stdout.writeln('✏️  Updated user');

    // Test delete
    await sqlite.execute('DELETE FROM users WHERE email = ?', <Object?>[
      'jane@example.com',
    ]);

    stdout.writeln('🗑️  Deleted user');

    // Final count
    final DatabaseResult finalResult = await sqlite.execute(
      'SELECT COUNT(*) as count FROM users',
    );
    stdout.writeln(
      '📊 Final user count: ${finalResult.rows.firstOrNull?['count']}',
    );
  } finally {
    await sqlite.disconnect();
  }
}
