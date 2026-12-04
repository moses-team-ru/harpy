# Verify a Harpy change and review the candidate

1. For scheduled behavior, use the project's existing Harpy task registration.
   Implement the asynchronous work in a `Task` and verify scheduling, failure,
   and repeat execution as applicable.
2. If the task has a Harpy Spec manifest, preview the reviewed base with
   `harpy spec plan <manifest> --json --ref <base>`. Use its OpenSpec scenario
   references and registered check IDs to describe acceptance. Resolve missing
   references with the maintainer before claiming coverage. Treat a valid plan
   as a description of the checks to run.
3. For a trusted local checkout, run `harpy verify` or the equivalent
   `dart analyze --fatal-infos` and `dart test`. Report commands, results,
   and the reason for any check that was skipped.
4. Compare the candidate diff to the linked specification. Summarize the
   affected routes, schema changes, and files that need review.
5. In the terminal workspace, use `/candidate` to inspect the checkout.
   Use `/candidate review` to inspect the sealed diff and
   `/candidate verify` to check that exact commit offline in a sandbox.
   Use `/candidate checks` to reopen the saved results. The developer
   confirms `/candidate apply` or `/candidate discard` and updates the
   board after review.
