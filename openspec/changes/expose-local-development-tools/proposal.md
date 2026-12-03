# Expose Local Development Tools over MCP

## Why

Coding agents that use MCP need the same reliable project facts as agents that use the CLI. Development inspection accesses different information from the business tools offered by a deployed application.

## What Changes

- Expose selected project inspection tools over a local, opt-in MCP transport.
- Reuse the CLI inspection contract and its workspace boundaries.
- Keep the development entry point independent of the deployed application's HTTP routes.

## Capabilities

### New Capabilities

- `development-tools` defines local MCP inspection for coding agents.

### Modified Capabilities

None.

## Impact

Adds an optional local integration after the inspection CLI proves useful. It does not depend on deploying the business MCP server.
