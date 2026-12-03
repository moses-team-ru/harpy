"""Identify unpublished Harpy versions before pushing a release tag."""

import json
import os
from pathlib import Path
import re
import subprocess
from urllib.request import urlopen


def main():
    manifest = Path("pubspec.yaml").read_text()
    version_field = re.search(r"^version:[ \t]+([^\s#]+)", manifest, re.MULTILINE)
    version = version_field[1] if version_field else ""
    if not re.fullmatch(
        r"[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?"
        r"(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?",
        version,
    ):
        raise SystemExit("Expected an unquoted package version in pubspec.yaml.")

    with urlopen("https://pub.dev/api/packages/harpy", timeout=20) as response:
        published_versions = json.load(response)["versions"]
    if any(entry["version"] == version for entry in published_versions):
        print(f"Harpy {version} is already published.")
        return

    tag = f"v{version}"
    result = subprocess.run(
        ["git", "ls-remote", "--exit-code", "--refs", "origin", f"refs/tags/{tag}"]
    )
    if result.returncode == 0:
        raise SystemExit(
            f"{tag} already exists but Harpy {version} is missing from pub.dev. "
            "Check the tag and rerun its Publish to pub.dev workflow if it failed."
        )
    if result.returncode != 2:
        result.check_returncode()

    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        output.write(f"tag={tag}\n")


if __name__ == "__main__":
    main()
