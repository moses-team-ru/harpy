"""Identify unpublished Harpy versions before pushing a release tag."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.request import urlopen


def checked_version():
    manifest = Path("pubspec.yaml").read_text()
    version_field = re.search(r"^version:[ \t]+([^\s#]+)", manifest, re.MULTILINE)
    version = version_field[1] if version_field else ""
    if not re.fullmatch(
        r"[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?"
        r"(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?",
        version,
    ):
        raise SystemExit("Expected an unquoted package version in pubspec.yaml.")

    cli = Path("bin/harpy.dart").read_text()
    cli_version = re.search(r"^const String packageVersion = '([^']+)';$", cli, re.MULTILINE)
    if not cli_version or cli_version[1] != version:
        raise SystemExit(f"Expected packageVersion {version!r} in bin/harpy.dart.")
    return version


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-version", action="store_true", help="Check local version consistency only")
    args = parser.parse_args()
    version = checked_version()
    if args.check_version:
        return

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
