import 'dart:io';

import 'package:harpy/harpy.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Mounts one tenant-scoped edit operation for browser and JSON clients.
///
/// The caller provisions the table with a (tenant_id, id) primary key and a
/// nonnegative version column. Configure real OIDC signature verification and
/// a trusted issuer-to-tenant membership policy at deployment.
void mountProtectedTickets(
  Harpy app, {
  required sqlite.Database database,
  required Uri browserOrigin,
  required String issuer,
  required Uri authorizationEndpoint,
  required String clientId,
  required OidcCodeExchange exchangeCode,
  required OidcMembershipResolver browserMembership,
  required BearerOperationIdentity bearerIdentity,
}) {
  final sessions = BrowserSessions(origin: browserOrigin);
  app.browserIdentity(
    BrowserIdentityRoutes(
      signIn: OidcBrowserSignIn(
        sessions: sessions,
        issuer: issuer,
        authorizationEndpoint: authorizationEndpoint,
        clientId: clientId,
        redirectUri: browserOrigin.resolve('/auth/callback'),
        exchange: exchangeCode,
        resolveMembership: browserMembership,
      ),
    ),
  );

  final tickets = SqliteVersionedResource(
    database: database,
    table: 'tickets',
    editableColumns: ['title'],
    canEdit: (principal, _) => principal.permissions.contains('tickets:edit'),
  );
  final ticketVersion = OperationField(
    OperationFieldKind.integer,
    required: true,
    minimum: 0,
  );
  final ticketId = OperationField(
    OperationFieldKind.integer,
    required: true,
    minimum: 1,
  );
  final title = OperationField(
    OperationFieldKind.text,
    minLength: 1,
    maxLength: 120,
    trim: true,
  );
  final edit =
      ApplicationOperation<
        ({int id, int version, String? title}),
        Map<String, Object?>
      >(
        id: 'tickets.edit',
        version: 1,
        input: OperationSchema({
          'id': ticketId,
          'version': ticketVersion,
          'title': title,
        }),
        output: OperationSchema({
          'id': ticketId,
          'version': ticketVersion,
          'title': title,
        }),
        authorize: (context) =>
            context.principal?.permissions.contains('tickets:edit') ?? false,
        decode: (values) => (
          id: values['id']! as int,
          version: values['version']! as int,
          title: values['title'] as String?,
        ),
        execute: (context, input) => tickets.update(
          context.principal!,
          input.id,
          expectedVersion: input.version,
          values: {if (input.title case final value?) 'title': value},
        ),
        encode: (result) => result,
      );
  app
    ..operation(
      HttpOperationBinding(
        operation: edit,
        method: 'PATCH',
        path: '/api/tickets/:id',
        resolveIdentity: bearerIdentity.resolve,
      ),
    )
    ..operationForm(
      BrowserOperationForm(
        operation: edit,
        sessions: sessions,
        layout: BrowserFormLayout(
          title: 'Edit ticket',
          sections: [
            BrowserFormSection('Ticket details', [
              const BrowserFormField('title', 'Title'),
            ]),
          ],
        ),
        path: '/tickets/:id/edit',
        versionField: 'version',
        load: (context, route) =>
            tickets.load(context.principal!, route['id']!),
      ),
    );
}

/// Exercises the protected route in-process with no identity provider.
Future<void> main() async {
  final app = Harpy();
  final database = sqlite.sqlite3.openInMemory();
  try {
    database.execute('''
      CREATE TABLE tickets (
      tenant_id TEXT NOT NULL,
      id INTEGER NOT NULL,
      title TEXT NOT NULL,
      version INTEGER NOT NULL DEFAULT 0 CHECK (version >= 0),
      PRIMARY KEY (tenant_id, id)
    )''');
    const issuer = 'https://identity.example.invalid';
    final origin = Uri.parse('https://tickets.example.invalid');
    mountProtectedTickets(
      app,
      database: database,
      browserOrigin: origin,
      issuer: issuer,
      authorizationEndpoint: Uri.parse('$issuer/authorize'),
      clientId: 'tickets-example',
      // The standalone demo accepts no credentials. Inject verified identity
      // adapters and a trusted membership policy when mounting real routes.
      exchangeCode:
          ({required code, required verifier, required redirectUri}) async =>
              null,
      browserMembership: (_) => null,
      bearerIdentity: BearerOperationIdentity(
        issuer: issuer,
        audience: 'tickets-example',
        verify: (_) => null,
        resolveMembership: (_) => null,
      ),
    );
    final response = await app.router.toHandler()(
      shelf.Request(
        'PATCH',
        origin.resolve('/api/tickets/1'),
        headers: {'content-type': 'application/json'},
        body: '{"version":0,"title":"My ticket"}',
      ),
    );
    if (response.statusCode != HttpStatus.unauthorized) {
      throw StateError('Expected HTTP 401, received ${response.statusCode}');
    }
    stdout.writeln('Unauthenticated ticket edit returned HTTP 401');
  } finally {
    database.close();
    await app.close();
  }
}
