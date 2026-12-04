# Implement and iterate through critical review

Use this workflow when implementing a multi-step change or when the user asks
to revise an artifact until substantive findings are resolved.

1. Start from the accepted plan or the task's acceptance criteria. Implement one
   verifiable slice at a time and reuse the project's existing paths and checks.
2. Review the complete affected behavior against the criteria after each slice.
   Use an independent reviewer when available and authorized. Give them the
   artifact, comparison base, and constraints without telling them what to find.
   Otherwise do a separate review pass and report it as self-review.
3. Verify findings against callers, tests, and contracts. Fix evidenced defects
   and choose reversible implementation repairs within scope. Surface changes to
   product behavior, public contracts, or scope that require the user's decision.
4. Run the relevant checks after each correction, then review the updated
   artifact again. Stop when a full pass needs no further in-scope changes, or
   report the specific blocker if verification or review stops converging.
5. Summarize acceptance coverage, concrete fixes, actual check results, and
   remaining decisions. Leave candidate sealing, acceptance, and application to
   the workspace's normal review flow.
