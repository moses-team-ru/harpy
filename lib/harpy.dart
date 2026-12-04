/// Shelf-based HTTP application framework for Dart.
///
/// Start with `Harpy` for routing and middleware. Use `Database` for
/// persistence, `MigrationManager` for schema changes, and `Task` for
/// scheduled application work.
library harpy;

export 'src/application/bearer_identity.dart';
export 'src/application/browser_forms.dart';
export 'src/application/browser_identity.dart';
export 'src/application/browser_uploads.dart';
export 'src/application/contract_projection.dart';
export 'src/application/operation_contract.dart';
export 'src/application/operation_http.dart'
    hide decodeOperationJson, readOperationBody;
export 'src/application/sqlite_versioned_resource.dart';
export 'src/config/configuration.dart';
export 'src/database/adapters/sqlite_adapter.dart';
export 'src/database/database.dart';
export 'src/database/database_connection.dart';
export 'src/database/migration.dart';
export 'src/database/model.dart';
export 'src/database/model_registry.dart';
export 'src/database/postgres_schema.dart';
export 'src/database/query_builder.dart';
export 'src/database/relationships.dart';
export 'src/harpy.dart';
export 'src/http/request.dart';
export 'src/http/response.dart';
export 'src/mcp/mcp_application.dart';
export 'src/mcp/mcp_approved_action.dart';
export 'src/mcp/mcp_authorization.dart';
export 'src/mcp/mcp_introspection.dart';
export 'src/mcp/mcp_registry.dart';
export 'src/mcp/mcp_server.dart';
export 'src/middleware/auth_middleware.dart';
export 'src/middleware/cors_middleware.dart';
export 'src/middleware/database_middleware.dart';
export 'src/middleware/logging_middleware.dart';
export 'src/middleware/middleware.dart';
export 'src/middleware/scheduler_middleware.dart';
export 'src/observability/http_tracing.dart';
export 'src/observability/otlp_http.dart';
export 'src/providers/provider_readiness.dart';
export 'src/routing/route.dart';
export 'src/routing/router.dart';
export 'src/runs/frozen_run_plan.dart';
export 'src/runs/run_events_http.dart';
export 'src/runs/run_store.dart';
export 'src/runs/runner_qualification.dart';
export 'src/scheduler/task.dart';
export 'src/security/verified_principal.dart';
export 'src/server/harpy_server.dart';
export 'src/webhooks/stripe_webhook_inbox.dart';
export 'src/work/durable_scheduled_task.dart';
export 'src/work/durable_work.dart';
export 'src/work/postgres_durable_work.dart';
