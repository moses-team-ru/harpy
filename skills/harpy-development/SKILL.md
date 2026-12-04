---
name: harpy-development
description: Build and maintain Dart applications with Harpy. Use for project setup, HTTP resources and middleware, database changes, scheduled work, verification of a Harpy task, and security review or deployment hardening.
---

# Harpy Development

Check whether the checkout contains the framework itself or an application
that depends on it. Inspect the application's existing entry point, routes,
configuration, and tests before choosing an example. In the framework
checkout, show usage with an example or scaffold a separate application
when requested.

Load the relevant workflow before changing code:

- [Setup](references/setup.md) for scaffolding, configuration, and starting a project.
- [Resource](references/resource.md) for routes, handlers, middleware, and HTTP tests.
- [Data](references/data.md) for adapters, migrations, and existing database schemas.
- [Checks](references/checks.md) for scheduled tasks, verification, and reviewing a candidate.
- [Security](references/security.md) for hardening a deployment and reviewing a change for security risks.

Harpy exposes the same workflows through `harpy skill` and the
`harpy_skill` development MCP tool. Use the linked task specification
as acceptance criteria. Report the checks you actually ran and any limits
on what the selected profile can perform.
