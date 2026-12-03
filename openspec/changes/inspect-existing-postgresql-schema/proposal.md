# Inspect an Existing PostgreSQL Schema

## Why

Agents working with existing applications can invent columns or treat an existing schema as a new one. Harpy needs a way to tell the agent what exists before it proposes code or migrations.

## What Changes

- Add explicit PostgreSQL schema inspection for configured schemas.
- Report columns, keys, and relations as a structured snapshot.
- Add a snapshot comparison that reports potential compatibility and data-loss concerns for human review.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `persistence` defines safe inspection and comparison of existing PostgreSQL schemas.

## Impact

This change provides a metadata path for existing PostgreSQL databases. Runtime PostgreSQL support and applying migrations remain separate decisions.
