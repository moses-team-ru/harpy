# Manage project skills and MCP servers

[Documentation](README.md) · [Terminal workspace](workspace.md) ·
[Review a candidate](candidates.md)

Open **Workspace → Integrations**, press `i` while the Project pane is focused,
or run `/integrations`. Click a row or use the arrow keys and Space or Enter
to toggle it. Esc returns to the project. Harpy remembers the settings
locally for each project.

## Skills

The panel lists the bundled Harpy workflows and project skills. Harpy looks
for `<name>/SKILL.md` in `.agents/skills/`, `.claude/skills/`,
`.codex/skills/`, `.harpy/skills/`, and `skills/`. It also accepts
`.harpy/skills/<name>.md`. Add a short `description` to the skill's YAML
front matter to explain when to use it.

Bundled workflows start enabled. Project skills start disabled. Enabling a
project skill supplies its instructions to the selected agent. If the file
changes, approve the new version in the panel. Keep supporting files in the
committed checkout if the agent needs to open them.

Use `/skill <name>` to pin an enabled bundled workflow or `/skill auto` to
return to automatic selection. The [development stages](workspace.md#develop-in-stages)
select a skill for one turn and keep your pinned preference.

With Harpy MCP enabled, agents can list integrations and request changes to
skills or servers for this project. Review those requests with
[`/agent-action`](workspace.md#ask-an-agent-to-manage-the-workspace).

## MCP servers

The bundled Harpy development server starts enabled. Add project servers
to `.mcp.json` and then enable individual entries in the panel:

```json
{
  "mcpServers": {
    "team-docs": {
      "url": "https://docs.example.com/mcp",
      "description": "Search the team playbook."
    },
    "local-index": {
      "command": "my-index-mcp",
      "args": ["--stdio"]
    }
  }
}
```

Harpy supplies these MCP servers to its Codex profile. The manifest accepts
a streamable HTTP URL over HTTPS or loopback HTTP, or a local stdio
`command` with optional `args`. Local MCP commands run from the source
project directory. Review the configuration and its launcher before
enabling it. An optional `description` explains the server in the panel. Harpy treats a changed server definition as a new opt-in.

Changes take effect on the next agent turn. Harpy starts a fresh provider
conversation when the enabled integrations change and keeps the candidate
worktree. The panel covers integrations supplied by Harpy. Manage separate
provider installations and their settings in the provider itself.
