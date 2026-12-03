"""Exercise the Harpy terminal workspace against two disposable projects."""

import errno
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import sqlite3
import struct
import subprocess
import sys
import tempfile
import termios
import time

root = Path(__file__).resolve().parents[2]
version = re.search(r"^version:\s*(\S+)", (root / "pubspec.yaml").read_text(), re.MULTILINE)[1]
dart = 'dart'
command = [dart, f'--packages={root / ".dart_tool/package_config.json"}', str(root / 'bin/harpy.dart')]
ansi = re.compile(r'\x1b\[[0-9;?]*[A-Za-z]')

with tempfile.TemporaryDirectory(prefix='harpy-tui-') as temp:
    project = Path(temp) / 'helpdesk'
    project.mkdir()
    other = Path(temp) / 'second-project'
    other.mkdir()
    helpers = Path(temp) / 'agents'
    helpers.mkdir()
    agent = helpers / 'codex'
    agent.write_text(f'#!{sys.executable}\n' + '''import json
from pathlib import Path
import sys
import time

args = sys.argv[1:]
assert args[0] == 'exec'
assert '--json' in args
assert 'sandbox_mode="workspace-write"' in args
assert Path('tracked.txt').read_text().strip() == 'old text'
prompt = sys.stdin.read().strip()
session = '12345678-0000-4000-8000-000000000001'
print(json.dumps({'type': 'thread.started', 'thread_id': session}), flush=True)
if prompt == 'wait for stop':
    print(json.dumps({'type': 'item.started', 'item': {'type': 'command_execution'}}), flush=True)
    time.sleep(30)
if prompt == 'first prompt':
    time.sleep(0.6)
if args[1] == 'resume':
    assert session in args
    text = 'Resumed fixture: ' + prompt
else:
    Path('candidate.txt').write_text('candidate output')
    text = 'Fixture replied: ' + prompt
print(json.dumps({'type': 'item.completed', 'item': {'type': 'agent_message', 'text': text}}), flush=True)
''')
    agent.chmod(0o755)
    state = Path(temp) / 'state'

    def git(*args):
        return subprocess.run(['git','-C',str(project),*args], check=True, capture_output=True)

    git('init', '-b', 'main')
    (project / 'tracked.txt').write_text('old text\n')
    git('add', 'tracked.txt')
    git('-c', 'user.email=fixture@example.com', '-c', 'user.name=Fixture', '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', 'commit', '-m', 'fixture')
    (project / 'tracked.txt').write_text('updated text\n')
    (project / 'new.txt').write_text('preview content\n\x1b[5n')
    (project / '.env').write_text('fixture-secret-not-for-display')
    (project / 'untrusted-link').symlink_to(other)
    (other / 'other.txt').write_text('second project file\n')
    external = Path(temp) / 'external schema'
    with sqlite3.connect(external) as db:
        db.execute('CREATE VIEW external_view AS SELECT 1 AS id')
    with sqlite3.connect(project / 'fixture.sqlite') as db:
        db.execute('CREATE TABLE tickets (id INTEGER PRIMARY KEY)')
        db.execute('CREATE TABLE _harpy_migrations (version TEXT)')
        db.execute("INSERT INTO _harpy_migrations VALUES ('001')")

    master, slave = pty.openpty()
    def size(rows, cols):
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', rows, cols, 0, 0))
    size(34, 132)
    before = termios.tcgetattr(slave)
    env = {
        **os.environ,
        'TERM': 'xterm-256color',
        'HARPY_STATE_DIR': str(state),
        'TMPDIR': temp,
        'PATH': f"{helpers}{os.pathsep}{os.environ['PATH']}",
    }

    def launch():
        return subprocess.Popen(command, stdin=slave, stdout=slave, stderr=slave,
                                cwd=project, env=env)

    proc = launch()
    transcript = bytearray()

    def until(*expected):
        offset = len(transcript)
        end = time.monotonic() + 6
        while time.monotonic() < end:
            ready, _, _ = select.select([master], [], [], 0.2)
            if ready:
                try:
                    data = os.read(master, 65536)
                except OSError as error:
                    if error.errno != errno.EIO:
                        raise
                    break
                if not data:
                    break
                transcript.extend(data)
            raw = transcript[offset:].decode(errors='replace')
            frames = raw.split('\x1b[1;1H')[1:]
            for frame in reversed(frames):
                output = ansi.sub('', frame)
                if '^D Quit' in output and all(e in output for e in expected):
                    return output
                if '^D Quit' in output:
                    break
            if proc.poll() is not None:
                break
        raise AssertionError((expected, ansi.sub('', transcript[-5300:].decode(errors='replace'))))

    def send(data, *expected):
        os.write(master, data)
        until(*expected)

    def quit_cli():
        os.write(master, b'\x04')
        end = time.monotonic() + 5
        while time.monotonic() < end:
            ready, _, _ = select.select([master], [], [], 0.2)
            if not ready:
                if proc.poll() is not None:
                    break
                continue
            data = os.read(master, 65536)
            if not data:
                break
            transcript.extend(data)
        assert proc.wait(timeout=1) == 0

    def click(row, label, *expected):
        frames = re.findall(
            rf'\x1b\[{row};1H(.*?)\x1b\[K',
            transcript.decode(errors='replace'),
            re.S,
        )
        text = ansi.sub('', frames[-1])
        column = text.index(label) + 1
        send(f'\x1b[<0;{column};{row}M'.encode(), *expected)

    try:
        until('WORKSPACES', 'PROJECT FILES', 'GIT', 'main', 'tracked.txt', f'v{version}', 'Draft a task', '1 local DB')
        assert b'\x1b[?1049h' in transcript
        assert 'H A R P Y' in ansi.sub('', transcript.decode(errors='replace'))
        assert b'\x1b[?1006h' in transcript
        click(2, 'Agents', '[Agents]', 'Local  ·  No agent  [Selected]', 'Codex', 'Available')
        send(b'\x1b[B\r', 'Selected Codex', '[Selected]')
        send(b'\x1b', '[Task]', 'Send a task')
        send(b'first prompt\r', 'You · first prompt', 'Waiting for reply')
        frame = until('Fixture replied: first prompt', 'Turn finished')
        assert 'Waiting for reply' not in frame
        assert not (project / 'candidate.txt').exists()
        send(b'follow-up\r', 'Resumed fixture: follow-up', 'Turn finished')
        send(b'wait for stop\r', 'Running a command in the candidate workspace')
        send(b'/stop\r', 'Turn cancelled')
        send(b'/agents\r', '[Agents]', 'Codex')
        send(b'\x1b[A\r', 'Local mode · /verify runs checks')
        click(2, 'Board', '[Board]', 'TASK BOARD', 'Press n')
        send(b'nAdd safe mouse support\r', 'Added #1', 'Add safe mouse support')
        click(5, 'Move right', '#1 → In progress')
        assert json.loads(next((state / 'boards').glob('*.json')).read_text())[0]['stage'] == 'active'
        send(b'\x10git\r', '[Git]', 'main')
        send(b'\r', 'Diff', '+updated text', '-old text')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/find new.txt\r', '[Project]', 'new.txt')
        send(b'\r', 'preview content')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(f'/project {other}\r'.encode(), 'second-project', 'other.txt')
        send(b'Second workspace draft\r', 'LOCAL TASK DRAFT', 'Second workspace draft')
        send(b'/project\r\x1b[A\r', 'helpdesk', 'tracked.txt')
        size(24, 100)
        proc.send_signal(signal.SIGWINCH)
        until('helpdesk', 'Draft a task', '1 local DB')
        send(b'/db\r', '[Database]', 'fixture.sqlite')
        send(b'\x1b[B\x1b[B\r', 'table  tickets', 'Applied migrations', '001')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/db\r\x1b[A\x1b[A\r', '/connect sqlite')
        send(f'{external}\r'.encode(), 'view  external_view', 'Database schema loaded')
        send(b'/connect postgres HARPY_TEST_MISSING_DSN\r', 'Set HARPY_TEST_MISSING_DSN')
        if 'HARPY_TEST_POSTGRES_DSN' in env:
            send(b'/connect postgres HARPY_TEST_POSTGRES_DSN\r', 'public.harpy_fixture', 'PostgreSQL · read-only')
        send(b'/agents\r\x1b[B\r', 'Selected Codex')
        quit_cli()
        assert b'\x1b[?1049l' in transcript
        assert b'\x1b[?1006l' in transcript
        assert termios.tcgetattr(slave) == before
        if 'HARPY_TEST_POSTGRES_DSN' in env:
            dsn = env['HARPY_TEST_POSTGRES_DSN']
            assert dsn.encode() not in transcript
            for settings in (state / 'settings').glob('*.json'):
                assert dsn not in settings.read_text()
        assert b'fixture-secret-not-for-display' not in transcript
        assert b'\x1b[5n' not in transcript
        size(34, 132)
        proc = launch()
        until('Restored Codex', 'Send a task', 'second-project', 'external schema')
        send(b'/agents\r', 'Codex  ·  Available  [Selected]')
        send(b'\x1b[A\r', 'Local mode · /verify runs checks')
        quit_cli()
        proc = launch()
        until('Draft a task', 'external schema', 'second-project')
        quit_cli()
        print('Terminal navigation, agent activity and selection, database inspection, restart, and exit passed.')
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=3)
        os.close(slave)
        os.close(master)
