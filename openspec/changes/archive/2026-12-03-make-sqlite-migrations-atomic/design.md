## Context

The manager already orders versions and separates apply and rollback callbacks. It creates a schema builder from the connection and writes the version row on that same connection with no per-version transaction.

## Goals / Non-Goals

- Keep each SQLite schema change and corresponding history write in one transaction.
- Preserve previously committed versions if a later version fails.
- Keep cross-process migration locking and additional adapters outside this change.

## Decisions

Use the same SQLite transaction for the schema builder and the version record. Commit once both complete and attempt rollback for any failure, including a callback error. Preserve the original failure if rollback also fails. Read history successfully before executing an apply or rollback callback. Keep the history table and the callback signatures compatible with existing migrations. Document that operations on external connections or other systems are outside the database transaction.
