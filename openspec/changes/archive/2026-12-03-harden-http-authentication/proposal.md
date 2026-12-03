# Harden HTTP Authentication

## Why

Built-in authentication treats Basic Auth as a placeholder and accepts a custom Bearer validator that completes without checking its return value. Request logging can also emit credential headers.

## What Changes

- **BREAKING** Require an explicit credential validator for Basic Auth and explicit Boolean approval from custom Bearer validators.
- Keep the built-in HS256 path and reject malformed or rejected credentials with a generic HTTP 401 response.
- Redact credential headers when request header logging is enabled.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `middleware` defines credential validation and request header redaction.

## Impact

Affects `Harpy.enableAuth`, the public `auth` helper, `AuthMiddleware`, and `LoggingMiddleware`. Consumers using a throw-on-failure Bearer callback must update it to return explicit approval.
