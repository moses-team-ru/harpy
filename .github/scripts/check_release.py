"""Validate release metadata and identify unpublished Harpy versions."""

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
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check-version", action="store_true", help="Check local version consistency only")
    mode.add_argument("--check-tag", metavar="TAG", help="Check that a release tag matches the local version")
    args = parser.parse_args()
    version = checked_version()
    tag = f"v{version}"
    if args.check_tag is not None:
        if args.check_tag != tag:
            raise SystemExit(f"Expected release tag {tag!r}, got {args.check_tag!r}.")
        return
    if args.check_version:
        return

    with urlopen("https://pub.dev/api/packages/harpy", timeout=20) as response:
        published_versions = json.load(response)["versions"]
    if any(entry["version"] == version for entry in published_versions):
        print(f"Harpy {version} is already published.")
        return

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
