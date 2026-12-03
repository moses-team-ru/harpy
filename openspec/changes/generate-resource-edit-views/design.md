## Context

The first ticket scaffold produces a read-only screen. The next screen should exercise a real write without expanding Harpy into a general visual design tool.

## Decisions

Generate a form from the declared editable fields, plus validation feedback and a shared application command. Require a supported browser authentication mechanism and a CSRF check for browser form submissions. Authorize the specific record for the verified caller before writing. The scaffold tests must verify invalid submissions and cross-tenant edits against the same disposable database. Keep form templates editable. Use generator conflict handling when regenerating files. Runtime MCP write operations continue to follow the separate approval and idempotency proposal.
