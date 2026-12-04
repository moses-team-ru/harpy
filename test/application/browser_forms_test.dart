import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/application/browser_forms.dart';
import 'package:harpy/src/application/browser_identity.dart';
import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/routing/router.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

void main() {
  final user = VerifiedPrincipal(
    subject: 'alice',
    issuer: 'https://id.example',
    tenantId: 'one',
  );
  test(
    'browser applies scoped edits, escaped errors, session-bound CSRF and optimistic conflicts',
    () async {
      final now = DateTime.utc(2026, 12, 3);
      var fakeNow = now;
      final sessions = BrowserSessions(
        origin: Uri.parse('https://app.example'),
        clock: () => fakeNow,
      );
      final session = sessions.rotate(
        Request(shelf.Request('GET', Uri.parse('https://app.example/login'))),
        user,
      );
      final cookie = sessions.sessionCookie(session).split(';').first;
      final router = Router();
      var value = 'Current title';
      var version = 1;
      var writes = 0;
      var reads = 0;
      final operation =
          ApplicationOperation<Map<String, Object?>, Map<String, Object?>>(
            id: 'tickets.edit',
            version: 1,
            input: OperationSchema({
              'id': OperationField(OperationFieldKind.integer, required: true),
              'version': OperationField(
                OperationFieldKind.integer,
                required: true,
              ),
              'title': OperationField(
                OperationFieldKind.text,
                nullable: true,
                minLength: 5,
              ),
              'secret': OperationField(
                OperationFieldKind.text,
                sensitive: true,
                minLength: 25,
              ),
            }),
            output: OperationSchema({}),
            decode: (input) => input,
            execute: (context, input) {
              if (context.principal?.tenantId != 'one' || input['id'] != 42) {
                throw OperationProblem(
                  'ticket.not_found',
                  404,
                  'Ticket not found',
                );
              }
              if (input['version'] != version) {
                throw OperationProblem(
                  'ticket.stale_version',
                  409,
                  'Ticket changed',
                );
              }
              if (input.containsKey('title')) {
                value = input['title'] as String? ?? '';
              }
              writes++;
              version++;
              return {};
            },
            encode: (result) => result,
          );
      BrowserOperationForm(
        operation: operation,
        sessions: sessions,
        layout: BrowserFormLayout(
          title: 'Edit ticket',
          columns: 2,
          theme: BrowserFormTheme.dark,
          sections: [
            BrowserFormSection('Details', [
              const BrowserFormField(
                'title',
                'Title',
                help: 'Shown in the ticket list',
              ),
              const BrowserFormField(
                'secret',
                'Secret',
                control: FormControl.password,
              ),
            ]),
          ],
        ),
        path: '/tickets/:id/edit',
        successPath: '/tickets',
        versionField: 'version',
        load: (context, route) {
          reads++;
          if (context.principal?.tenantId != 'one' || route['id'] != 42) {
            throw OperationProblem('ticket.not_found', 404, 'Ticket not found');
          }
          return {
            'title': value,
            'version': version,
            'secret': 'loaded-private-value',
          };
        },
      ).register(router);

      Future<shelf.Response> send(
        String method, {
        String path = '/tickets/42/edit',
        String origin = 'https://app.example',
        String? csrf,
        String form = '__version=1',
      }) async => router.toHandler()(
        shelf.Request(
          method,
          Uri.parse('https://app.example$path'),
          headers: {
            'cookie': cookie,
            'origin': origin,
            'content-type': 'application/x-www-form-urlencoded',
          },
          body: method == 'POST'
              ? '${csrf == null ? '' : '__csrf=$csrf&'}$form'
              : null,
        ),
      );

      final display = await send('GET');
      final initialMarkup = await display.readAsString();
      expect(display.statusCode, 200);
      expect(initialMarkup, contains('for="field-title"'));
      expect(initialMarkup, contains('value="Current title"'));
      expect(initialMarkup, isNot(contains('loaded-private-value')));
      expect((await send('GET', path: '/tickets/43/edit')).statusCode, 404);
      final beforeDenied = reads;
      expect((await send('POST')).statusCode, 403);
      expect(
        (await send(
          'POST',
          csrf: session.csrfToken,
          origin: 'https://other.example',
        )).statusCode,
        403,
      );
      expect(
        (await send(
          'POST',
          csrf: session.csrfToken,
          form: '__version=1&title=a&title=b',
        )).statusCode,
        400,
      );
      expect(reads, beforeDenied);
      expect(writes, 0);
      final invalid = await send(
        'POST',
        csrf: session.csrfToken,
        form: '__version=1&title=%3Cexample%3E&secret=private',
      );
      final invalidMarkup = await invalid.readAsString();
      expect(invalid.statusCode, 422);
      expect(invalidMarkup, contains('&lt;example&gt;'));
      expect(invalidMarkup, contains('href="#field-secret"'));
      expect(invalidMarkup, isNot(contains('private')));
      final update = await send(
        'POST',
        csrf: session.csrfToken,
        form: '__version=1&title=Updated',
      );
      expect(update.statusCode, 303);
      expect(update.headers['location'], '/tickets');
      expect(value, 'Updated');
      final conflict = await send(
        'POST',
        csrf: session.csrfToken,
        form: '__version=1&title=Stale+draft',
      );
      final conflictMarkup = await conflict.readAsString();
      expect(conflict.statusCode, 409);
      expect(conflictMarkup, contains('Current saved values'));
      expect(conflictMarkup, contains('Stale draft'));
      expect(conflictMarkup, contains('name="__version" value="2"'));
      expect(writes, 1);
      final clear = await send(
        'POST',
        csrf: session.csrfToken,
        form: '__version=2&__mode_title=clear',
      );
      expect(clear.statusCode, 303);
      expect(value, isEmpty);
      fakeNow = now.add(const Duration(hours: 1));
      expect((await send('POST', csrf: session.csrfToken)).statusCode, 401);
    },
  );

  test(
    'OIDC binds PKCE, browser state, nonce, audience and a one-time callback',
    () async {
      final now = DateTime.utc(2026, 12, 3);
      final sessions = BrowserSessions(
        origin: Uri.parse('https://app.example'),
        clock: () => now,
      );
      var exchanged = false;
      String? nonce;
      String? challenge;
      final signIn = OidcBrowserSignIn(
        sessions: sessions,
        issuer: user.issuer,
        authorizationEndpoint: Uri.parse('${user.issuer}/authorize'),
        clientId: 'harpy',
        redirectUri: Uri.parse('https://app.example/callback'),
        exchange:
            ({required code, required verifier, required redirectUri}) async {
              expect(code, 'authorized-code');
              expect(
                base64Url
                    .encode(sha256.convert(ascii.encode(verifier)).bytes)
                    .replaceAll('=', ''),
                challenge,
              );
              exchanged = true;
              return VerifiedOidcIdentity(
                issuer: user.issuer,
                subject: user.subject,
                audience: ['harpy'],
                nonce: nonce!,
                expiresAt: now.add(const Duration(minutes: 2)),
                issuedAt: now,
              );
            },
        resolveMembership: (_) => user,
      );
      final begin = signIn.begin(
        Request(shelf.Request('GET', Uri.parse('https://app.example/login'))),
      );
      final cookie = begin.headers['set-cookie']!.split(';').first;
      final params = Uri.parse(begin.headers['location']!).queryParameters;
      nonce = params['nonce'];
      challenge = params['code_challenge'];
      expect(params['code_challenge_method'], 'S256');
      Request callback({String? state, bool attachCookie = true}) {
        final path = Uri.parse('https://app.example/callback').replace(
          queryParameters: {
            'code': 'authorized-code',
            'state': state ?? params['state'],
          },
        );
        return Request(
          shelf.Request(
            'GET',
            path,
            headers: {if (attachCookie) 'cookie': cookie},
          ),
        );
      }

      await expectLater(
        signIn.callback(callback(state: 'unrelated')),
        throwsA(isA<OperationProblem>()),
      );
      await expectLater(
        signIn.callback(callback(attachCookie: false)),
        throwsA(isA<OperationProblem>()),
      );
      expect(exchanged, isFalse);
      final signedIn = await signIn.callback(callback());
      expect(exchanged, isTrue);
      expect(signedIn.statusCode, 303);
      expect(signedIn.headersAll['set-cookie'], hasLength(2));
      await expectLater(
        signIn.callback(callback()),
        throwsA(isA<OperationProblem>()),
      );
      final router = Router();
      BrowserIdentityRoutes(signIn: signIn).register(router);
      final issued = signedIn.headersAll['set-cookie']!.first.split(';').first;
      final request = Request(
        shelf.Request(
          'GET',
          Uri.parse('https://app.example/tickets'),
          headers: {'cookie': issued},
        ),
      );
      final active = sessions.require(request);
      final signedOut = await router.toHandler()(
        shelf.Request(
          'POST',
          Uri.parse('https://app.example/logout'),
          headers: {
            'cookie': issued,
            'origin': 'https://app.example',
            'content-type': 'application/x-www-form-urlencoded',
          },
          body: '__csrf=${active.csrfToken}',
        ),
      );
      expect(signedOut.statusCode, 303);
      expect(signedOut.headers['set-cookie'], contains('Max-Age=0'));
      expect(() => sessions.require(request), throwsA(isA<OperationProblem>()));
    },
  );

  test(
    'OIDC does not establish a session if membership resolution outlasts the token',
    () async {
      final now = DateTime.utc(2026, 12, 3);
      final expiresAt = now.add(const Duration(seconds: 1));
      var currentTime = now;
      final sessions = BrowserSessions(
        origin: Uri.parse('https://app.example'),
        clock: () => currentTime,
      );
      Map<String, String>? authorizeParams;
      final signIn = OidcBrowserSignIn(
        sessions: sessions,
        issuer: user.issuer,
        authorizationEndpoint: Uri.parse('${user.issuer}/authorize'),
        clientId: 'harpy',
        redirectUri: Uri.parse('https://app.example/callback'),
        exchange:
            ({required code, required verifier, required redirectUri}) async =>
                VerifiedOidcIdentity(
                  issuer: user.issuer,
                  subject: user.subject,
                  audience: ['harpy'],
                  nonce: authorizeParams!['nonce']!,
                  expiresAt: expiresAt,
                  issuedAt: now,
                ),
        resolveMembership: (_) async {
          currentTime = expiresAt;
          return user;
        },
      );
      final begin = signIn.begin(
        Request(shelf.Request('GET', Uri.parse('https://app.example/login'))),
      );
      authorizeParams = Uri.parse(begin.headers['location']!).queryParameters;
      final callback = Request(
        shelf.Request(
          'GET',
          signIn.redirectUri.replace(
            queryParameters: {
              'code': 'fixture',
              'state': authorizeParams['state'],
            },
          ),
          headers: {'cookie': begin.headers['set-cookie']!.split(';').first},
        ),
      );
      await expectLater(
        signIn.callback(callback),
        throwsA(
          isA<OperationProblem>().having(
            (problem) => problem.status,
            'status',
            401,
          ),
        ),
      );
      expect(currentTime, expiresAt);
    },
  );
}
