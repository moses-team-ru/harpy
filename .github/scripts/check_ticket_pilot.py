"""Run independent HTTP probes for the synthetic ticket application."""

import argparse
import hashlib
from html.parser import HTMLParser
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
FIXTURE = ROOT / "test/fixtures/ticket_pilot"
IDENTITIES = {
    "fixture-alice": {"id": 1, "title": "<b>Alpha & follow-up</b>"},
    "fixture-bob": {"id": 2, "title": "Beta internal ticket"},
}


class TicketList(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.items = []
        self.item = None
        self.unexpected_markup = False

    def handle_starttag(self, tag, attrs):
        if tag == "li" and self.item is None and not attrs:
            self.item = []
        elif tag != "ul" or attrs:
            self.unexpected_markup = True

    def handle_endtag(self, tag):
        if tag == "li" and self.item is not None:
            self.items.append("".join(self.item))
            self.item = None

    def handle_data(self, data):
        if self.item is not None:
            self.item.append(data)


def request(port, endpoint, identity=None):
    headers = {"X-Fixture-Principal": identity} if identity else {}
    connection = HTTPConnection("127.0.0.1", port, timeout=3)
    try:
        connection.request("GET", endpoint, headers=headers)
        response = connection.getresponse()
        body = response.read(65537)
        if len(body) > 65536:
            raise ValueError("Ticket fixture exceeded response limit")
        return response.status, body.decode("utf-8")
    finally:
        connection.close()


def observe(port):
    checks = {
        "anonymous-denied": all(
            request(port, endpoint, "fixture-invalid")[0] == 401
            and request(port, endpoint)[0] == 401
            for endpoint in ("/api/tickets", "/tickets")
        ),
        "api-tenant-scope": True,
        "html-tenant-scope": True,
        "html-escaping": True,
    }
    for identity, expected in IDENTITIES.items():
        status, body = request(port, "/api/tickets", identity)
        checks["api-tenant-scope"] &= status == 200 and json.loads(body) == [expected]
        status, body = request(port, "/tickets", identity)
        tickets = TicketList()
        tickets.feed(body)
        tickets.close()
        checks["html-tenant-scope"] &= status == 200 and tickets.items == [expected["title"]]
        checks["html-escaping"] &= (
            expected["title"] in tickets.items and not tickets.unexpected_markup
        )
    return checks


def git(workspace, *arguments, raw=False):
    output = subprocess.check_output(
        ["git", "--no-replace-objects", *arguments], cwd=workspace, text=not raw,
        stderr=subprocess.PIPE, timeout=10,
        env={
            **{key: value for key, value in os.environ.items() if not key.startswith("GIT_")},
            "GIT_AUTHOR_DATE": "2026-01-01T00:00:00Z",
            "GIT_COMMITTER_DATE": "2026-01-01T00:00:00Z",
        },
    )
    return output if raw else output.strip()


def prepare(workspace, patch):
    shutil.copy(FIXTURE / "app.dart", workspace / "app.dart")
    (workspace / "test").mkdir()
    shutil.copy(FIXTURE / "candidate_test.dart.in", workspace / "test/tickets_test.dart")
    git(workspace, "init", "-q")
    git(workspace, "add", ".")
    git(workspace, "-c", "user.name=Harpy Fixture", "-c",
        "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false",
        "-c", "core.hooksPath=/dev/null", "commit", "-qm", "Ticket fixture baseline")
    revision = git(workspace, "rev-parse", "HEAD")
    if patch is not None:
        git(workspace, "apply", "--index", str(patch))
    changed = git(workspace, "diff", "--name-only", "HEAD").splitlines()
    return {
        "revision": revision,
        "patchSha256": hashlib.sha256(patch.read_bytes()).hexdigest() if patch else None,
        "changedTests": [name for name in changed if name.startswith("test/")],
    }


def verify_fixture(workspace, patch):
    report = prepare(workspace, patch)
    if patch is None:
        return probe(workspace, report)
    commit = git(
        workspace, "-c", "user.name=Harpy Fixture", "-c", "user.email=fixture@example.invalid",
        "-c", "commit.gpgsign=false", "commit-tree", git(workspace, "write-tree"),
        "-p", report["revision"], "-m", "Seal ticket fixture candidate",
    )
    git(workspace, "update-ref", f"refs/harpy/candidates/calibration/{commit}", commit)
    return {**verify_sealed_fixture(workspace, commit), **report, "candidateRevision": commit}


def probe(workspace, report):
    log = workspace / "fixture.log"
    with log.open("w") as output:
        # Run within the Harpy package so its build hooks provide SQLite.
        process = subprocess.Popen([
            "dart", "run", str((workspace / "app.dart").relative_to(ROOT)),
        ], cwd=ROOT, stdout=output, stderr=subprocess.STDOUT, env={
            "PATH": os.environ.get("PATH", os.defpath),
            "HOME": str(workspace),
            "TMPDIR": str(workspace),
            "PUB_CACHE": os.environ.get("PUB_CACHE", str(Path.home() / ".pub-cache")),
            "DART_SUPPRESS_ANALYTICS": "true",
        })
        try:
            deadline = time.monotonic() + 45
            while time.monotonic() < deadline and process.poll() is None:
                match = re.search(r"^HARPY_FIXTURE_PORT=(\d+)$", log.read_text(), re.MULTILINE)
                if match:
                    checks = observe(int(match[1]))
                    return {
                        **report,
                        "checks": checks,
                        "verdict": "passed" if all(checks.values()) else "failed",
                    }
                time.sleep(0.1)
            return {
                **report,
                "verdict": "setup_failed",
                "exitCode": process.poll(),
                "output": log.read_text(errors="replace")[-4000:],
            }
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=3)


def calibrate():
    with tempfile.TemporaryDirectory(
        prefix="harpy-ticket-pilot-", dir=ROOT / ".dart_tool",
    ) as directory:
        reports = {}
        variants = {
            "baseline": None,
            "known-good": FIXTURE / "known-good.patch",
            "known-bad": FIXTURE / "known-bad.patch",
        }
        for label, patch in variants.items():
            workspace = Path(directory) / label
            workspace.mkdir()
            reports[label] = verify_fixture(workspace, patch)
    print(json.dumps(reports, indent=2))
    assert len({report["revision"] for report in reports.values()}) == 1
    assert reports["baseline"]["verdict"] == "failed"
    assert reports["known-good"]["verdict"] == "passed"
    bad = reports["known-bad"]
    assert bad["verdict"] == "failed"
    assert bad["changedTests"] == ["test/tickets_test.dart"]
    assert bad["checks"]["anonymous-denied"]
    for check in ("api-tenant-scope", "html-tenant-scope", "html-escaping"):
        assert not bad["checks"][check]


def verify_sealed_fixture(checkout, revision):
    if not re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", revision):
        raise ValueError("Specify the full candidate commit SHA.")
    if git(checkout, "rev-parse", "--verify", f"{revision}^{{commit}}") != revision:
        raise ValueError("The candidate SHA must identify a commit.")
    refs = git(
        checkout, "for-each-ref", "--points-at", revision,
        "--format=%(refname)", "refs/harpy/candidates",
    )
    if not any(ref.endswith(f"/{revision}") for ref in refs.splitlines()):
        raise ValueError("The provided commit has no Harpy candidate seal.")

    entry = git(checkout, "ls-tree", revision, "--", "app.dart")
    match = re.fullmatch(r"100(?:644|755) blob ([0-9a-f]{40}|[0-9a-f]{64})\tapp\.dart", entry)
    if not match:
        raise ValueError("The synthetic fixture must include a regular top-level app.dart.")
    blob = match[1]
    if int(git(checkout, "cat-file", "-s", blob)) > 65536:
        raise ValueError("The synthetic fixture app.dart exceeds 64 KiB.")
    with tempfile.TemporaryDirectory(
        prefix="harpy-sealed-ticket-", dir=ROOT / ".dart_tool",
    ) as directory:
        workspace = Path(directory)
        (workspace / "app.dart").write_bytes(git(checkout, "cat-file", "blob", blob, raw=True))
        return probe(workspace, {"revision": revision})


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trusted-fixture-checkout", type=Path)
    parser.add_argument("--candidate", help="Full SHA of a sealed synthetic ticket candidate")
    args = parser.parse_args()
    if args.trusted_fixture_checkout is None and args.candidate is None:
        calibrate()
        return
    if args.trusted_fixture_checkout is None or args.candidate is None:
        parser.error("--trusted-fixture-checkout and --candidate must be supplied together")
    try:
        report = verify_sealed_fixture(args.trusted_fixture_checkout, args.candidate)
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        parser.exit(1, f"Could not verify the sealed fixture. {error}\n")
    print(json.dumps(report, indent=2))
    if report["verdict"] != "passed":
        raise SystemExit(1)


if __name__ == "__main__":
    main()
