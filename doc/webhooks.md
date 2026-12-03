# Stripe webhooks

`StripeWebhookInbox` receives signed Stripe events and stores them in a
file-backed SQLite inbox. Harpy checks the endpoint secret against the
original request bytes and accepts signatures within five minutes of the
server clock. It returns HTTP 204 after the receipt commits. A repeat
delivery for the same account and event ID gets the same acknowledgement.
[Stripe signature verification](https://docs.stripe.com/webhooks/signature) ·
[Stripe delivery behavior](https://docs.stripe.com/webhooks)

## Mount the endpoint

Set the account ID and endpoint secret in the application environment.
Choose a SQLite file in the application's private data directory. Use HTTPS
for the public endpoint. Keep middleware that consumes or transforms request
bodies out of the webhook's request pipeline.

```dart
import 'dart:io';

import 'package:harpy/harpy.dart';

final inbox = StripeWebhookInbox(
  databasePath: 'data/app.sqlite',
  account: Platform.environment['STRIPE_ACCOUNT_ID']!,
  signingSecrets: [Platform.environment['STRIPE_WEBHOOK_SECRET']!],
)..initialize();

final app = Harpy()..post('/webhooks/stripe', inbox.receive);
```

During secret rotation, pass both active endpoint secrets. The body limit
defaults to 1 MiB and can be set with `maxBodyBytes`. Harpy's logging
middleware masks `Stripe-Signature` and skips bodies when that header is
present. Keep request-body logging disabled on the webhook route.

## Process a committed receipt

Call `processNext` from a worker. The callback writes through the SQLite
connection supplied by Harpy, using the same file as the inbox. Create the
application's effect table through its migrations before running the worker.

```dart
Future<bool> processOne() => inbox.processNext((event, transaction) {
  if (event.type == 'payment_intent.succeeded') {
    transaction.execute(
      'INSERT INTO payment_events (event_id) VALUES (?)',
      [event.id],
    );
  }
});
```

A callback failure rolls back the local effect and leaves the delivery
pending. After completion, Harpy clears the payload and keeps the event
identity for deduplication. Keep the callback limited to local writes on
the supplied connection. Remote side effects need their own idempotency
contract.

## Replay synthetic deliveries

Run `dart test test/webhooks/stripe_webhook_inbox_test.dart` from the
repository root. The test mounts a real Harpy route on loopback, submits
the [fixture body](../test/fixtures/stripe_webhook/payment_succeeded.json)
with its [signature](../test/fixtures/stripe_webhook/stripe-signature.txt),
then reopens the SQLite file to check retry and deduplication. The fixture
uses timestamp `1700000000` and a synthetic signing secret, so the test
injects a fixed clock. Reuse this test as the acceptance check when an
agent changes the adapter or adds its own local effect.
