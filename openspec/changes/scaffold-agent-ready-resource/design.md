## Context

The first product workflow starts when a coding agent receives a feature request and ends when a developer can inspect a small diff and reproduce the result. Harpy's existing scaffold, SQLite support, router, and OpenSpec workflow provide the baseline. The deployed application may later expose selected business operations through the separately proposed MCP tool server.

## Reference products

| Product | What the product documents | What Harpy can test |
| --- | --- | --- |
| Rails | Resource scaffolds, test fixtures, and a generator preview | A resource generator that produces an inspectable plan and editable files |
| Django | Model-based internal admin, form and template conventions, and legacy database introspection | A browser view for inspection and a path to adopt an existing schema |
| Symfony | Makers, queued message handling, and the Mate development CLI, which can inspect artifacts even if the app fails to boot | Machine-readable diagnostics that work before successful startup |
| Laravel Boost and Tidewave | Framework-aware schema, diagnostics, and versioned documentation or runtime tools for coding agents | Context derived from the actual local project and a repeatable verification loop |
| Serverpod | Typed Dart generation, migrations, and agent setup | Whether a single Dart workflow for a web view, HTTP API, and intentionally published tool is valuable for internal apps |
| Convex | Agent skills for schema and verification, including negative authorization test workflows | Whether built-in project commands and fixtures reduce agent intervention and review work |

These observations establish useful product patterns. They do not establish the frequency of these problems among Harpy's target users.

## Product problems and decisions

| Problem | Product decision | Evidence to collect |
| --- | --- | --- |
| Agents guess routes, schema, or verification commands | Expose project facts through a versioned CLI that works before the application boots | The agent diagnoses a broken project from declared paths and a stable diagnostic code |
| A feature spans migration, business code, API, and view | Generate a reviewable resource from one small declaration and reuse the business operation and policy across surfaces | The same data and access rules hold in HTTP tests and browser checks |
| A working demo can hide authorization or data-loss bugs | Verify behavior with disposable state, two tenant identities, and negative tests | Tests reject requests outside the caller's scope and preserve existing fixture rows when a field is added |
| Existing databases and external systems have contracts of their own | Inspect PostgreSQL metadata using restricted access and replay one webhook provider's contract locally | The agent uses the real schema and handles duplicate deliveries without repeating a committed effect |
| A coding agent needs project context while a runtime agent needs controlled business actions | Keep local development MCP scoped to the selected workspace and deploy business MCP with explicitly registered tools | A local tool cannot reach another workspace and a deployed caller cannot reach another tenant |
| Retried or poorly scoped operations can repeat external effects | Require action-level authorization, approval for sensitive changes, and durable idempotency | Concurrent retries start at most one effect, and uncertain outcomes can be reconciled |

## Delivery sequence

The target architecture records hard prerequisites and merge gates for these
changes, including the approval gate for write-capable MCP tools.
[Merge dependency map](../define-target-framework-architecture/design.md#dependencies-and-merge-gates)

1. Record the benchmark baseline and agree on acceptance tests for the ticket fixture before changing the CLI. Map the fixture scenarios to checks through `define-harpy-spec`.
2. Establish the shared metadata contract in `inspect-project-for-agents` and independent verification in `run-verified-agent-tasks`. Build the first resource scaffold on the same contract and use the harness to compare the workflow with the baseline.
3. Use pilot results to prioritize `inspect-existing-postgresql-schema`, `receive-verifiable-webhooks`, and `generate-resource-edit-views`. Each can be evaluated separately once the ticket fixture is in place.
4. Add `expose-local-development-tools` after the inspection contract stabilizes and an agent workflow benefits from the adapter. Develop `add-mcp-tool-server` over the same authorized ticket query after its contract is proven.
5. Implement `support-approved-agent-actions` before publishing sensitive write operations through MCP. Verify approval binding, concurrent retries, and failure recovery first.

## Goals / Non-Goals

- Prove the loop from feature description to inspectable diff and reproducible application behavior.
- Start with a read-only ticket list, synthetic SQLite data, and server-rendered HTML.
- Keep editing and deletion, live production connectors, remote MCP, and arbitrary UI generation outside the first slice.

## Decisions

### Generated resource

A small data declaration defines the fields needed by the example and generates typed Dart source. Choose the input format after agreeing on the shared offline inspection contract. Keep generator templates and migration identifiers deterministic across reruns. Generate source files with conventional names and explicit ownership. Preview files before applying. If a destination already contains a different file, report the conflict before writing any generated file. An identical rerun has no changes. Leave generated OpenSpec drafts available for review and use executable checks to verify their current contract.

Both HTTP and HTML use the same application read service and data access policy. Runtime tests exercise two identities in separate tenants. Display fields are explicit and the view escapes user-controlled values. Seed data is synthetic and the verification harness uses a disposable database. The development agent can inspect the manifest and test reports through CLI output. It receives no database connection secrets or record data through the inspection command.

### Development and runtime access

The first development interface is the CLI with a structured output mode that agents can use before the app boots. The same ticket task exercises native and ACP profiles, provider login and headless authentication where supported, and multi-agent modes through `connect-agent-providers` and `coordinate-agent-runs`. An optional local development MCP adapter can expose the same bounded inspection tools. Deployed business MCP remains governed by explicit tool registration and the runtime access proposal. Resource generation leaves runtime tool registration explicit.

### How to evaluate the product hypothesis

Use the same agent, model configuration, prompts, budgets, and acceptance tests for the existing scaffold and the proposed workflow. Start each run with a clean repository. Include tasks to build a list over an existing fixture schema, add a field without losing existing rows, and diagnose a failed build or migration. Measure acceptance-test pass rate, time to verified behavior, human interventions, and invalid or destructive actions. Include a separate review of the resulting diff for changes unrelated to the task. Report results as task evidence and use them to decide whether to prioritize existing databases, integrations, or richer views.

The plain-scaffold baseline is recorded by `.github/scripts/check_scaffold.py`.
A fresh generated application returns 200 from `/health` and 404 from both
`/tickets` and `/api/tickets`. After replacing the fixture entry point with
one that exits with status 23, the local project command propagates that
status and offline inspection still reports the committed declarations
present in the fixture. The paired agent baseline still needs the synthetic
two-tenant database and independent checks for scoped reads, HTML escaping,
and preserving existing rows through a migration.

## Sources

- [Rails generators and templates](https://guides.rubyonrails.org/generators.html)
- [Django admin](https://docs.djangoproject.com/en/6.0/ref/contrib/admin/)
- [Django legacy database integration](https://docs.djangoproject.com/en/6.0/howto/legacy-databases/)
- [Symfony Maker](https://symfony.com/bundles/SymfonyMakerBundle)
- [Symfony Messenger](https://symfony.com/doc/current/messenger.html)
- [Serverpod project workflow](https://docs.serverpod.dev/how-it-works)
