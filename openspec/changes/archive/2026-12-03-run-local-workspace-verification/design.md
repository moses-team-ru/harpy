## Decisions

Use one Project tab. Inside its navigator, use distinct Workspaces and Project Files headings with a spacer and section-specific focus. Keep project switching and file search reachable through existing keyboard shortcuts and the command palette.

Start new workspaces in Local mode. List Local as a selectable profile alongside installed development agents. Make the mode visible under the composer and offer a direct path to the chooser. Profile selection does not affect local commands.

Use a fixed Dart analysis command and test command with the selected project as the working directory. Return a summary and actual exit outcomes. Support JSON output for scripts and show the most recent check output in the workspace. Workspace checks require an explicit invocation, and their output is held locally. The harness roadmap covers isolated workspaces and trusted acceptance checks in later changes.


Store profile identifiers, explicitly registered projects, the selected
inspector, and database references in user-local state. Use the project
root as the settings key. Restore these choices on startup. Use the
executable name as the stable profile identifier.

Start Codex turns in a detached checkout based on committed HEAD. Resume
turns in the active session with the provider session identifier. Show an
animated waiting indicator under the submitted message until a reply or
terminal outcome. Keep cancellation available while the turn is active.

Allow explicit SQLite file selection and PostgreSQL connections by
environment variable name. Persist successful references. Open them only
on request and use bounded, read-only metadata queries. Require verified
TLS for PostgreSQL except for an explicit loopback development connection.
