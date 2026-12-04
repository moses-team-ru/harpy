# Review and verify a Git candidate

[Documentation](README.md) · [Terminal workspace](workspace.md) ·
[Security workflow](../skills/harpy-development/references/security.md)

Start Harpy from the branch you intend to update. Each agent session works
from a separate checkout of the committed base. Use `/candidate list` to
find retained candidates. `/candidate <id>` opens a specific candidate.
Starting a conversation or restarting Harpy preserves candidate worktrees.

1. **Review** with `/candidate review <id>`. Harpy shows the diff against
   the recorded base, includes new non-ignored files, and seals the reviewed
   contents as a Git commit.
2. **Verify** with `/candidate verify <id>`. Harpy resolves dependencies from
   the local pub cache and runs Dart analysis and tests in a sandboxed
   checkout of the sealed commit. Populate the cache before verifying. This
   path uses bubblewrap on Linux and sandbox-exec on macOS.
3. **Inspect the logs** with `/candidate checks <id>`. Editing a candidate
   requires another review and verification.
4. **Apply** with `/candidate apply <id>` and confirm the preview. Harpy
   fast-forwards the clean destination if it still matches the recorded base.
5. **Discard** with `/candidate discard <id>` and confirm to remove a draft
   worktree and its seal references.

For a committed Harpy Spec task, preview the scenario-to-check mapping with
`harpy spec plan <manifest> --json --ref <reviewed-commit>`. See the
[Harpy Spec contract](../openspec/changes/archive/2026-12-04-define-harpy-spec/design.md)
for the manifest and check registry.
