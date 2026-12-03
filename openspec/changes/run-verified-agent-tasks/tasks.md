## 1. Independent verifier

- [x] 1.1 Build a test fixture and known-good and known-bad ticket patches against a reviewed baseline.
- [ ] 1.2 Implement standalone verification with a frozen check bundle and reports keyed by scenario.
- [ ] 1.3 Verify that modified test files, missing checks, and failed setup cannot yield a passing verdict.

## 2. Candidate execution

- [ ] 2.1 Implement isolated candidate workspaces, explicit policy checks, and bounded diff capture.
- [ ] 2.2 Add run lifecycle, cancellation, and cleanup with a deterministic fake adapter.
- [ ] 2.3 Test failure and cancellation paths and validate reports for secrets and reproducibility.
- [ ] 2.4 Verify the full ticket workflow using the supported provider and coordination profiles.
