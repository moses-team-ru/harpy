# Harpy workspace gallery

[Documentation](README.md) · [Workspace guide](workspace.md) ·
[Candidate workflow](candidates.md)

These views were captured from the Harpy terminal on Beacon Desk, a fictional
support queue with synthetic tickets and a simulated Codex session.

## Development stages

The planning stage drafts a specification and a task checklist. Follow its
file link to inspect the draft, then continue in the same candidate.

![The planning stage shows ordered tasks and a link to the rollout spec](../assets/screenshots/workflow.webp)

## Project integrations

Toggle bundled and project skills or MCP servers. Each row describes what
the integration offers, and the selected project skill shows its source path.

![Integrations lists Harpy skills, a project triage skill, and MCP servers with descriptions](../assets/screenshots/integrations.webp)

## Agent chat

After the implementation stage, the agent explains the change with Markdown
headings, inline code, and links to a source file and a web page.

![Formatted agent response with a numbered source reference and web link](../assets/screenshots/workspace.webp)

## Task board

A card in Review links to the Markdown acceptance criteria for the change.

![Four-column task board with a selected ticket-filter card and its linked specification](../assets/screenshots/board.webp)

## File preview

Open the specification beside the Git change list.

![Formatted Markdown acceptance criteria and HTTP example beside Git changes](../assets/screenshots/file-preview.webp)

## Database inspector

Inspect the demo queue with a read-only SQLite query.

![Query results for demo tickets beside the SQLite inspector](../assets/screenshots/database.webp)

## Candidate checks

Review analysis and test results for the sealed commit before applying it.

![Passing Dart analysis and test results for a sealed Git candidate](../assets/screenshots/checks.webp)
