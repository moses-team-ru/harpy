## Context

The middleware has two credential paths. The JWT path can validate a token with the configured secret. Custom validation and Basic Auth need explicit acceptance rules. The header logger has a separate path to the original request headers.

## Goals / Non-Goals

- Define which configuration and validator results allow a protected request through.
- Keep validator internals out of client error responses and credentials out of header logs.
- Leave authorization policies, new JWT algorithms, and request body logging outside this change.

## Decisions

Use typed callbacks that can return Boolean results synchronously or asynchronously. Require a dedicated Basic validator and retain custom Bearer validation precedence over built-in HS256. Catch credential parsing and validation failures at the authentication boundary. Invoke the downstream handler after that boundary so application errors follow ordinary HTTP error handling.

Preserve the excluded-path behavior and existing successful request context keys. Redact credential header values in the log output while retaining the original request for downstream middleware.
