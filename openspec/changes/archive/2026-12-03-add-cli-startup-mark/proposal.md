# Add the Harpy Startup Mark

## Why

Interactive startup should identify the Harpy CLI with a recognizable terminal mark that also fits compact terminals.

## What Changes

- Show an original harpy illustration drawn with text characters at interactive startup.
- Fall back to a compact wordmark on narrow terminals.
- Keep the startup art out of redirected output and subcommand output.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines the interactive startup mark.

## Impact

Affects the package CLI entry point and establishes a mark that the future terminal workspace can reuse.
