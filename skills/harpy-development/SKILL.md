---
name: harpy-development
description: Build and maintain Dart applications with Harpy. Use to explore changes, plan tasks and specs, implement and review changes, or work with Harpy setup, HTTP, data, scheduling, and security.
---

# Harpy Development

Check whether the checkout contains the framework itself or an application
that depends on it. Inspect the application's existing entry point, routes,
configuration, and tests before choosing an example. In the framework
checkout, show usage with an example or scaffold a separate application
when requested.

Load the reference that fits the requested work.

- [Brainstorm](references/brainstorm.md) to compare approaches and clarify scope.
- [Planning](references/planning.md) to write task checklists, specs, and acceptance criteria.
- [Critical review loop](references/critical-review-loop.md) to implement in slices, fix review findings, and verify again.
- [Code review](references/code-review.md) to find correctness issues and unnecessary complexity.

- [Setup](references/setup.md) for scaffolding, configuration, and starting a project.
- [Resource](references/resource.md) for routes, handlers, middleware, and HTTP tests.
- [Data](references/data.md) for adapters, migrations, and existing database schemas.
- [Checks](references/checks.md) for scheduled tasks, verification, and reviewing a candidate.
- [Security](references/security.md) for hardening a deployment and reviewing a change for security risks.

Harpy exposes the same workflows through `harpy skill` and the
`harpy_skill` development MCP tool. Use the linked task specification
as acceptance criteria. Report the checks you actually ran and any limits
on what the selected profile can perform.
