import 'package:harpy/harpy.dart';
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
