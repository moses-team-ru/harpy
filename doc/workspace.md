# Harpy terminal workspace

[Documentation](README.md) · [Candidate workflow](candidates.md) ·
[Screenshot gallery](workspace-gallery.md)

Run `harpy` from a project directory. Registered projects, settings, and
database references are kept in local state. Set `HARPY_STATE_DIR` to choose a
different location.

## Navigate

| Action | Key or command |
| --- | --- |
| Switch views | Tab |
| Select an entry | Arrows, then Enter |
| Open the command palette | Ctrl-P or `/help` |
| Show context-sensitive shortcuts | Ctrl-G |
| Switch workspaces | Ctrl-O or `/project` |
| Search files | Ctrl-F or `/find <name>` |
| Toggle a selected Git diff and file preview | Ctrl-T |
| Exit | Ctrl-D |

You can also click tabs and entries and scroll the active panel. Tab in
the composer completes slash commands and supported arguments. Set
`NO_COLOR=1` to use text and symbols for status.

## Chat and links

Open **Agents** or run `/agents` and choose an installed profile. Submit
from **Chat** with Enter. Read older replies with the arrow keys or Page Up
and Page Down. Agent replies render Markdown with headings, lists, quotes,
tables, and code.

Click a link or use `/links` to list destinations and `/links <number>` to
open one. HTTP and HTTPS links open in the default browser. Workspace
file links open inside Harpy, including source references such as
`lib/tickets.dart:12` and `test/tickets_test.dart#L5`.

Use `/stop` to cancel a turn, `/new` to start a conversation, and
`/candidate` to open the latest retained checkout.

## Agent profiles and skills

Open **Workspace → Integrations** to enable bundled skills, project skills,
and MCP servers for the next agent turn. See
[project integrations](project-integrations.md) for supported folders and
server formats.

Local mode keeps a draft and runs local checks. Harpy locates installed
Codex, Claude Code, MiMo Code, and OpenCode executables. Codex can edit in a
candidate checkout. The other local profiles run with tool access disabled.
Claude Code uses `ANTHROPIC_API_KEY`. MiMo Code and OpenCode use their stored
login and isolated configuration. Set `HARPY_MIMO_MODEL` or
`HARPY_OPENCODE_MODEL` to select a `provider/model`. Set
`HARPY_AGENT_IDLE_TIMEOUT_SECONDS` to override the five-minute idle timeout.

Use `/skill` to list bundled workflows.
Pin a workflow with `/skill resource` or choose automatic selection with
`/skill auto`. The CLI equivalents are `harpy skill <name>`,
`harpy skill <name> --json`, and `harpy skill <name> --preview`.

Every profile receives Harpy workflow and project context. Codex also gets
the local `harpy_project`, `harpy_workflow`, and `harpy_skill` MCP tools.
For an external MCP client, run `harpy mcp` over stdio from the project
directory. Use `harpy inspect --json` for machine-readable project metadata.

## Develop in stages

Run `/workflow` to list the stages, or start with the stage your request needs.
Each command uses the current candidate. Use `/new` for a separate change.

| Command | Result |
| --- | --- |
| `/workflow brainstorm <goal>` | Compare options and clarify scope in chat. |
| `/workflow plan <direction>` | Draft a spec, acceptance scenarios, and a task checklist in the candidate. |
| `/workflow implement <task>` | Implement a slice and iterate through review and targeted checks. |
| `/workflow review <scope>` | Inspect the candidate and report findings in chat. |

The stage selects its bundled skill for that turn. Enable the skill in
**Integrations** to use the stage. Codex runs brainstorm and review in
read-only mode with project MCP servers paused. The other profiles can
discuss plans and reviews using the supplied context.

To track the work on the Board, commit the accepted spec, create a card
with `/add <title>`, and link it with `/task-spec <path>`. Running a
card gives the agent its description and committed spec. Codex also receives
the implementation and review workflows when those skills are enabled.
Use [candidate verification](candidates.md) to review and apply the result.

## Board, files, and databases

- **Board.** Press `n` to add a card, Enter to edit, `s` to edit its
  specification, and `r` to run the selected card with an agent. Commit a
  linked specification before starting. Move cards with `[` and `]`.
- **Project and Git.** Browse files, preview Markdown and syntax-highlighted
  source, and inspect staged, unstaged, and untracked changes.
- **Database.** Browse schemas and migration metadata and run read-only
  queries. The [database inspector guide](database-inspector.md) covers
  SQLite, PostgreSQL, MySQL, MongoDB, and Redis connections.
- **Checks.** Run `/verify` from a trusted local checkout. Use `/checks` and
  press Enter on a result to open its log. Use `/runs [id]` or
  `harpy runs list` to inspect persisted run records.
