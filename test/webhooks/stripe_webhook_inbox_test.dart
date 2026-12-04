import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:harpy/harpy.dart';
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart' as shelf;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:test/test.dart';

void main() {
  const secret = 'whsec_harpy_synthetic';
  const account = 'acct_harpy_fixture';
  const timestamp = 1700000000;
  final now = DateTime.fromMillisecondsSinceEpoch(
    timestamp * 1000,
    isUtc: true,
  );
  final body = File(
    'test/fixtures/stripe_webhook/payment_succeeded.json',
  ).readAsBytesSync();
  final signature = File(
    'test/fixtures/stripe_webhook/stripe-signature.txt',
  ).readAsStringSync().trim();
  late Directory scratch;
  late String dbPath;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('harpy-stripe-');
    dbPath = '${scratch.path}/inbox.sqlite';
  });

  tearDown(() => scratch.delete(recursive: true));

  StripeWebhookInbox inbox({int maxBodyBytes = 1024 * 1024}) =>
      StripeWebhookInbox(
        databasePath: dbPath,
        account: account,
        signingSecrets: const ['whsec_old_synthetic', secret],
        clock: () => now,
        maxBodyBytes: maxBodyBytes,
      );

  String sign(List<int> value, {int time = timestamp}) {
    final mac = Hmac(
      sha256,
      utf8.encode(secret),
    ).convert([...ascii.encode('$time.'), ...value]);
    return 't=$time,v1=$mac';
  }

  Future<shelf.Response> deliver(
    StripeWebhookInbox target,
    List<int> value,
    String header,
  ) => target.receive(
    Request(
      shelf.Request(
        'POST',
        Uri.parse('http://localhost/stripe'),
        headers: {'stripe-signature': header},
        body: Stream.fromIterable([
          value.take(13).toList(),
          value.skip(13).toList(),
        ]),
      ),
    ),
    Response(),
  );

  test(
    'verifies the original bytes and routes through Harpy without logging them',
    () async {
      final target = inbox()..initialize();
      final logs = <String>[];
      final app = Harpy()
        ..enableLogging(logBody: true, logHeaders: true, logger: logs.add)
        ..post('/stripe', target.receive);
      addTearDown(() => app.close(force: true));
      final server = await app.serve(host: '127.0.0.1', port: 0);
      final result = await http.post(
        Uri.parse('http://127.0.0.1:${server.port}/stripe'),
        headers: {'stripe-signature': signature},
        body: body,
      );
      expect(result.statusCode, 204);
      expect(logs.join('\n'), contains('[REDACTED]'));
      expect(logs.join('\n'), isNot(contains(signature)));
      expect(logs.join('\n'), isNot(contains('Synthetic payment')));
      expect(
        await target.processNext((event, _) {
          expect(event.id, 'evt_harpy_fixture');
          expect(event.account, account);
          expect(event.type, 'payment_intent.succeeded');
        }),
        isTrue,
      );
    },
  );

  test(
    'rejects changed bytes, stale signatures, malformed events and wrong accounts',
    () async {
      final target = inbox()..initialize();
      final changed = [...body, 0x20];
      expect((await deliver(target, changed, signature)).statusCode, 400);
      expect(
        (await deliver(
          target,
          body,
          sign(body, time: timestamp - 301),
        )).statusCode,
        400,
      );
      expect(
        (await deliver(
          target,
          body,
          sign(body, time: timestamp + 301),
        )).statusCode,
        400,
      );
      final invalid = utf8.encode(
        '{"object":"event","id":"bad","type":"payment"}',
      );
      expect((await deliver(target, invalid, sign(invalid))).statusCode, 400);
      final wrong = utf8.encode(
        '{"object":"event","id":"evt_wrong","type":"payment","account":"acct_other"}',
      );
      expect((await deliver(target, wrong, sign(wrong))).statusCode, 400);
      expect(
        await target.processNext(
          (_, _) => fail('An invalid event was written.'),
        ),
        isFalse,
      );
    },
  );

  test(
    'bounds the body and does not acknowledge a failed receipt write',
    () async {
      final bounded = inbox(maxBodyBytes: body.length - 1)..initialize();
      expect((await deliver(bounded, body, signature)).statusCode, 413);

      final db = sqlite.sqlite3.open(dbPath);
      try {
        db.execute('DROP TABLE _harpy_stripe_inbox');
      } finally {
        db.close();
      }
      expect((await deliver(inbox(), body, signature)).statusCode, 503);
    },
  );

  test(
    'deduplicates concurrent receipts and retries a rolled back effect after restart',
    () async {
      final target = inbox()..initialize();
      final peer = inbox();
      final rotatedHeader = '$signature,v1=${'0' * 64}';
      expect(
        (await Future.wait([
          deliver(target, body, rotatedHeader),
          deliver(peer, body, signature),
        ])).map((result) => result.statusCode),
        everyElement(204),
      );

      final db = sqlite.sqlite3.open(dbPath);
      try {
        db.execute('CREATE TABLE effects (event_id TEXT NOT NULL)');
        expect(
          db
              .select('SELECT count(*) AS count FROM _harpy_stripe_inbox')
              .single['count'],
          1,
        );

        final restarted = inbox();
        await expectLater(
          restarted.processNext((event, transaction) async {
            transaction.execute('INSERT INTO effects VALUES (?)', [event.id]);
            throw StateError('Sensitive callback details');
          }),
          throwsA(
            isA<StripeWebhookInboxException>().having(
              (error) => error.message,
              'message',
              'Stripe delivery processing failed.',
            ),
          ),
        );
        expect(db.select('SELECT * FROM effects'), isEmpty);

        expect(
          await inbox().processNext((event, transaction) {
            transaction.execute('INSERT INTO effects VALUES (?)', [event.id]);
          }),
          isTrue,
        );
        expect((await deliver(peer, body, signature)).statusCode, 204);
        expect(
          await peer.processNext((_, _) => fail('Duplicate effect')),
          isFalse,
        );
        expect(
          db.select('SELECT event_id FROM effects').single['event_id'],
          'evt_harpy_fixture',
        );
        expect(
          db
              .select('SELECT payload FROM _harpy_stripe_inbox')
              .single['payload'],
          isNull,
        );
      } finally {
        db.close();
      }
    },
  );

  test(
    'migrates a legacy receipt to the queue and retries its local effect',
    () async {
      final legacy = sqlite.sqlite3.open(dbPath);
      try {
        legacy
          ..execute('''
        CREATE TABLE _harpy_stripe_inbox (
          account TEXT NOT NULL,
          event_id TEXT NOT NULL,
          payload BLOB,
          received_at INTEGER NOT NULL,
          processed_at INTEGER,
          PRIMARY KEY (account, event_id),
          CHECK ((processed_at IS NULL) = (payload IS NOT NULL))
        )
        ''')
          ..execute(
            'INSERT INTO _harpy_stripe_inbox VALUES (?, ?, ?, ?, NULL)',
            [account, 'evt_harpy_fixture', body, now.millisecondsSinceEpoch],
          )
          ..execute('CREATE TABLE effects (event_id TEXT PRIMARY KEY)');
      } finally {
        legacy.close();
      }
      var time = now;
      DurableWorkQueue queue() => DurableWorkQueue(
        databasePath: dbPath,
        definitions: [StripeWebhookInbox.durableJobDefinition],
        clock: () => time,
      );
      final target = inbox()..initialize();
      final firstWorker = queue()..initialize();
      final job = target.dispatchNext(firstWorker)!;
      expect(target.dispatchNext(firstWorker), isNull);
      expect((await deliver(target, body, signature)).statusCode, 204);
      expect(
        await target.processNext((_, _) => fail('already queued')),
        isFalse,
      );
      final lease = target.claimQueued(firstWorker)!;
      expect(lease.job.id, job.id);
      expect(lease.payload, {'eventId': 'evt_harpy_fixture'});
      expect(
        () => target.processQueued(firstWorker, lease, (
          event,
          transaction,
        ) async {
          transaction.database.execute('INSERT INTO effects VALUES (?)', [
            event.id,
          ]);
        }),
        throwsStateError,
      );
      expect(
        () => target.processQueued(firstWorker, lease, (event, transaction) {
          transaction.database.execute('INSERT INTO effects VALUES (?)', [
            event.id,
          ]);
          throw StateError('fixture rollback');
        }),
        throwsStateError,
      );
      expect(firstWorker.fail(lease).state, DurableJobState.queued);

      time = now.add(const Duration(seconds: 1));
      final restarted = queue();
      final retry = target.claimQueued(restarted)!;
      final completed = target.processQueued(restarted, retry, (
        event,
        transaction,
      ) {
        expect(event.id, 'evt_harpy_fixture');
        expect(event.account, account);
        transaction.database.execute('INSERT INTO effects VALUES (?)', [
          event.id,
        ]);
      });
      expect(completed.state, DurableJobState.succeeded);
      expect((await deliver(target, body, signature)).statusCode, 204);
      expect(target.dispatchNext(restarted), isNull);
      expect(target.claimQueued(restarted), isNull);
      final inspected = restarted.transaction(
        (transaction) => transaction.database
            .select('SELECT event_id, payload FROM _harpy_stripe_inbox')
            .single,
      );
      expect(inspected['event_id'], 'evt_harpy_fixture');
      expect(inspected['payload'], isNull);
    },
  );
}
