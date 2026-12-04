## 1. Independent verifier

- [x] 1.1 Build a test fixture and known-good and known-bad ticket patches against a reviewed baseline.
- [ ] 1.2 Implement standalone verification with a frozen check bundle and reports keyed by scenario.
- [ ] 1.3 Verify that modified test files, missing checks, and failed setup cannot yield a passing verdict.

## 2. Candidate execution

- [x] 2.1 Create separate Git candidate worktrees for the terminal and bound diff capture.
- [ ] 2.2 Add run lifecycle, cancellation, and cleanup with a deterministic fake adapter.
- [ ] 2.3 Test failure and cancellation paths and validate reports for secrets and reproducibility.
- [ ] 2.4 Verify the full ticket workflow using the supported provider and coordination profiles.
- [ ] 2.5 Apply the enrolled runner's process isolation policy before launching an agent. Local candidate verification isolation does not qualify the agent process.

## Current implementation

The independent ticket probe has good and bad calibration cases. The run store
freezes check identifiers and links evidence to a candidate digest. The
terminal creates candidate worktrees and verifies reviewed revisions locally.
The standalone verifier still needs to run the frozen bundle with a qualified
worker and bind the independent observations to the scenario report.
