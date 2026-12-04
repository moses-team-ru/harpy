# Secure a Harpy deployment and review a change for security

Apply this checklist to every change that touches networking, execution of
generated code, credentials, or deployment. Most recent breaches trace back
to a small set of repeat causes: unpatched edge services, exposed admin
panels, plaintext internal traffic, flat networks, and over-privileged
workloads. The steps below close those causes in order.

## Prevent

1. Patch fast. Track CVEs for the OS, Dart SDK, and every pinned dependency
   (`pubspec.lock`). Treat internet-facing parsers and proxies as
   patch-within-days, not within a release cycle.
2. Keep anything that does not need public access off the public internet:
   put it behind a VPN or zero-trust gateway. For services that must be
   public, front them with a WAF or a reverse proxy that exposes only the
   required routes, and restrict admin surfaces by source IP.
3. Encrypt internal traffic to databases and between services with TLS
   1.2/1.3; prefer mTLS where the platform supports it. Never fall back to
   plaintext because "it is inside the VLAN".
4. Segment with deny-by-default even inside a trusted network. A service
   gets reachability only to the stores and peers it actually uses — a
   ticketing service has no route to Jira, Confluence, their databases, or
   legacy domain controllers. Lateral movement is what turns one leaked
   token into a full incident.
5. Run hardened containers: non-root user, dropped capabilities, read-only
   root filesystem, seccomp/AppArmor, and gVisor/Kata/Firecracker isolation
   where available.

## Handle credentials and data

- No secrets in code, fixtures, logs, or generated artifacts. Keep `.env`
  and key files out of version control and out of candidate diffs; scan
  before sealing or committing.
- Scope tokens minimally and rotate on suspicion, not on schedule alone.
  Assume every token printed to a log is compromised.
- Pass only required environment variables to generated or third-party
  code. Keep Git overrides, cloud credentials, session tokens, and agent
  socket paths out of the subprocess environment.

## Execute untrusted code

- Treat agent-generated and dependency code as hostile until reviewed. Run
  builds, tests, and analysis with a scrubbed environment, resource limits,
  network isolation, and a sandbox. In Harpy, review the sealed diff and
  use `/candidate verify` to run the checks. It isolates the checkout from
  the host, resolves dependencies offline, and requires a working sandbox.
  The resulting check logs may contain sensitive output. Avoid logging
  secrets and inspect the diff before sealing, since Git retains objects
  until its normal housekeeping expires them.
- Pin tool and dependency versions; verify hashes. Review lockfile diffs
  as carefully as source diffs (supply-chain attacks arrive through
  packages far more often than through handwritten code).

## Review checklist before merge or apply

- [ ] Dependencies patched and lockfile changes reviewed.
- [ ] No new publicly reachable route without authn/authz; admin routes
      IP-restricted or VPN-only.
- [ ] Database and inter-service connections use TLS; no plaintext
      fallback introduced.
- [ ] New service accounts and firewall rules are deny-by-default and
      least-privilege.
- [ ] Containers/manifests: non-root, minimal capabilities, read-only FS.
- [ ] No secrets in the diff, logs, or stored artifacts; subprocess
      environments are scrubbed.
- [ ] Untrusted code execution is sandboxed and offline.
