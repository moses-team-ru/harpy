"""Exercise the generated Harpy project against the local source package."""

import json
import os
from pathlib import Path
import re
import signal
import subprocess
import tempfile
import time
from urllib.error import HTTPError
from urllib.request import Request, urlopen


ROOT = Path(__file__).resolve().parents[2]


def run_dart(*arguments, cwd, **kwargs):
    return subprocess.run(["dart", *arguments], cwd=cwd, **kwargs)


def read_version():
    manifest = (ROOT / "pubspec.yaml").read_text()
    return re.search(r"^version:\s*(\S+)", manifest, re.MULTILINE)[1]


def require_not_found(request):
    try:
        with urlopen(request, timeout=5):
            raise AssertionError(f"Unexpected route: {request.full_url}")
    except HTTPError as error:
        assert error.code == 404, (request.full_url, error.code)


def check_health(project, command):
    log = project / "server.log"
    with log.open("w") as output:
        process = subprocess.Popen(
            ["dart", *command],
            cwd=project,
            stdout=output,
            stderr=subprocess.STDOUT,
            env={**os.environ, "HOST": "127.0.0.1", "PORT": "0"},
            start_new_session=True,
        )
        try:
            deadline = time.monotonic() + 30
            while time.monotonic() < deadline and process.poll() is None:
                match = re.search(r"http://127\.0\.0\.1:(\d+)", log.read_text())
                if match:
                    with urlopen(f"{match[0]}/health", timeout=5) as response:
                        assert response.status == 200
                        assert json.load(response) == {"status": "healthy"}
                    for endpoint in ("mcp", "harpy_project", "harpy_workflow", "harpy_skill"):
                        request = Request(
                            f"{match[0]}/{endpoint}", method="POST",
                            data=b'{"jsonrpc":"2.0","id":1,"method":"tools/list"}',
                            headers={"Content-Type": "application/json"},
                        )
                        require_not_found(request)
                    # Record the plain application scaffold's baseline for the ticket pilot.
                    for endpoint in ("/tickets", "/api/tickets"):
                        require_not_found(Request(f"{match[0]}{endpoint}"))
                    return
                time.sleep(0.1)
            raise RuntimeError(f"Generated server did not start:\n{log.read_text()}")
        finally:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            process.wait(timeout=5)


def main():
    version = read_version()
    cli = [
        f"--packages={ROOT / '.dart_tool/package_config.json'}",
        str(ROOT / "bin/harpy.dart"),
    ]
    with tempfile.TemporaryDirectory(prefix="harpy-scaffold-") as directory:
        workdir = Path(directory)
        version_info = run_dart(
            *cli, "version", cwd=workdir, check=True, capture_output=True, text=True
        )
        assert f"Harpy Framework v{version}" in version_info.stdout
        run_dart(*cli, "create", "smoke_app", cwd=workdir, check=True)
        project = workdir / "smoke_app"
        manifest = (project / "pubspec.yaml").read_text()
        assert re.search(rf"^  harpy: \^{re.escape(version)}$", manifest, re.MULTILINE)
        (project / "pubspec_overrides.yaml").write_text(
            f"dependency_overrides:\n  harpy:\n    path: {json.dumps(str(ROOT))}\n"
        )
        run_dart("pub", "get", cwd=project, check=True, timeout=60)
        task_cli = ["run", "bin/smoke_app.dart", "task"]
        for name, choice, class_name in (
            ("cleanup", "1", "CleanupTask"),
            ("daily-report", "2", "DailyReportTask"),
            ("initialize", "3", "InitializeTask"),
        ):
            created = run_dart(
                *task_cli, "add", name, cwd=project, input=f"{choice}\n",
                capture_output=True, text=True, check=True, timeout=20,
            )
            source = project / "lib" / "tasks" / f"{name}_task.dart"
            assert f"app.addTask({class_name}());" in created.stdout
            assert f"class {class_name} extends Task" in source.read_text()

        listed = run_dart(
            *task_cli, "list", cwd=project, capture_output=True, text=True,
            check=True, timeout=20,
        )
        assert "Total: 3 task(s)" in listed.stdout
        assert {"• cleanup", "• daily-report", "• initialize"} <= {
            line.strip() for line in listed.stdout.splitlines()
        }
        cleanup = project / "lib" / "tasks" / "cleanup_task.dart"
        original = cleanup.read_bytes()
        duplicate = run_dart(
            *task_cli, "add", "cleanup", cwd=project, input="3\n",
            capture_output=True, text=True, timeout=20,
        )
        assert duplicate.returncode != 0
        assert cleanup.read_bytes() == original
        run_dart("analyze", cwd=project, check=True, timeout=30)

        command = ["run", "bin/smoke_app.dart", "serve"]
        check_health(project, command)

        def inspect():
            inspection = run_dart(
                *cli, "inspect", "--json", cwd=project, check=True, capture_output=True, text=True
            )
            return json.loads(inspection.stdout)

        facts = inspect()
        assert facts["diagnostics"] == []
        assert facts["routes"]["source"] == "harpy.project.json"
        assert facts["routes"]["availability"] == "partial"
        assert [route["path"] for route in facts["routes"]["entries"]] == ["/", "/health"]
        assert facts["migrations"]["entries"] == []
        (project / "lib/main.dart").write_text(
            "import 'dart:io';\nvoid main() => exit(23);\n"
        )
        assert inspect() == facts
        failure = run_dart(*command, cwd=project, timeout=20)
        assert failure.returncode == 23, failure.returncode

        declarations = project / "harpy.project.json"
        manifest = json.loads(declarations.read_text())
        migration = project / "migrations" / "001_tickets.sql"
        migration.parent.mkdir()
        migration.write_text("-- fixture-db-value-hidden\nselect 1;\n")
        (project / ".env").write_text("KEY=fixture-secret-hidden\n")
        (project / "lib" / "escape.dart").symlink_to(project / ".env")
        manifest["routes"].extend([
            {"method": "GET", "path": "/stale", "source": "lib/stale.dart"},
            {"method": "GET", "path": "/escape", "source": "lib/escape.dart"},
            {"method": "GET", "path": "/outside", "source": "../outside.dart"},
        ])
        manifest["migrations"] = ["migrations/001_tickets.sql", "migrations/missing.sql"]
        declarations.write_text(json.dumps(manifest))
        partial = inspect()
        assert partial["routes"] == facts["routes"]
        assert partial["migrations"]["entries"] == ["migrations/001_tickets.sql"]
        assert set(partial["diagnostics"]) == {
            "route_source_unavailable", "route_declaration_invalid", "migration_source_unavailable"
        }
        assert "fixture-secret-hidden" not in json.dumps(partial)
        assert "fixture-db-value-hidden" not in json.dumps(partial)
        declarations.write_text("{")
        invalid = inspect()
        assert invalid["routes"]["availability"] == "unavailable"
        assert invalid["diagnostics"] == ["project_manifest_invalid"]

        (project / "tickets.json").write_text(
            json.dumps({"name": "tickets", "fields": ["title", "summary"]})
        )
        resource = run_dart(
            *cli, "resource", "apply", "tickets.json",
            cwd=project, check=True, capture_output=True, text=True,
        )
        generated = json.loads(resource.stdout)
        assert generated["applied"]
        declarations.write_text(json.dumps({
            "schemaVersion": 1,
            **generated["declarations"],
        }))
        resource_facts = inspect()
        assert not resource_facts["diagnostics"]
        assert resource_facts["routes"]["entries"] == generated["declarations"]["routes"]
        assert resource_facts["migrations"]["entries"] == generated["declarations"]["migrations"]
        run_dart("test", "test/resources/tickets_test.dart", cwd=project, check=True, timeout=60)


if __name__ == "__main__":
    main()
