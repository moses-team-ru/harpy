## Context

The CLI remains the source of project facts. A local MCP adapter is useful when an agent can call tools but has limited shell access or benefits from structured discovery.

## Decisions

Prefer stdio with an explicitly selected workspace. Register a fixed initial tool set for project metadata and diagnostics. Keep the CLI and MCP adapters on the same read-only inspection service. Validate requested paths after canonicalization and reject paths outside the selected project. Keep application credentials, raw logs, arbitrary SQL, and shell execution outside the tool set. The development server starts independently of the application's router and is disabled unless launched explicitly.
