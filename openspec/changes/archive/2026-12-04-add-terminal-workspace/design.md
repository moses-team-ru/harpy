## Layout

Use a compact terminal interface with the user's terminal theme, a persistent context header, and clear text indicators for focused controls, status, and errors. The main area holds the agent conversation or selected view. A project navigator and context panel are available on wider terminals. At narrower widths, a single visible panel and keyboard navigation preserve the same actions. Keep focus visible and restore it after closing the command palette. Diffs use textual addition and removal markers in addition to color.

```text
HARPY   helpdesk / ticket-list   main   3 changes   dev: sqlite
Projects   Files   Git   Database   Runs

Navigator            Work area               Task and checks
helpdesk             Ticket list             Scope check        Passed
  ticket-list        Agent activity          HTML check         Failed
  main               > Ask or run a task      Open failing check
billing
```

Use the supplied harpy artwork on the interactive welcome screen, with its size-aware compact rendering and wordmark fallbacks. Use the compact wordmark in the workspace header. Give buttons and shortcuts descriptive labels. The command palette exposes available actions, and a file picker can add a visible path or selected lines to the draft context.

Use terminal color surfaces and spacing for panel boundaries. Keep tab labels
and focus indicators readable without color. Support clicks on tabs, entries,
and board controls, and route the mouse wheel to the panel under the pointer.
Discover local agent executables without launching them. The Agents tab selects
a profile in the current workspace. The Board tab stores task titles and stages
per local project. Board changes are local and do not start agent work.

## Project and workspace identity

A project is a registered root. A workspace selects a checkout or worktree, development environment, and its run history within that project. Display the current project, workspace, checkout or detached revision, and database environment wherever the user can start, approve, or apply work. Project selection changes the view. Each running task remains attached to its original workspace identity and base revision. Switching preserves drafts and selection when returning and discards late responses tied to the old selection.

## Views and safe actions

| View | Initial content | Useful follow-up |
| --- | --- | --- |
| Projects | Recent and pinned projects, their workspaces, active runs | Jump to a different workspace without disturbing its peers |
| Files | Searchable tree, read-only preview with lines, open in an external editor | Attach a reviewed file reference or line range to the task draft |
| Git | Branch or detached revision, ahead and behind known upstream, staged, unstaged, and untracked paths, diff preview | Compare a candidate with its base and explicitly apply an accepted patch |
| Database | Connection alias, environment, engine, read-only schema view, known migration status and schema differences | Explicit bounded preview of rows on approved local development and fixture profiles |
| Runs | Active candidates, provider and role, progress, current permissions, timing, and final verdict | Review and compare candidates side by side |
| Specs and checks | Active OpenSpec change, resolved Harpy Spec plan, scenario-to-check results | Jump from a failed check to its evidence or relevant file and rerun verification |
| Diagnostics | Project inspection findings, known routes and healthy local service addresses | Open filtered logs or restart a selected app-owned local service |

Read repository state from a bounded inspection service. Keep inspection independent of Git mutation. Show tracking information from locally known refs and label stale or unavailable information. Keep hidden or restricted files subject to workspace policy. Render repository content, logs, and agent output as untrusted text. Strip terminal control sequences from these inputs and bound output buffering.

For database views, show the target and permission level before connecting. Use connection aliases and redact credentials. Default to metadata and explicit connection actions. Keep database access read-only for this workspace view. A file preview, SQL result, or log is not added to an agent prompt by opening its panel. Approval requests show their workspace, target, and requested action. Before applying a candidate patch, check the destination's current revision and conflicts again.

## Candidate workflow for the pilot

Preserve the candidate worktree in Harpy's local state and record its stable
ID, canonical source checkout, Git common directory, base commit, target
branch, and optional board card. Reload the record on restart and validate that
the worktree still belongs to the repository before opening it. A missing
worktree has an explicit status. Starting another conversation leaves earlier
candidates available for review.

After the turn ends, let the developer review the diff from the base. Seal
the reviewed changes as one candidate commit with the base as its parent.
Include staged, unstaged, and non-ignored new files in the review, and make
the included paths visible before sealing. Keep the current sealed commit
reachable through a Harpy ref. A new seal supersedes previous seals and
requires another check. Remove candidate seal refs when the candidate is
applied or explicitly discarded. Git's own retention and garbage collection
govern when unreachable objects are removed.

Run the pilot checks against a fresh checkout of the sealed commit. Record
the candidate SHA, check commands, outcomes, and bounded logs. Run dependency
preparation, analysis, and tests with a fresh environment in a local sandbox
that blocks access to the host network and private host files. Use the local
Dart package cache. If isolation is unavailable, verification fails without
running the checks directly on the host. Old check results require
reverification before apply. The ticket pilot reports acceptance evidence from
a trusted fixture separately. Qualified remote execution and provider
certification remain in the run infrastructure work.

In Review, show the source branch, base, sealed SHA, diff, and check results
before offering Apply. For the pilot, propose a fast-forward to the sealed
commit after explicit confirmation. Recheck the repository, branch, base,
clean destination, and successful checks for that exact commit at apply time.
If the destination has diverged, the candidate remains available for recovery
and a new review. Recovery must also recognize a commit that reached the
destination before Harpy recorded the result.

Exercise the flow with a restart, a new file in the candidate, two candidates
from the same base, failed checks, a dirty destination, a moved branch, and
an interrupted apply. Keep candidate work available until explicit cleanup.

## Delivery

1. Implement the project registry, switcher, context header, keyboard navigation, and a read-only file browser.
2. Connect Git status and diff inspection, project diagnostics, and the database schema and migration view.
3. Connect run history, live evidence, permission requests, and candidate comparison using the harness services.
4. Exercise the workflow with two projects, one dirty worktree, two database profiles, and overlapping runs. Verify keyboard-only operation in wide and narrow terminals.

## Sources

- [Xiaomi MiMo Code](https://github.com/XiaomiMiMo/MiMo-Code)
