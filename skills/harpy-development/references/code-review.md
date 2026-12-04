# Review a change for correctness and simplicity

Use this workflow to review a diff or candidate. Keep standalone review read-only.

1. Establish the intended behavior from the request, linked spec, and project
   rules. Identify the comparison base and read the diff, relevant callers,
   sibling implementations, and coverage. Include untracked changes when they
   belong to the review.
2. Trace the affected behavior through its normal entry points. Prioritize
   regressions, broken API contracts, authorization and tenant scope, partial
   writes, retries, older data, and missing failure-path verification when
   those risks apply. Use concrete inputs or control flow as evidence.
3. Check whether the diff duplicates a rule or state, adds unused options, or
   introduces a wrapper where an existing path preserves the contract. Propose a
   simpler replacement only after checking its callers and constraints. Preserve
   validation, security, accessibility, and regression coverage.
4. Report actionable findings by severity with file and line, triggering
   conditions, consequence, and the smallest viable correction. Flag genuine
   verification gaps separately. If there are no substantiated findings, say so
   and report which checks ran and which remain.
