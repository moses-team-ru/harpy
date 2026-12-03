## Decisions

### Provider profiles

A named profile selects an adapter, a registered launcher, and an authentication mode. The first profile should be easy to use with an installed, user-authenticated agent. Verify executable availability, supported non-interactive interface, applicable permissions, and effective sandbox compatibility. Where the provider supports isolated credential locations, explicitly select the intended profile. Keep login and credential refresh in the provider's flow.

For headless use, accept a reference to one provider credential in the environment or an approved secret store, and resolve it at launch. Supply only the provider credential needed for the run, together with a minimal environment. Keep the credential out of manifest values, child command arguments, logs, reports, and verifier environment. If a native login requires access beyond the allowed sandbox, report that the profile cannot run under the selected policy and offer a supported headless profile. Credentials authorize provider requests. Harpy policy controls local execution access.

### Transport and events

The provider interface is independent of ACP. Pin the tested ACP v1 profile
and record negotiated capabilities before declaring a provider supported.
Verified execution also requires qualified isolation and budget admission
through the shared run service.
[Target architecture](../define-target-framework-architecture/design.md)

Use native launchers for Codex and Claude Code and one local ACP stdio adapter for other compatible agents. ACP selects how to exchange messages. The underlying agent owns its authentication. Capture events from documented machine-readable interfaces where available. Normalize a small common lifecycle for readiness, updates, permission requests, cancellation, and process exit. Retain unsupported capabilities as explicit profile facts rather than silently weakening policy. Maintain a compatibility matrix against tested versions.

Native and ACP smoke runs verify a synthetic task. Headless tests exercise explicit credential injection and omission from artifacts. Before launch, identify the chosen provider and workspace input scope so the user can see where project context will be sent. Verification is the same for all provider profiles.

## Sources

- [Agent Client Protocol overview](https://agentclientprotocol.com/protocol/v1/overview)
- [Agent Client Protocol authentication](https://agentclientprotocol.com/protocol/v1/authentication)
- [Agent Client Protocol transports](https://agentclientprotocol.com/protocol/v1/transports)
