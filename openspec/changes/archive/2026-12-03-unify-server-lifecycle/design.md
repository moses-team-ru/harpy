## Context

Both public start methods build the same Shelf pipeline. Only `listen` currently assigns `_server`, and `isRunning` stays false while its bind is pending.

## Goals / Non-Goals

- Track pending and bound servers and handle start, failure, and close interleavings.
- Preserve the existing method signatures and the acceptance of port zero through `serve`.
- Leave task cancellation policies and database reconnection semantics outside this change.

## Decisions

Use a common managed bind path. Reserve ownership before awaiting the bind and release it on failure or completed shutdown. Keep the actual server available through `serve`. Coordinate concurrent close calls so cleanup runs once, and wait for a pending bind before closing its result. The caller that started the server receives any bind error. Document what callers should do when they access the returned raw server.
