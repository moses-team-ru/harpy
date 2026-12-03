"""Exercise the generated Harpy project against the local source package."""

import json
import os
from pathlib import Path
import re
import signal
import subprocess
import tempfile
import time
from urllib.request import urlopen


ROOT = Path(__file__).resolve().parents[2]


def run_dart(*arguments, cwd, **kwargs):
    return subprocess.run(["dart", *arguments], cwd=cwd, **kwargs)


def read_version():
    manifest = (ROOT / "pubspec.yaml").read_text()
    return re.search(r"^version:\s*(\S+)", manifest, re.MULTILINE)[1]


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
        command = ["run", "bin/smoke_app.dart", "serve"]
        check_health(project, command)
        (project / "lib/main.dart").write_text(
            "import 'dart:io';\nvoid main() => exit(23);\n"
        )
        failure = run_dart(*command, cwd=project, timeout=20)
        assert failure.returncode == 23, failure.returncode


if __name__ == "__main__":
    main()
