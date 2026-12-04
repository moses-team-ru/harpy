## Decisions

### Execution modes

Use explicit role assignments. In the sequential flow, the implementer proposes a candidate, the verifier runs the frozen checks, and a reviewer receives a read-only candidate diff, the scenario descriptions, and verified evidence. The reviewer emits findings instead of changing the verdict. A subsequent implementation attempt becomes a new candidate and is verified again.

The parallel flow starts candidates from one base and copies the same manifest, fixtures, and check configuration into their run plans. Each candidate receives separate workspace, runtime, and database state. Bound concurrency and the aggregate run duration. Record provider usage and compare costs only where that data is available and comparable. A selected candidate remains a diff until a developer explicitly decides how to apply it. A group report identifies dissenting review findings alongside check outcomes.

### Failure and reproducibility

A provider failure is a candidate failure with evidence. Independent peers can finish within the group budget. Parent cancellation stops active children and prevents queued candidates from launching. The aggregate report explains completed, failed, and cancelled candidates individually. Compare results from the same contract revision, fixture bundle, and required check set. Report mismatched inputs as incomparable. Use the same agent and settings when measuring the effect of a Harpy change against the baseline, and vary one factor at a time.
