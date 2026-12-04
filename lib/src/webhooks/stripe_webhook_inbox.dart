import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/http/response.dart';
import 'package:harpy/src/work/durable_work.dart';
import 'package:harpy/src/work/work_store_values.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// A verified Stripe event delivered to the local worker.
class StripeWebhookEvent {
  StripeWebhookEvent._(this.account, this.id, this.type, this.payload);

  /// Stripe account configured for the receiving endpoint.
  final String account;

  /// Stripe's stable event identifier.
  final String id;

  /// The Stripe event type.
  final String type;

  /// The decoded, signed event data.
  final Map<String, Object?> payload;
}

/// A persistence or processing error with no delivery data attached.
class StripeWebhookInboxException implements Exception {
  const StripeWebhookInboxException._(this.message);

  /// An error message safe to log.
  final String message;

  @override
  String toString() => message;
}

/// Verifies Stripe webhook requests and stores receipts in a SQLite file.
///
/// Call [initialize] at startup, mount [receive] on a POST route, and process
/// accepted events with [processNext] from a worker.
class StripeWebhookInbox {
  /// Configures the endpoint and accepted signing secrets for one account.
  StripeWebhookInbox({
    required String databasePath,
    required String account,
    required Iterable<String> signingSecrets,
    this.maxBodyBytes = 1024 * 1024,
    DateTime Function()? clock,
  }) : _databasePath = File(databasePath).absolute.path,
       _account = account,
       _clock = clock ?? DateTime.now,
       _signers = _signingKeys(signingSecrets) {
    if (databasePath.isEmpty ||
        databasePath == ':memory:' ||
        !RegExp(r'^acct_[A-Za-z0-9_]{1,124}$').hasMatch(account) ||
        maxBodyBytes < 1 ||
        maxBodyBytes > 8 * 1024 * 1024) {
      throw ArgumentError(
        'Configure a durable SQLite file, a Stripe account ID, and a valid body limit.',
      );
    }
  }

  static List<Hmac> _signingKeys(Iterable<String> secrets) {
    final keys = secrets.take(9).toList();
    if (keys.isEmpty ||
        keys.length > 8 ||
        keys.any(
          (key) =>
              !key.startsWith('whsec_') || key.length <= 6 || key.length > 256,
        )) {
      throw ArgumentError(
        'Configure one to eight Stripe endpoint signing secrets.',
      );
    }
    return [for (final key in keys) Hmac(sha256, utf8.encode(key))];
  }

  final String _databasePath;
  final String _account;
  final DateTime Function() _clock;
  final List<Hmac> _signers;

  /// Maximum number of raw body bytes accepted per request.
  final int maxBodyBytes;

  static const _tolerance = Duration(minutes: 5);
  static const _bodyTimeout = Duration(seconds: 5);
  static final _digits = RegExp(r'^[0-9]{1,12}$');
  static final _digest = RegExp(r'^[0-9a-fA-F]{64}$');
  static final _eventId = RegExp(r'^evt_[A-Za-z0-9_]{1,124}$');
  static const _operation = 'stripe.webhook';
  static const _jobVersion = 1;

  /// Creates the inbox table and pending-delivery index.
  void initialize() {
    _withDatabase((db) {
      db.execute('BEGIN IMMEDIATE');
      try {
        db.execute('''
        CREATE TABLE IF NOT EXISTS _harpy_stripe_inbox (
          account TEXT NOT NULL,
          event_id TEXT NOT NULL,
          payload BLOB,
          received_at INTEGER NOT NULL,
          processed_at INTEGER,
          queued_job_id TEXT,
          PRIMARY KEY (account, event_id),
          CHECK ((processed_at IS NULL) = (payload IS NOT NULL))
        )
        ''');
        final columns = db.select('PRAGMA table_info(_harpy_stripe_inbox)');
        if (!columns.any((column) => column['name'] == 'queued_job_id')) {
          db.execute(
            'ALTER TABLE _harpy_stripe_inbox ADD COLUMN queued_job_id TEXT',
          );
        }
        db
          ..execute('''
          CREATE INDEX IF NOT EXISTS _harpy_stripe_pending
          ON _harpy_stripe_inbox(account, received_at, event_id)
          WHERE processed_at IS NULL
          ''')
          ..execute('COMMIT');
      } on Object {
        db.execute('ROLLBACK');
        rethrow;
      }
    });
  }

  /// The trusted queue definition for an existing verified Stripe receipt.
  static DurableJobDefinition get durableJobDefinition => DurableJobDefinition(
    operation: _operation,
    version: _jobVersion,
    validate: (payload) =>
        payload.length == 1 &&
        switch (payload['eventId']) {
          final String eventId => _eventId.hasMatch(eventId),
          _ => false,
        },
  );

  /// Atomically places the next undelivered receipt in the local queue.
  ///
  /// The queue and inbox use the same SQLite file and are initialized before
  /// dispatch. A restart can continue with any receipt still awaiting dispatch.
  DurableJobSnapshot? dispatchNext(DurableWorkQueue queue) {
    _requireQueue(queue);
    return queue.transaction((transaction) {
      final db = transaction.database;
      final row = db
          .select(
            '''
        SELECT event_id FROM _harpy_stripe_inbox
        WHERE account = ? AND processed_at IS NULL AND queued_job_id IS NULL
        ORDER BY received_at, event_id LIMIT 1
        ''',
            [_account],
          )
          .firstOrNull;
      if (row == null) return null;
      final eventId = row['event_id']! as String;
      final job = transaction.enqueue(
        tenantId: _account,
        operation: _operation,
        version: _jobVersion,
        payload: {'eventId': eventId},
        deduplicationKey: eventId,
      );
      db.execute(
        '''
        UPDATE _harpy_stripe_inbox SET queued_job_id = ?
        WHERE account = ? AND event_id = ?
        ''',
        [job.id, _account, eventId],
      );
      return job;
    });
  }

  /// Claims a queued receipt for this endpoint account.
  DurableJobLease? claimQueued(DurableWorkQueue queue) {
    _requireQueue(queue);
    return queue.claim(operation: _operation, tenantId: _account);
  }

  /// Applies a queued event, completion, and any local outbox entries together.
  ///
  /// Return synchronously from [apply]. Transaction callbacks must complete
  /// before the receipt and local effect can commit.
  DurableJobSnapshot processQueued(
    DurableWorkQueue queue,
    DurableJobLease lease,
    FutureOr<void> Function(
      StripeWebhookEvent event,
      DurableWorkTransaction transaction,
    )
    apply,
  ) {
    _requireQueue(queue);
    final eventId = lease.payload['eventId'];
    if (lease.job.tenantId != _account ||
        lease.job.operation != _operation ||
        eventId is! String) {
      throw const DurableWorkException(DurableWorkErrorCode.leaseLost);
    }
    return queue.completeLocal(lease, (transaction) {
      final db = transaction.database;
      final row = db
          .select(
            '''
        SELECT payload FROM _harpy_stripe_inbox
        WHERE account = ? AND event_id = ? AND queued_job_id = ?
        ''',
            [_account, eventId, lease.job.id],
          )
          .firstOrNull;
      if (row == null) {
        throw const DurableWorkException(DurableWorkErrorCode.leaseLost);
      }
      if (row['payload'] case final Uint8List body) {
        requireSynchronousWork(apply(_decode(body), transaction));
        _completeReceipt(db, eventId);
      }
      return null;
    });
  }

  void _requireQueue(DurableWorkQueue queue) {
    if (queue.databasePath != _databasePath) {
      throw ArgumentError('The Stripe inbox and queue must use the same file.');
    }
  }

  /// Receives a Stripe webhook and acknowledges after its receipt commits.
  Future<shelf.Response> receive(Request request, Response response) async {
    if (request.method != 'POST') {
      return response.header('allow', 'POST').empty(statusCode: 405);
    }
    final signature = _parseSignature(request.headers['stripe-signature']);
    if (signature == null || !_isFresh(signature.timestamp)) {
      return response.empty(statusCode: 400);
    }

    late Uint8List body;
    try {
      body = await _readBody(request);
    } on _BodyTooLarge {
      return response.empty(statusCode: 413);
    } on TimeoutException {
      return response.empty(statusCode: 408);
    } on Exception {
      return response.empty(statusCode: 400);
    }

    if (!_isFresh(signature.timestamp) || !_verify(signature, body)) {
      return response.empty(statusCode: 400);
    }

    try {
      final event = _decode(body);
      _withDatabase((db) {
        db.execute(
          '''
          INSERT INTO _harpy_stripe_inbox (account, event_id, payload, received_at)
          VALUES (?, ?, ?, ?)
          ON CONFLICT(account, event_id) DO NOTHING
        ''',
          [_account, event.id, body, _clock().millisecondsSinceEpoch],
        );
      });
      return response.noContent();
    } on FormatException {
      return response.empty(statusCode: 400);
    } on StripeWebhookInboxException {
      return response.header('retry-after', '1').empty(statusCode: 503);
    }
  }

  /// Applies one pending event and marks it complete in the same transaction.
  ///
  /// The callback may write local data through the database passed to it. Keep it
  /// inside the transaction and let this method own commit and rollback.
  /// Returns false when there is no pending event for this account.
  Future<bool> processNext(
    FutureOr<void> Function(StripeWebhookEvent event, sqlite.Database database)
    apply,
  ) async {
    final db = _openDatabase();
    try {
      db.execute('BEGIN IMMEDIATE');
      try {
        final row = db
            .select(
              '''
          SELECT payload FROM _harpy_stripe_inbox
          WHERE account = ? AND processed_at IS NULL AND queued_job_id IS NULL
          ORDER BY received_at, event_id LIMIT 1
        ''',
              [_account],
            )
            .firstOrNull;
        if (row != null) {
          final event = _decode(row['payload']! as Uint8List);
          await apply(event, db);
          _completeReceipt(db, event.id);
        }
        db.execute('COMMIT');
        return row != null;
      } on Object {
        db.execute('ROLLBACK');
        rethrow;
      }
    } on Object {
      throw const StripeWebhookInboxException._(
        'Stripe delivery processing failed.',
      );
    } finally {
      db.close();
    }
  }

  void _completeReceipt(sqlite.Database db, String eventId) {
    db.execute(
      '''
      UPDATE _harpy_stripe_inbox SET processed_at = ?, payload = NULL
      WHERE account = ? AND event_id = ?
      ''',
      [_clock().millisecondsSinceEpoch, _account, eventId],
    );
  }

  Future<Uint8List> _readBody(Request request) async {
    final contents = BytesBuilder(copy: false);
    final stream = StreamIterator(request.read());
    final elapsed = Stopwatch()..start();
    try {
      while (await stream.moveNext().timeout(_bodyTimeout - elapsed.elapsed)) {
        final chunk = stream.current;
        if (chunk.length > maxBodyBytes - contents.length) {
          throw const _BodyTooLarge();
        }
        contents.add(chunk);
      }
      return contents.takeBytes();
    } finally {
      await stream.cancel();
    }
  }

  ({int timestamp, List<String> digests})? _parseSignature(String? value) {
    if (value == null || value.length > 4096) return null;
    int? timestamp;
    final digests = <String>[];
    for (final field in value.split(',')) {
      final part = field.trim();
      if (part.startsWith('t=')) {
        final time = part.substring(2);
        if (timestamp != null || !_digits.hasMatch(time)) return null;
        timestamp = int.tryParse(time);
        if (timestamp?.toString() != time) return null;
      } else if (part.startsWith('v1=')) {
        final digest = part.substring(3);
        if (_digest.hasMatch(digest)) digests.add(digest.toLowerCase());
      }
    }
    return timestamp == null || digests.isEmpty
        ? null
        : (timestamp: timestamp, digests: digests);
  }

  bool _isFresh(int timestamp) =>
      (_clock().millisecondsSinceEpoch ~/ 1000 - timestamp).abs() <=
      _tolerance.inSeconds;

  bool _verify(
    ({int timestamp, List<String> digests}) signature,
    Uint8List body,
  ) {
    final message = BytesBuilder(copy: false)
      ..add(ascii.encode('${signature.timestamp}.'))
      ..add(body);
    final bytes = message.takeBytes();
    var valid = false;
    for (final signer in _signers) {
      final expected = signer.convert(bytes).toString().codeUnits;
      for (final digest in signature.digests) {
        var difference = 0;
        for (var position = 0; position < expected.length; position++) {
          difference |= expected[position] ^ digest.codeUnitAt(position);
        }
        valid |= difference == 0;
      }
    }
    return valid;
  }

  StripeWebhookEvent _decode(Uint8List body) {
    final decoded = jsonDecode(utf8.decode(body));
    if (decoded is! Map<String, Object?> ||
        decoded['object'] != 'event' ||
        decoded['id'] is! String ||
        !_eventId.hasMatch(decoded['id']! as String) ||
        decoded['type'] is! String ||
        (decoded['type']! as String).isEmpty ||
        (decoded['account'] != null && decoded['account'] != _account)) {
      throw const FormatException('Invalid Stripe event.');
    }
    return StripeWebhookEvent._(
      _account,
      decoded['id']! as String,
      decoded['type']! as String,
      Map.unmodifiable(decoded),
    );
  }

  sqlite.Database _openDatabase() {
    try {
      final db = sqlite.sqlite3.open(_databasePath);
      try {
        db
          ..execute('PRAGMA busy_timeout = 1000')
          ..execute('PRAGMA foreign_keys = ON')
          ..execute('PRAGMA synchronous = FULL');
        return db;
      } on Object {
        db.close();
        rethrow;
      }
    } on sqlite.SqliteException {
      throw const StripeWebhookInboxException._(
        'Stripe receipt store unavailable.',
      );
    }
  }

  T _withDatabase<T>(T Function(sqlite.Database) action) {
    final db = _openDatabase();
    try {
      return action(db);
    } on sqlite.SqliteException {
      throw const StripeWebhookInboxException._(
        'Stripe receipt store unavailable.',
      );
    } finally {
      db.close();
    }
  }
}

class _BodyTooLarge implements Exception {
  const _BodyTooLarge();
}
