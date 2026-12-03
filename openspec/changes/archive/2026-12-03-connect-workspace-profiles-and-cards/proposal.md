# Connect Workspace Profiles and Cards

## Why

Each selectable workspace profile needs predictable turn feedback. Board cards
need a reproducible specification reference and a visible turn outcome.

## What Changes

- Connect supported profiles to one workspace turn lifecycle.
- Use isolated provider configuration for MiMo Code and OpenCode.
- Link cards to committed Markdown specifications and record turn outcomes.
- Provide shared framework guidance and local MCP tools for the candidate checkout.
- Add semantic terminal colors alongside text labels and markers.

## Capabilities

### Modified Capabilities

- `project-cli` covers workspace profile feedback, linked cards, and colors.

## Impact

Native adapters share the composer and candidate checkout workflow. Codex
uses workspace-scoped tools. The other adapters handle conversation with
tools disabled. Independent candidate verification remains a separate change.
