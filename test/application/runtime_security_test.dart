import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/application/bearer_identity.dart';
import 'package:harpy/src/application/browser_identity.dart';
import 'package:harpy/src/application/browser_uploads.dart';
import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/application/sqlite_versioned_resource.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/http/response.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  const issuer = 'https://id.example';
  final user = VerifiedPrincipal(
    subject: 'alice',
    issuer: issuer,
    tenantId: 'one',
  );
  final other = VerifiedPrincipal(
    subject: 'alice',
    issuer: issuer,
    tenantId: 'two',
  );
  final now = DateTime.utc(2026, 12, 3);

  test(
    'HTTP bearer verification enforces issuer, audience, expiry and scopes',
    () async {
      final resolver = BearerOperationIdentity(
        issuer: issuer,
        audience: 'tickets',
        requiredScopes: ['ticket:write'],
        verify: (value) => VerifiedAccessToken(
          issuer: value == 'wrong-issuer' ? 'https://other.example' : issuer,
          subject: user.subject,
          audiences: [if (value == 'wrong-audience') 'billing' else 'tickets'],
          expiresAt: value == 'expired'
              ? now
              : now.add(const Duration(seconds: 1)),
          scopes: [
            if (value == 'wrong-scope') 'ticket:read' else 'ticket:write',
          ],
        ),
        resolveMembership: (_) => user,
        clock: () => now,
      );
      Future<VerifiedPrincipal?> resolve(String authorization) =>
          resolver.resolve(
            Request(
              shelf.Request(
                'POST',
                Uri.parse('https://app.example/api'),
                headers: {
                  'authorization': authorization,
                  'x-tenant-id': 'some-untrusted-tenant',
                },
              ),
            ),
          );
      for (final invalid in [
        'invalid',
        'Bearer wrong-issuer',
        'Bearer wrong-audience',
        'Bearer expired',
        'Bearer fixture, Bearer fixture',
      ]) {
        expect(await resolve(invalid), isNull);
      }
      await expectLater(
        resolve('Bearer wrong-scope'),
        throwsA(
          isA<OperationProblem>().having(
            (problem) => problem.code,
            'code',
            'operation.insufficient_scope',
          ),
        ),
      );
      final verified = await resolve('Bearer fixture');
      expect(verified?.tenantId, 'one');
      expect(verified?.scopes, {'ticket:write'});
    },
  );

  test(
    'Bearer authentication rejects expiry during membership resolution',
    () async {
      final expiresAt = now.add(const Duration(seconds: 1));
      var currentTime = now;
      final resolver = BearerOperationIdentity(
        issuer: issuer,
        audience: 'tickets',
        verify: (_) => VerifiedAccessToken(
          issuer: issuer,
          subject: user.subject,
          audiences: ['tickets'],
          expiresAt: expiresAt,
          scopes: const [],
        ),
        resolveMembership: (_) async {
          currentTime = expiresAt;
          return user;
        },
        clock: () => currentTime,
      );
      final request = Request(
        shelf.Request(
          'POST',
          Uri.parse('https://app.example/api'),
          headers: {'authorization': 'Bearer fixture'},
        ),
      );
      expect(await resolver.resolve(request), isNull);
      expect(currentTime, expiresAt);
    },
  );

  test('SQLite optimistic edits keep tenant and version checks atomic', () {
    final database = sqlite3.openInMemory();
    addTearDown(database.close);
    database
      ..execute(
        'CREATE TABLE tickets (tenant_id TEXT, id INTEGER, version INTEGER, title TEXT, PRIMARY KEY(tenant_id, id), UNIQUE(tenant_id, title))',
      )
      ..execute(
        "INSERT INTO tickets VALUES ('one', 42, 1, 'First'), ('one', 43, 1, 'Second'), ('two', 44, 1, 'Outside')",
      );
    final resource = SqliteVersionedResource(
      database: database,
      table: 'tickets',
      editableColumns: ['title'],
      canEdit: (_, row) => row['id'] != 43,
    );
    Matcher problem(String code) =>
        isA<OperationProblem>().having((problem) => problem.code, 'code', code);
    expect(
      () => resource.update(
        user,
        44,
        expectedVersion: 1,
        values: {'title': 'Invalid'},
      ),
      throwsA(problem('resource.not_found')),
    );
    expect(
      () => resource.update(
        user,
        42,
        expectedVersion: 1,
        values: {'tenant_id': 'two'},
      ),
      throwsA(problem('operation.invalid_input')),
    );
    expect(
      () => resource.update(
        user,
        42,
        expectedVersion: 1,
        values: {'title': 'Second'},
      ),
      throwsA(problem('resource.constraint_conflict')),
    );
    expect(resource.load(user, 42)['title'], 'First');
    expect(
      resource.update(
        user,
        42,
        expectedVersion: 1,
        values: {'title': 'Updated'},
      ),
      containsPair('version', 2),
    );
    expect(
      () => resource.update(
        user,
        42,
        expectedVersion: 1,
        values: {'title': 'Stale'},
      ),
      throwsA(problem('resource.stale_version')),
    );
    expect(resource.load(user, 42)['title'], 'Updated');
    expect(resource.load(other, 44)['title'], 'Outside');
  });

  test(
    'multipart rejects unauthorized, truncated and oversized input and scopes accepted handles',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'harpy-quarantine-test',
      );
      addTearDown(() => root.delete(recursive: true));
      final sessions = BrowserSessions(
        origin: Uri.parse('https://app.example'),
      );
      final session = sessions.rotate(
        Request(shelf.Request('GET', Uri.parse('https://app.example/'))),
        user,
      );
      var timestamp = now;
      var scans = 0;
      final store = await BrowserUploadStore.open(
        privateRoot: root,
        allowedTypes: ['application/pdf'],
        maxFileBytes: 64,
        maxTenantBytes: 128,
        clock: () => timestamp,
        scan: (file, media) async {
          scans++;
          final bytes = await file.readAsBytes();
          return media == 'application/pdf' &&
              !ascii.decode(bytes).contains('denied');
        },
      );
      addTearDown(store.close);
      final endpoint = BrowserUploadEndpoint(
        sessions: sessions,
        store: store,
        operation: 'tickets.edit',
        maxRequestBytes: 1024,
        authorize: (context) => context.principal?.tenantId == 'one',
      );

      const boundary = 'test-marker';
      final firstCsrf =
          '--$boundary\r\nContent-Disposition: form-data; name="__csrf"\r\n\r\n${session.csrfToken}\r\n';
      String filePart(String content, {String mediaType = 'application/pdf'}) =>
          '--$boundary\r\nContent-Disposition: form-data; name="file"; filename="../private.pdf"\r\n'
          'Content-Type: $mediaType\r\n\r\n$content\r\n';
      const end = '--$boundary--\r\n';
      Future<shelf.Response> submit(
        String body, {
        String? origin = 'https://app.example',
      }) {
        final bytes = ascii.encode(body);
        // Exercise split boundaries and split header lines with each request.
        final chunks = [
          for (var i = 0; i < bytes.length; i += 11)
            bytes.skip(i).take(11).toList(),
        ];
        return endpoint.handle(
          Request(
            shelf.Request(
              'POST',
              Uri.parse('https://app.example/stage'),
              headers: {
                'cookie': sessions.sessionCookie(session).split(';').first,
                if (origin != null) 'origin': origin,
                'content-type': 'multipart/form-data; boundary=$boundary',
              },
              body: Stream<List<int>>.fromIterable(chunks),
            ),
          ),
          Response(),
        );
      }

      expect((await submit(filePart('%PDF-1.7 valid') + end)).statusCode, 403);
      expect(
        (await submit(firstCsrf + filePart('%PDF-1.7 valid'))).statusCode,
        400,
      );
      expect(
        (await submit(
          firstCsrf + filePart('%PDF-1.7 ${'x' * 70}') + end,
        )).statusCode,
        413,
      );
      expect(
        (await submit(firstCsrf + filePart('not a PDF') + end)).statusCode,
        422,
      );
      expect(scans, 0);
      expect(
        (await submit(
          firstCsrf + filePart('%PDF-1.7 denied') + end,
        )).statusCode,
        422,
      );
      const original = '%PDF-1.7 valid\r\n--${boundary}false-delimiter';
      final accepted = await submit(firstCsrf + filePart(original) + end);
      expect(accepted.statusCode, 201);
      final result =
          jsonDecode(await accepted.readAsString()) as Map<String, Object?>;
      final attachments = result['attachments']! as List<Object?>;
      final registered = attachments.single! as Map<String, Object?>;
      final handle = registered['handle']! as String;
      expect(registered, isNot(contains('filename')));
      expect(
        () => store.requireAttachment(
          handle,
          principal: other,
          operation: 'tickets.edit',
        ),
        throwsA(isA<OperationProblem>()),
      );
      expect(
        () => store.requireAttachment(
          handle,
          principal: user,
          operation: 'tickets.delete',
        ),
        throwsA(isA<OperationProblem>()),
      );
      final file = store.requireAttachment(
        handle,
        principal: user,
        operation: 'tickets.edit',
      );
      expect(await ascii.decodeStream(file.read()), original);
      timestamp = now.add(const Duration(hours: 2));
      await store.cleanup();
      expect(
        () => store.requireAttachment(
          handle,
          principal: user,
          operation: 'tickets.edit',
        ),
        throwsA(isA<OperationProblem>()),
      );
    },
  );
}
