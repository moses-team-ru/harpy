# Use the Supplied Harpy Art

## Why

The project author provided detailed terminal artwork in `ascii-art.txt`. It should identify the CLI and remain recognizable on terminals of different sizes.

## What Changes

- Use the supplied art at its original character resolution when it fits.
- Use a compact rendering of the same art on smaller terminals and the wordmark alone where needed.
- Keep interactive startup to the mark and a short help hint so startup instructions do not scroll the artwork away.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `project-cli` defines size-aware presentation of the supplied startup artwork.

## Impact

Updates interactive, no-argument startup. The asset is embedded in the CLI so the installed executable works from any directory.
