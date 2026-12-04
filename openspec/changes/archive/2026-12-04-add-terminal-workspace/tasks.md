## 1. Navigation and identity

- [x] 1.1 Define terminal views, focus behavior, wide and compact layouts, and command palette actions.
- [x] 1.2 Build the project registry, workspace switcher, and context header.
- [x] 1.3 Add mouse navigation, local agent selection, and a persistent project task board.

## 2. Inspection and evidence

- [x] 2.1 Connect the file tree, project search, preview, and explicit context attachment.
- [x] 2.2 Connect read-only Git status and worktree and candidate diff views.
- [x] 2.3 Connect database profile, schema, and migration detail views without exposing credentials.

## 3. Candidate workflow for the pilot

- [x] 3.1 Persist candidate identity and reopen it after restart, including when
  the candidate is no longer attached to an active provider session.
- [x] 3.2 Show the base-to-candidate diff, seal reviewed changes, and run checks
  against the sealed revision. Preserve results by candidate SHA.
- [x] 3.3 Add explicit Apply with destination revalidation and recovery after an
  interrupted attempt.
- [x] 3.4 Extend the ticket and terminal fixtures to cover a successful apply,
  failed or stale evidence, and a dirty or moved target.

Run integration and the remaining acceptance scenarios continue in `extend-terminal-run-evidence`.
