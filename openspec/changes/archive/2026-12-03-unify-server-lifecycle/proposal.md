# Unify the Harpy Server Lifecycle

## Why

`Harpy.listen` stores a managed server, but `Harpy.serve` returns a server outside that lifecycle. Concurrent starts can also pass the running check before the first bind completes.

## What Changes

- Track the HTTP server from either entry point and close it through `Harpy.close`.
- **BREAKING** Permit only one pending or running server per Harpy instance.
- Make shutdown during startup deterministic and allow retries after bind failures.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `server-configuration` covers ownership, startup, and shutdown through both public entry points.

## Impact

`serve` continues to return the underlying `HttpServer`. Code that intentionally starts multiple servers from a single Harpy instance will need separate instances. Existing host, port, TLS, and sharing options remain available.
