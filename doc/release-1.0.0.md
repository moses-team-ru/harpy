# Harpy 1.0.0 release checklist

## Before merging into `main`

- [ ] Review the complete release diff for correctness, security, and avoidable
  complexity. Check candidate workspace isolation, MCP tool permissions,
  read-only database inspection, and credential handling.
- [ ] Confirm the release PR passes CI. Verify Dart analysis and tests, project
  scaffolding, the synthetic ticket harness, the bundled skill, and the
  terminal workspace smoke test.
- [ ] Run `pana` on a disposable copy of the release checkout. Review the
  analysis and dependency findings against the published 0.1.3 score, then
  run `dart pub publish --dry-run` from a clean checkout and inspect the
  package contents. The archive should include the four README screenshots
  and the Harpy development skill.
- [ ] Activate the release candidate from that checkout with
  `dart pub global activate --source path .` in an isolated pub cache.
  Create a sample Dart project and walk through opening the workspace,
  running a board card with a simulated agent, inspecting its candidate,
  and running `/verify`. Check keyboard navigation, path completion,
  preview readability, and status feedback in a narrow terminal.
- [ ] Verify the pub.dev publisher and GitHub Actions publishing configuration.
  Set up the verified publisher for `moses-team.ru` if the team controls the
  domain. Review the release notes and prepare a short demo for the GitHub
  release and Dart community announcement.

Merging into `main` can trigger automatic tagging and publication through
GitHub Actions. Complete the checks before merging.

## After publication

- [ ] Confirm pub.dev shows 1.0.0, the updated description and topics, the
  README, and the screenshot gallery. Install the published CLI in a fresh
  pub cache and repeat the short walkthrough.
- [ ] Share the demo and record search visibility and downloads after 30 days.
  The 0.1.3 baseline on December 3, 2026 was 140/160 pub points, 2 likes,
  and 15 downloads over the previous 30 days.

[Package score](https://pub.dev/packages/harpy/score) ·
[Verified publishers](https://dart.dev/tools/pub/verified-publishers) ·
[Pub.dev search ranking](https://pub.dev/help/search#ranking)
