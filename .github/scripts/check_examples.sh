#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
output=$(mktemp -d)
trap 'rm -rf -- "$output"' EXIT

cd "$root"
for source in example/*.dart; do
  name=${source##*/}
  dart build cli --target="$source" --output="$output/${name%.dart}" \
    --packages=.dart_tool/package_config.json --root-package=harpy
done
