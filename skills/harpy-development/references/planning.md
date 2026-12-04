# Plan work and draft specifications

Use this workflow to turn a selected direction or a clear request into
reviewable tasks and acceptance criteria.

1. Read the user request, linked task, relevant specs, and current behavior.
   Identify missing decisions and constraints on compatibility, data, and rollout.
2. Use the project's established task and spec format. In a project with OpenSpec,
   draft or update the relevant change proposal, task checklist, and spec deltas.
   Otherwise draft a Markdown spec in the project's existing docs or spec folder.
   Describe observable behavior with concrete acceptance examples, including
   failure paths that matter. Keep product decisions distinct from implementation steps.
3. Split work into independently verifiable steps in dependency order. For each
   step, state the intended change, its acceptance criteria, and how to verify it.
   Keep unfinished steps unchecked. If the project uses a Harpy Spec manifest,
   link acceptance scenarios to registered check IDs. Validate a committed
   manifest against its reviewed revision with `harpy spec plan`. For drafts,
   use the project's available spec validation and report checks that need a commit.
4. Review the plan against current entry points and project rules. Give the user
   links to the files, the first implementable task, and any decisions still open.
   Keep edits to planning artifacts during this stage. In Harpy, the user can
   link an accepted and committed Markdown spec to a Board card.
