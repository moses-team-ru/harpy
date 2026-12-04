"""Exercise the Harpy terminal workspace with disposable projects."""

import errno
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import socket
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
ansi = re.compile(r'\x1b\[[0-9;?]*[A-Za-z]')

with tempfile.TemporaryDirectory(prefix='harpy-tui-') as temp:
    # Use a bundle to load SQLite and give Harpy direct ownership of the PTY.
    build = Path(temp) / 'cli'
    subprocess.run([dart, 'build', 'cli', '--output', str(build)], cwd=root,
                   check=True, timeout=120)
    cli = [str(build / 'bundle' / 'bin' / 'harpy')]
    project = Path(temp) / 'helpdesk'
    project.mkdir()
    other = Path(temp) / 'second-project'
    other.mkdir()
    helpers = Path(temp) / 'agents'
    helpers.mkdir()
    docker = helpers / 'docker'
    docker.write_text("""#!/bin/sh
if [ "$1" = context ]; then
  printf '%s\n' unix:///fixture/docker.sock
else
  printf '%s\t%s\n' fixture-pg '127.0.0.1:15432->5432/tcp'
  printf '%s\t%s\n' fixture-pg-alt '127.0.0.1:25432->5432/tcp'
  if [ -n "$HARPY_TEST_CONTAINER_REDIS_PORT" ]; then
    printf '%s\t%s\n' fixture-redis-alt '127.0.0.1:1->6379/tcp'
    printf '%s\t%s\n' fixture-redis "127.0.0.1:$HARPY_TEST_CONTAINER_REDIS_PORT->6379/tcp"
  fi
fi
""")
    docker.chmod(0o755)
    agent = helpers / 'codex'
    agent.write_text(f'#!{sys.executable}\n' + '''import json
import os
from pathlib import Path
import subprocess
import sys
import time

args = sys.argv[1:]
assert args[0] == 'exec'
assert '--json' in args
assert Path('tracked.txt').read_text().strip() == 'old text'
context = sys.stdin.read().strip()
assert 'You are the Harpy workspace assistant.' in context
prompt = context.split('User request:\\n', 1)[1].strip()
stage = next((name for name in ('brainstorm', 'plan', 'implement', 'review')
              if f'Development stage: {name} ·' in context), None)
mode = 'read-only' if stage in ('brainstorm', 'review') else 'workspace-write'
assert f'sandbox_mode="{mode}"' in args
if stage is not None:
    plan = Path('ticket-pagination-plan.md')
    if stage == 'plan':
        plan.write_text('# Ticket pagination\\n\\n- [ ] Verify the cursor contract.\\n')
    elif stage in ('implement', 'review'):
        assert 'Verify the cursor contract.' in plan.read_text()
    Path(os.environ['TMPDIR'], f'workflow-{stage}.json').write_text(json.dumps({
        'arguments': args, 'context': context, 'cwd': os.getcwd(),
    }))
session = '12345678-0000-4000-8000-000000000001'
print(json.dumps({'type': 'thread.started', 'thread_id': session}), flush=True)
if prompt == 'silent codex':
    time.sleep(30)
if prompt == 'codex forbidden':
    print(json.dumps({'type': 'turn.failed', 'error': {'message': '403 Forbidden fixture'}}), flush=True)
    time.sleep(30)
if prompt == 'codex reconnect':
    print(json.dumps({'type': 'error', 'message': 'Reconnecting fixture'}), flush=True)
    time.sleep(0.25)
if prompt == 'wait for stop':
    print(json.dumps({'type': 'item.started', 'item': {'type': 'command_execution'}}), flush=True)
    time.sleep(30)
if prompt.startswith('integrations '):
    Path(os.environ['TMPDIR'], f'{prompt}.json').write_text(json.dumps({
        'arguments': args, 'context': context,
    }))
if prompt == 'first prompt':
    time.sleep(0.3)
    mcp_command = next(arg for arg in args if arg.startswith('mcp_servers.harpy.command='))
    mcp_args = next(arg for arg in args if arg.startswith('mcp_servers.harpy.args='))
    command = [json.loads(mcp_command.split('=', 1)[1]), *json.loads(mcp_args.split('=', 1)[1])]
    Path(os.environ['TMPDIR'], 'harpy-mcp-command.json').write_text(json.dumps(command))
    print(json.dumps({'type': 'item.completed', 'item': {'type': 'agent_message', 'text': 'Checking the project layout'}}), flush=True)
    print(json.dumps({'type': 'item.started', 'item': {'type': 'command_execution'}}), flush=True)
    time.sleep(0.5)
    print(json.dumps({'type': 'item.completed', 'item': {'type': 'command_execution', 'exit_code': 0}}), flush=True)
if prompt in ('manage board from chat', 'ticket pagination') and stage in (None, 'review'):
    def mcp_config(key):
        return json.loads(next(arg for arg in args if arg.startswith(key + '=')).split('=', 1)[1])
    assert mcp_config('approval_policy') == 'never'
    assert mcp_config('mcp_servers.harpy.required') is True
    assert mcp_config('mcp_servers.harpy.default_tools_approval_mode') == 'approve'
    command = [mcp_config('mcp_servers.harpy.command'), *mcp_config('mcp_servers.harpy.args')]
    token = mcp_config('mcp_servers.harpy.env.HARPY_WORKSPACE_TOKEN')
    requests = [
        {'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-11-25'}},
        {'method': 'notifications/initialized'},
        {'id': 2, 'method': 'tools/list'},
    ]
    def operation(name, data=None):
        item = {'operation': name}
        if data is not None:
            item['input'] = data
        requests.append({'id': len(requests), 'method': 'tools/call', 'params': {
            'name': 'harpy_workspace', 'arguments': item,
        }})
    operation('board_list')
    operation('candidate_status')
    if stage is None:
        Path(os.environ['TMPDIR'], 'workspace-control-fixture.json').write_text(
            json.dumps({'command': command, 'token': token}),
        )
        spec = Path('ticket-pagination-plan.md')
        assert spec.is_file()
        cards = {'tasks': [
            {'title': 'Agent pagination spec', 'spec': str(spec), 'description': 'Verify cursor scope'},
            {'title': 'Agent pagination tests'},
        ]}
        operation('board_save', cards)
        operation('board_save', cards)
        operation('board_save', {'tasks': [{'title': 'Rollback this batch'}, {'id': 99999, 'stage': 'review'}]})
        operation('board_save', {'tasks': [{'title': 'Invalid spec', 'spec': '../outside.md'}]})
        operation('board_list')
        operation('integrations_list')
        operation('integration_request', {'id': 'harpy:resource', 'enabled': False})
        operation('integrations_list')
    else:
        operation('board_save', {'tasks': [{'title': 'Read-only stage must not write'}]})
    result = subprocess.run(
        command, input=''.join(json.dumps({'jsonrpc': '2.0', **req}) + '\\n' for req in requests),
        env={**os.environ, 'HARPY_WORKSPACE_TOKEN': token}, check=True, capture_output=True, text=True,
        timeout=15,
    )
    responses = {item['id']: item['result'] for item in map(json.loads, result.stdout.splitlines())}
    assert any(tool['name'] == 'harpy_workspace' for tool in responses[2]['tools'])
    assert responses[4]['structuredContent']['id']
    if stage is None:
        saved = responses[5]['structuredContent']['cards']
        assert saved == responses[6]['structuredContent']['cards']
        assert saved[0]['spec'] == 'ticket-pagination-plan.md' and not saved[0]['specInProject']
        assert responses[7]['isError'] and responses[8]['isError']
        names = {card['title'] for card in responses[9]['structuredContent']['cards']}
        assert 'Agent pagination spec' in names and 'Rollback this batch' not in names
        assert responses[11]['structuredContent']['status'] == 'pending'
        for ident in (10, 12):
            assert any(row['id'] == 'harpy:resource' and row['enabled']
                       for row in responses[ident]['structuredContent']['integrations'])
    else:
        assert responses[5]['isError'] and 'read-only' in responses[5]['structuredContent']['error']
if prompt == 'manage board from chat':
    text = 'Saved the cards and requested an integration change'
elif stage is not None:
    text = 'Workflow fixture: ' + stage
elif prompt == 'long reply':
    text = '\\n'.join(f'Line {i:02}: ' + '界' * 65 for i in range(40))
elif prompt == 'formatted reply':
    Path('chat-fixture.txt').write_text('original line\\nCandidate preview line\\n')
    text = '\\n'.join([
        '## Formatted reply',
        '',
        '- **Bold title** and `inline code`',
        '- [Candidate file](chat-fixture.txt:2)',
        '- [Browser link](https://example.invalid/harpy)',
        '- [Unavailable](../tracked.txt)',
        '- [Unsupported](javascript:alert%281%29)',
        '',
        '> Quoted text',
        '',
        '```dart',
        '  final value = 42;',
        '```',
    ])
elif args[1] == 'resume':
    assert session in args
    text = 'Resumed fixture: ' + prompt
else:
    Path('candidate.txt').write_text('candidate output')
    text = 'Fixture replied: ' + prompt
print(json.dumps({'type': 'item.completed', 'item': {'type': 'agent_message', 'text': text}}), flush=True)
''')
    agent.chmod(0o755)
    native_agent = '''import json
import os
from pathlib import Path
import subprocess
import sys
import time

name = Path(sys.argv[0]).name
context = sys.stdin.read().strip()
assert 'You are the Harpy workspace assistant.' in context
prompt = context.split('User request:\\n', 1)[1].strip()
args = sys.argv[1:]
assert Path('tracked.txt').read_text().strip() == 'old text'
if prompt.startswith('Task #'):
    assert 'Card description:\\nнужно прям очень круто сделать!' in prompt
    if 'Specification from committed HEAD' in prompt:
        assert 'Card fixture criterion' in prompt
    assert 'Selected Harpy workflow · resource' in context
    assert 'Add a Harpy HTTP resource' in context
time.sleep(0.3)
if prompt == 'silent native':
    time.sleep(30)
if name == 'claude':
    assert '--bare' in args and '--strict-mcp-config' in args
    assert args[args.index('--tools') + 1] == ''
    assert args[args.index('--permission-mode') + 1] == 'dontAsk'
    assert args[args.index('--allowedTools') + 1] == 'mcp__harpy__*'
    config = json.loads(args[args.index('--mcp-config') + 1])['mcpServers']
    assert set(config) == {'harpy'}
    server = config['harpy']
    command = [server['command'], *server['args']]
    environment = server['env']
    if prompt == 'claude auth':
        print(json.dumps({'type': 'result', 'is_error': True,
                          'errors': ['401 Unauthorized fixture']}), flush=True)
        time.sleep(30)
else:
    prefix = 'MIMOCODE' if name == 'mimo' else 'OPENCODE'
    permission = {'*': 'deny', 'harpy_*': 'allow'}
    assert json.loads(os.environ[prefix + '_PERMISSION']) == permission
    config = json.loads(os.environ[prefix + '_CONFIG_CONTENT'])
    assert config['permission'] == config['agent']['build']['permission'] == permission
    assert set(config['mcp']) == {'harpy'}
    server = config['mcp']['harpy']
    assert server['type'] == 'local'
    command = server['command']
    environment = server['environment']
    assert os.environ[prefix + '_DISABLE_PROJECT_CONFIG'] == '1'
    if name == 'mimo':
        assert os.environ['MIMOCODE_CODEX_MODE'] == 'false'
        assert os.environ['MIMOCODE_MCP_TOOL_SEARCH'] == 'false'
    assert Path(os.environ['XDG_CONFIG_HOME']).name.startswith('harpy-provider-config-')
    assert not (Path(os.environ['XDG_CONFIG_HOME']) / 'opencode' / 'opencode.jsonc').exists()
    assert '--pure' in args and args[args.index('--format') + 1] == 'json'
    session = 'ses_' + name + '_fixture_0001'
    if prompt == 'follow-up native':
        assert args[args.index('--session') + 1] == session
    if prompt == 'silent opencode':
        print(json.dumps({'type': 'step_start', 'sessionID': session}), flush=True)
        time.sleep(30)
    if prompt == 'quota opencode':
        print(json.dumps({'type': 'error', 'sessionID': session,
                         'error': {'data': {'message': 'Free usage limit reached'}}}), flush=True)
        time.sleep(30)
    if prompt == 'invalid configuration':
        print('\\x1b[91mConfiguration is invalid at x\\x1b[0m', file=sys.stderr)
        print('configuration-private-fixture', file=sys.stderr)
        sys.exit(1)
if prompt in ('native reply', 'opencode prompt', 'claude prompt'):
    requests = [
        {'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-11-25'}},
        {'method': 'notifications/initialized'},
        {'id': 2, 'method': 'tools/call', 'params': {'name': 'harpy_workspace',
            'arguments': {'operation': 'board_list'}}},
    ]
    result = subprocess.run(
        command, input=''.join(json.dumps({'jsonrpc': '2.0', **req}) + '\\n' for req in requests),
        env={**os.environ, **environment}, check=True, capture_output=True, text=True, timeout=10,
    )
    assert json.loads(result.stdout.splitlines()[-1])['result']['structuredContent'] == {'cards': []}
if name == 'claude':
    print(json.dumps({'type': 'result', 'session_id': 'fixture_claude_session', 'result': 'Claude replied'}))
else:
    if prompt == 'invalid account':
        print(json.dumps({'type': 'error', 'sessionID': session,
                          'error': {'data': {'message': 'Invalid API key fixture'}}}))
    else:
        print(json.dumps({'type': 'text', 'sessionID': session,
                          'part': {'text': name + ' replied'}}))
'''
    for name in ('mimo', 'opencode', 'claude'):
        executable = helpers / name
        executable.write_text(f'#!{sys.executable}\n' + native_agent)
        executable.chmod(0o755)
    state = Path(temp) / 'state'

    def git(*args):
        return subprocess.run(['git','-C',str(project),*args], check=True, capture_output=True)

    git('init', '-b', 'main')
    (project / 'tracked.txt').write_text('old text\n')
    (project / 'tracked_guide.md').write_text('# Old guide\n')
    (project / 'acceptance.md').write_text('# Acceptance\nCard fixture criterion\n')
    (project / 'specs').mkdir()
    (project / 'specs' / 'ticket requirements.md').write_text('# Acceptance\nCard fixture criterion\n')
    (project / 'routes.dart').write_text(
        "import 'dart:async';\n/* fixture\n * preserves comment state */\n"
        "void registerRoutes() { const label = 'tickets'; }\n"
    )
    (project / 'ticket.g.dart').write_text("part of 'ticket.dart';\n")
    (project / 'ticket.freezed.dart').write_text(
        "part of 'ticket.dart';\n// Generated Freezed fixture\nclass Ticket {}\n"
    )
    (project / 'pubspec.lock').write_text('packages:\n  ticket:\n    version: "1.0.0"\n')
    (project / 'analysis_options.yaml').write_text(
        'analyzer:\n  exclude:\n    - "**/*.g.dart"\n  ignore: false # fixture comment\n'
    )
    (project / 'app_ru.arb').write_text('{"ticketTitle": "Новая заявка", "count": 42}\n')
    (project / '.metadata').write_text('project_type: app\n')
    (project / 'AndroidManifest.xml').write_text('<application android:name=".MainApplication" />\n')
    (project / 'gradle.properties').write_text('android.useAndroidX=true\n')
    (project / 'Cargo.lock').write_text('[[package]]\nname = "ticket"\n')
    (project / 'guide.md').write_text(
        '# Preview guide\n- **Useful** instructions\n- [x] Done task\n> A note\n\n'
        '\x60\x60\x60dart\nfinal count = 42;\n\x60\x60\x60\n'
    )
    (project / 'harpy.project.json').write_text(json.dumps({
        'schemaVersion': 1,
        'routes': [{'method': 'GET', 'path': '/tickets', 'source': 'routes.dart'}],
    }))
    (project / 'pubspec.yaml').write_text('name: helpdesk\ndependencies:\n  harpy: ^1.0.0\n')
    git('add', 'tracked.txt', 'tracked_guide.md', 'acceptance.md', 'specs', 'pubspec.yaml', 'routes.dart',
        'harpy.project.json', 'pubspec.lock', 'ticket.g.dart')
    git('-c', 'user.email=fixture@example.com', '-c', 'user.name=Fixture', '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', 'commit', '-m', 'fixture')
    (project / 'tracked.txt').write_text('updated text\n')
    (project / 'tracked_guide.md').write_text('# Updated guide\n- **Tracked** change\n')
    (project / 'pubspec.lock').write_text('packages:\n  ticket:\n    version: "1.0.1"\n')
    (project / 'ticket.g.dart').write_text("part of 'ticket.dart';\nconst generatedVersion = 42;\n")
    (project / 'new.txt').write_text('preview content\n\x1b[5n')
    (project / '.env').write_text('fixture-secret-not-for-display')
    (project / 'untrusted-link').symlink_to(other)
    (other / 'other.txt').write_text('second project file\n')
    external = Path(temp) / 'external schema'
    with sqlite3.connect(external) as db:
        db.execute('CREATE VIEW external_view AS SELECT 1 AS id')
    with sqlite3.connect(project / 'fixture.sqlite') as db:
        db.execute('CREATE TABLE tickets (id INTEGER PRIMARY KEY, title TEXT NOT NULL)')
        db.execute("INSERT INTO tickets VALUES (7, 'Synthetic ticket')")
        db.executemany('INSERT INTO tickets VALUES (?, ?)',
                       [(i, f'Paged ticket {i}') for i in range(100, 156)])
        db.execute('CREATE TABLE _harpy_migrations (version TEXT)')
        db.execute("INSERT INTO _harpy_migrations VALUES ('001')")

    master, slave = pty.openpty()
    def size(rows, cols):
        global terminal_rows
        terminal_rows = rows
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', rows, cols, 0, 0))
    size(34, 132)
    before = termios.tcgetattr(slave)
    settings_dir = Path(temp) / 'user-settings'
    (settings_dir / 'opencode').mkdir(parents=True)
    (settings_dir / 'opencode' / 'opencode.jsonc').write_text('invalid user config fixture')
    env = {
        **os.environ,
        'TERM': 'xterm-256color',
        'HARPY_STATE_DIR': str(state),
        'HARPY_AGENT_IDLE_TIMEOUT_SECONDS': '8',
        'XDG_CONFIG_HOME': str(settings_dir),
        'TMPDIR': temp,
        'PATH': f"{helpers}{os.pathsep}{os.environ['PATH']}",
    }
    env.pop('NO_COLOR', None)
    browser_log = Path(temp) / 'browser-link'
    opener = helpers / 'xdg-open'
    opener.write_text('#!/bin/sh\nprintf "%s\\n" "$@" > "$TMPDIR/browser-link"\n')
    opener.chmod(0o755)

    def launch(checkout=project, environment=env):
        return subprocess.Popen(cli, stdin=slave, stdout=slave, stderr=slave,
                                cwd=checkout, env=environment)

    proc = launch()
    transcript = bytearray()
    frame_rows = []
    screen_row = re.compile(r'\x1b\[(\d+);1H(.*?)\x1b\[K', re.S)

    def until(*expected, timeout=20):
        output = ""
        offset = len(transcript)
        end = time.monotonic() + timeout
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
                lines = screen_row.findall('\x1b[1;1H' + frame)
                if not lines or int(lines[-1][0]) != terminal_rows:
                    continue
                parsed = [ansi.sub('', line) for _, line in lines]
                # Hide outer rails in pane assertions while preserving mouse columns.
                parsed = [
                    '   ' + line[3:-3] + '   ' if line.startswith('  │') and line.endswith('│  ') else line
                    for line in parsed
                ]
                output = '\n'.join(parsed)
                if all(e in output for e in expected):
                    frame_rows[:] = parsed
                    return output
                break
            if proc.poll() is not None:
                break
        raise AssertionError((expected, output or ansi.sub('', transcript[-5300:].decode(errors='replace'))))

    def send(data, *expected, timeout=20):
        os.write(master, data)
        until(*expected, timeout=timeout)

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

    def navigation_row():
        return 3 if frame_rows[0].lstrip().startswith('╭') else 2

    def click(row, label, *expected):
        if row == 'nav':
            row = navigation_row()
        elif isinstance(row, int):
            row += navigation_row() - 2
        if row is None:
            row = next(index for index, line in enumerate(frame_rows, 1) if label in line)
        column = frame_rows[row - 1].index(label) + 1
        send(f'\x1b[<0;{column};{row}M'.encode(), *expected)

    try:
        until('Workspace', 'Work', 'Inspect', 'WORKSPACES', 'PROJECT FILES',
              'GIT', 'main', 'tracked.txt', f'v{version}', 'Draft a task',
              '1 local DB', 'Local · Draft mode', 'Checks: not run', 'KEYBOARD SHORTCUTS')
        nav = navigation_row()
        assert nav == 3 and frame_rows[-1].lstrip().startswith('╰')
        sidebar_start = frame_rows[nav].rindex('│')
        tabs = frame_rows[nav - 1]
        assert tabs.index('Project') < tabs.index('Integrations') < tabs.index('Work  ')
        assert not any('[Integrations]' in line for line in frame_rows[nav:])
        assert all(line.index('KEYBOARD SHORTCUTS') > sidebar_start
                   for line in frame_rows if 'KEYBOARD SHORTCUTS' in line)
        assert not any('^P Commands' in line or '^D Quit' in line for line in frame_rows[-2:])
        assert b'\x1b[?1049h' in transcript
        assert 'H A R P Y' in ansi.sub('', transcript.decode(errors='replace'))
        assert b'\x1b[1m\x1b[38;2;172;255;230m  H A R P Y' in transcript
        assert b'\x1b[?1006h' in transcript
        if 'NO_COLOR' in env:
            assert b'\x1b[38;2;' not in transcript
        else:
            assert re.search(rb'\x1b\[38;2;201;173;255m +acceptance\.md', transcript)
            assert re.search(rb'\x1b\[38;2;241;188;113m[^\x1b\r\n]*M tracked\.txt', transcript)
        click('nav', 'Agents', '[Agents]', 'Local  ·  No agent  [Selected]', 'Codex', 'Available')
        send(b'\x1b[B\r', 'Selected Codex', '[Selected]')
        send(b'\x1b', '[Chat]', 'Send a task')
        send(b'/ta\t', '/task-run')
        send(b'\t', '/task-spec')
        send(b'\x15/no-matching-command\t', '[Chat]', '/no-matching-command')
        send(b'\x15', 'Send a task')
        send(b'first prompt\r', 'AGENT CHAT', 'You · first prompt', 'Waiting for reply', '[Stop]')
        assert any('Waiting for reply' in line.split('│')[1]
                   for line in frame_rows[2:-2] if line.count('│') == 2)
        assert not any('Waiting for reply' in line for line in frame_rows[-2:])
        until('Checking the project layout', 'Running a command in the candidate workspace')
        frame = until('Codex · Fixture replied: first prompt', 'Turn finished', '[Candidate]')
        assert 'Running a command' not in frame
        assert 'Command exited with status 0' not in frame
        assert not (project / 'candidate.txt').exists()
        send(b'follow-up', '[Send]')
        click(None, '[Send]', 'Resumed fixture: follow-up', 'Turn finished')
        send(b'wait for stop\r', 'Running a command in the candidate workspace')
        click(None, '[Stop]', 'Turn cancelled')
        send(b'long reply\r', 'Line 39:', 'Turn finished')
        send(b'a draft\x1b[A', '1 lines below', 'a draft')
        send(b'\x1bO', '1 lines below', 'a draft')
        send(b'A', '2 lines below', 'a draft')
        send(b'\x1bOB', '1 lines below', 'a draft')
        send(b'\x1b[B', 'Line 39:', 'a draft')
        assert any(re.search(r'› a draft +│', line) for line in frame_rows)
        assert not any('lines below' in line for line in frame_rows)
        send(b'\x15', 'Send a task')
        send(b'\x1b[5~', '10 lines below', 'Line 34:')
        send(b'\x1b[6~', 'Line 39:')
        render_offset = len(transcript)
        send(b'formatted reply\r', '▸ Formatted reply', '• Bold title and inline code',
                     'Candidate file [1]', 'Browser link [2]', 'Unavailable [3]',
                     'Unsupported', '│ Quoted text', 'final value = 42;', 'Turn finished')
        assert b'**Bold title**' not in transcript[render_offset:]
        assert b'\x1b[1mBold' in transcript[render_offset:]
        assert not any('Unsupported [' in line for line in frame_rows)
        click(None, 'Candidate file', 'PREVIEW · chat-fixture.txt:2', 'Candidate preview line')
        assert not any('original line' in line for line in frame_rows)
        send(b'\x1b', 'AGENT CHAT')
        send(b'/links\r', 'PREVIEW · Chat links', '[2] https://example.invalid/harpy')
        send(b'/links 3\r', 'Chat file link is outside the workspace or unavailable')
        send(b'/links 1\r', 'PREVIEW · chat-fixture.txt:2', 'Candidate preview line')
        send(b'\x1b', 'AGENT CHAT')
        if sys.platform.startswith('linux'):
            click(None, 'Browser link', 'Opened in browser')
            assert browser_log.read_text() == 'https://example.invalid/harpy\n'
        send(b'codex forbidden\r', 'Codex · Access denied', '403 Forbidden fixture', 'Turn failed')
        send(b'silent codex\r', 'Codex stopped responding', 'No reply or progress for 8s', 'Turn failed')
        send(b'codex reconnect\r', 'Reconnecting to provider')
        until('Resumed fixture: codex reconnect', 'Turn finished')
        send(b'/agents\r\x1b[B\x1b[B\r', 'Selected MiMo Code')
        send(b'\x1b', '[Chat]', 'Send a task')
        send(b'invalid account\r', 'Waiting for reply')
        frame = until('Authentication failed', 'Invalid API key fixture', 'Turn failed')
        assert 'Waiting for reply' not in frame
        send(b'native reply\r', 'mimo replied', 'Turn finished')
        send(b'follow-up native\r', 'mimo replied', 'Turn finished')
        send(b'silent native\r', 'MiMo Code stopped responding', 'No reply or progress for 8s', 'Turn failed')
        send(b'/agents\r\x1b[B\r', 'Selected OpenCode')
        send(b'\x1b', '[Chat]', 'Send a task')
        send(b'opencode prompt\r', 'opencode replied', 'Turn finished')
        send(b'invalid configuration\r', 'The provider rejected its configuration', 'Turn failed')
        assert b'configuration-private-fixture' not in transcript
        send(b'quota opencode\r', 'OpenCode · Usage limit reached', 'Turn failed')
        send(b'silent opencode\r', 'Waiting for OpenCode model')
        frame = until('OpenCode stopped responding', 'No reply or progress for 8s', 'Turn failed')
        assert 'Waiting for OpenCode model' not in frame
        send(b'OpenCode recovered\r', 'opencode replied', 'Turn finished')
        send(b'/agents\r\x1b[A\x1b[A\r', 'Selected Claude Code')
        send(b'\x1b', '[Chat]', 'Send a task')
        send(b'claude prompt\r', 'Claude replied', 'Turn finished')
        send(b'claude auth\r', 'Claude Code · Authentication failed', '401 Unauthorized fixture', 'Turn failed')
        send(b'silent native\r', 'Claude Code stopped responding', 'No reply or progress for 8s', 'Turn failed')
        send(b'/agents\r\x1b[A\x1b[A\r', 'Local mode · /verify runs checks')
        click('nav', 'Board', '[Board]', 'TASK BOARD', 'Press n')
        send(b'n', 'NEW CARD', 'Title', '[Save]', '[Cancel]')
        send(b'\r', 'Enter a title for this card.')
        send('Add safe mouse support\tнужно прям очень круто сделать!\r'.encode(),
             'Added #1', 'Add safe mouse support', 'нужно прям очень круто сделать!')
        click(5, 'Move right', '#1 → In progress')
        assert json.loads(next((state / 'boards').glob('*.json')).read_text())[0]['stage'] == 'active'
        send(b'\r', 'EDIT CARD #1', 'Add safe mouse support', 'Tab  Next field')
        send(b'\x15Cancelled title', 'Cancelled title')
        click(None, '[Cancel]', 'Add safe mouse support')
        click(5, '[Edit]', 'EDIT CARD #1', 'Add safe mouse support')
        send(b'\x15Check mouse support\t\tmissing.md\r', 'Spec file needs a project .md path')
        assert 'Check mouse support' in '\n'.join(frame_rows)
        send(b'\x15spe\t', 'specs/')
        send(b'tick\t', 'specs/ticket requirements.md')
        click(None, '[Save]', 'Saved #1', 'Spec file: specs/ticket requirements.md')
        click('nav', 'Agents', '[Agents]')
        send(b'\x1b[B\x1b[B\x1b[B\r', 'Selected MiMo Code')
        send(b'\x1b', '[Chat]')
        send(b'/sk\t res\t\r', 'Harpy skill · resource')
        click('nav', 'Board', '[Board]')
        send(b'r', 'Task #1', 'mimo replied', 'Turn finished')
        card = json.loads(next((state / 'boards').glob('*.json')).read_text())[0]
        assert card['spec'] == 'specs/ticket requirements.md'
        assert card['outcome'] == 'Reply received · review pending'
        size(20, 64)
        proc.send_signal(signal.SIGWINCH)
        until('[Chat]', 'mimo replied', '[^G Keys]')
        click('nav', 'Board', '[Board]', 'Check mouse support', 'Reply received · review pending')
        send(b's', 'EDIT CARD #1', 'specs/ticket requirements.md')
        click(1, '[^G Keys]', 'KEYBOARD SHORTCUTS', 'Tab  Complete path', 'Esc  Cancel editing')
        send(b'\x1b', 'EDIT CARD #1', 'specs/ticket requirements.md')
        send(b'\x07', 'KEYBOARD SHORTCUTS', 'Enter  Save card')
        send(b'\x07', 'EDIT CARD #1', 'specs/ticket requirements.md')
        send(b'\x1b[Z\x1b[Z\x15Retest mouse support\r', 'Saved #1', 'Retest mouse support')
        card = json.loads(next((state / 'boards').glob('*.json')).read_text())[0]
        assert card['title'] == 'Retest mouse support' and card['stage'] == 'active'
        assert card['spec'] == 'specs/ticket requirements.md'
        assert card['outcome'] == 'Reply received · review pending'
        send(b's\x15\r', 'Saved #1', 'Spec file: None linked')
        card = json.loads(next((state / 'boards').glob('*.json')).read_text())[0]
        assert 'spec' not in card and 'outcome' not in card
        send(b'r', 'Task #1', 'mimo replied', 'Turn finished')
        send(b'/bo\t\r', '[Board]', 'Retest mouse support')
        size(34, 132)
        proc.send_signal(signal.SIGWINCH)
        until('[Board]', 'KEYBOARD SHORTCUTS', 'Retest mouse support')
        click('nav', 'Chat', '[Chat]')
        send(b'/agents\r\x1b[A\x1b[A\x1b[A\r', 'Local mode · /verify runs checks')

        send(b'\x10git\r', '[Git]', 'main')
        click(None, 'M tracked.txt', 'Diff', '+updated text', '-old text', '•  M tracked.txt')
        assert b'\x1b[?25h' not in transcript.rsplit(b'\x1b[1;1H', 1)[-1]
        click(None, 'M tracked_guide.md', 'PREVIEW · tracked_guide.md',
              '• Tracked change', '[Show diff]', '•  M tracked_guide.md')
        send(b'\x14', 'Diff · tracked_guide.md', '+# Updated guide', '[Preview file]')
        click(None, '[Preview file]', 'PREVIEW · tracked_guide.md', '• Tracked change')
        click(None, '?? guide.md', 'PREVIEW · Untracked file · guide.md',
              '• Useful instructions', '☑ Done task', '• ?? guide.md')
        offset = len(transcript)
        click(None, 'M pubspec.lock', 'PREVIEW · pubspec.lock', 'version: "1.0.1"', '[Show diff]')
        if 'NO_COLOR' not in env:
            assert b'\x1b[38;2;201;173;255mversion' in transcript[offset:]
        send(b'\x14', 'Diff · pubspec.lock', '+    version: "1.0.1"')
        click(None, 'M ticket.g.dart', 'PREVIEW · ticket.g.dart', 'const generatedVersion = 42;')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/find new.txt\r', '[Project]', 'new.txt')
        send(b'\r', 'preview content', '• new.txt')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/find routes.dart\r', '[Project]', 'routes.dart')
        offset = len(transcript)
        send(b'\r', 'PREVIEW · routes.dart', "import 'dart:async';", 'preserves comment state')
        if 'NO_COLOR' not in env:
            raw = transcript[offset:]
            assert b'\x1b[38;2;201;173;255m\x1b[1mimport' in raw
            assert b'\x1b[38;2;129;211;149m\'dart:async\'' in raw
            assert b'\x1b[38;2;148;163;183m * preserves comment state' in raw
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/find guide.md\r', '[Project]', 'guide.md')
        send(b'\r', 'PREVIEW · guide.md', 'Preview guide', '• Useful instructions',
             '│ A note', 'final count = 42;')
        preview = '\n'.join(frame_rows)
        assert '# Preview guide' not in preview
        assert '**Useful**' not in preview
        send(b'\x1b', '[Task]', 'Draft a task')
        for filename, visible_text, highlighted_token in (
            ('analysis_options.yaml', 'ignore: false # fixture comment',
             b'\x1b[38;2;148;163;183m# fixture comment'),
            ('app_ru.arb', '"ticketTitle": "Новая заявка"',
             b'\x1b[38;2;201;173;255m"ticketTitle"'),
            ('.metadata', 'project_type: app', b'\x1b[38;2;201;173;255mproject_type'),
            ('AndroidManifest.xml', 'android:name=".MainApplication"',
             b'\x1b[38;2;201;173;255mandroid:name'),
            ('gradle.properties', 'android.useAndroidX=true',
             b'\x1b[38;2;201;173;255mandroid.useAndroidX'),
            ('Cargo.lock', '[[package]]', b'\x1b[38;2;135;192;255m[[package]]'),
            ('ticket.freezed.dart', 'class Ticket {}',
             b'\x1b[38;2;201;173;255m\x1b[1mclass'),
        ):
            send(f'/find {filename}\r'.encode(), '[Project]', filename)
            offset = len(transcript)
            send(b'\r', f'PREVIEW · {filename}', visible_text)
            if 'NO_COLOR' not in env:
                assert highlighted_token in transcript[offset:], filename
            send(b'\x1b', '[Task]', 'Draft a task')
        send(f'/project {other}\r'.encode(), 'second-project', 'other.txt')
        send(b'Second workspace draft\r', 'LOCAL TASK DRAFT', 'Second workspace draft')
        click('nav', 'Checks', '[Checks]', 'CHECKS · second-project',
              '[Run local checks]', 'dart analyze', '──▶', 'dart test', '○ Ready')
        offset = len(transcript)
        click(None, '[Run local checks]', 'Checks: failed', '✕ Failed', '[Open log]')
        assert b'Checks: analyzing' in transcript[offset:]
        assert b'Checks: testing' in transcript[offset:]
        assert not any('Exit ' in line for line in frame_rows)
        if 'NO_COLOR' not in env:
            assert re.search(rb'\x1b\[38;2;251;150;155m[^\x1b\r\n]*' + '✕ Failed'.encode(),
                             transcript[offset:])
        click(None, 'dart test', 'LOG · dart test', '✕ Failed', 'Exit ', '[Back to pipeline]')
        send(b'\x1b', 'CHECKS · second-project', 'dart analyze', '──▶', 'dart test')
        assert not any('LOG ·' in line for line in frame_rows)
        send(b'\x1b', 'LOCAL TASK DRAFT', 'Second workspace draft')
        send(b'/checks\r', '[Checks]', 'Checks: failed', '✕ Failed')
        send(b'\x1b', 'LOCAL TASK DRAFT', 'Second workspace draft')
        send(b'/project\r\x1b[A\r', 'helpdesk', 'tracked.txt', 'Checks: not run')
        size(24, 100)
        proc.send_signal(signal.SIGWINCH)
        until('helpdesk', 'Draft a task', '1 local DB')
        size(20, 64)
        proc.send_signal(signal.SIGWINCH)
        until('[Task]', 'Draft a task', 'Local · Draft mode', '[^G Keys]')
        click(None, 'Checks: not run', '[Checks]', 'CHECKS · helpdesk', '[Run local checks]')
        size(20, 38)
        proc.send_signal(signal.SIGWINCH)
        until('[Checks]', 'dart analyze', '↓', 'dart test', '○ Ready')
        assert next(i for i, line in enumerate(frame_rows) if 'dart analyze' in line) < next(
            i for i, line in enumerate(frame_rows) if 'dart test' in line)
        size(20, 64)
        proc.send_signal(signal.SIGWINCH)
        until('[Checks]', 'dart analyze', '──▶', 'dart test')
        send(b'\x1b', '[Task]', 'Draft a task')
        click(1, '[^G Keys]', 'KEYBOARD SHORTCUTS', '^P Commands')
        click(None, '^P Commands', 'COMMAND PALETTE', 'Search commands')
        send(b'git\r', '[Git]', 'tracked.txt')
        send(b'\x1b', '[Task]', 'Draft a task')
        offset = len(transcript)
        send(b'/help\r', 'COMMAND PALETTE', 'WORKSPACE', '/project')
        if 'NO_COLOR' not in env:
            assert b'\x1b[38;2;135;192;255m\x1b[1m' in transcript[offset:]
        send(b'/files', 'Search commands: /files', 'Open project files')
        click(None, 'Open project files', '[Project]', 'PROJECT FILES')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/help\r', 'COMMAND PALETTE')
        send(b'/find', 'Search commands: /find', 'Search project files')
        click(None, '/find <name>', '› /find ')
        assert not any('COMMAND PALETTE' in line for line in frame_rows)
        send(b'\x15', 'Draft a task')
        size(20, 38)
        proc.send_signal(signal.SIGWINCH)
        until('[Task]', 'Draft a task')
        send(b'\x1b[Z', '[Integrations]', 'SKILLS & MCP', 'HARPY SKILLS',
             'Implement scheduled work')
        send(b'\x1b[Z', '[Project]', 'WORKSPACES')
        send(b'\t', '[Integrations]', 'SKILLS & MCP')
        send(b'\t', '[Task]', 'Draft a task')
        size(24, 100)
        proc.send_signal(signal.SIGWINCH)
        until('WORKSPACES', 'PROJECT FILES', 'Draft a task')
        send(b'/db\r', '[Database]', 'fixture.sqlite', 'Connect MySQL…',
             'Connect MongoDB…', 'Connect Redis…')
        send(b'\x1b[B' * 5 + b'\r', '[Query]', 'table  tickets', 'Applied migrations', '001')
        sidebar = [line.rsplit('│', 1)[-1] for line in frame_rows[2:-2]]
        connect = next(index for index, line in enumerate(sidebar) if 'Connect Redis…' in line)
        assert sidebar[connect + 1].strip().startswith('────')
        assert sidebar[connect + 2].startswith('  fixture.sqlite')
        assert any(line.startswith('    table  tickets') for line in sidebar)
        assert b'\x1b[1m  fixture.sqlite' in transcript
        send(b'\x1b[Z', '[Database]', 'table  tickets')
        send(b'\x1b[B' * 2 + b'\r', '[Query]', 'SELECT * FROM "tickets"',
             'Synthetic ticket', 'id  INTEGER', 'title  TEXT', '50 rows')
        sidebar = [line.rsplit('│', 1)[-1] for line in frame_rows[2:-2]]
        assert any(line.startswith('  ⌄ table  tickets') for line in sidebar)
        assert any(line.startswith('        id  INTEGER') for line in sidebar)
        send(b'\x15SELECT ti', 'SELECT title')
        assert b'\x1b[38;2;184;190;199mtle' in transcript
        send(b'\t FROM tic\t WHERE id = 7\r', 'SELECT title FROM tickets WHERE id = 7',
             'Synthetic ticket', '1 row')
        send(b'\x15DELETE FROM tickets\r', 'Use SELECT columns FROM table')
        send(b'\x15SELECT title FROM tickets WHERE id = 8\r', 'No rows matched')
        send(b'\x15SELECT title FROM tickets WHERE id >= 100 ORDER BY id\r',
             'Page 1', 'Paged ticket 100', 'PgDn next')
        send(b'\x1b[6~', 'Page 2', 'Paged ticket 150', 'PgUp back')
        send(b'\x1b[5~', 'Page 1', 'Paged ticket 100')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/find fixture.sqlite\r', '[Project]', 'fixture.sqlite')
        send(b'\r', '[Query]', 'SQLite', 'table  tickets', 'Applied migrations')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/db\r\x1b[B\r', 'CONNECT · PostgreSQL', 'Find Docker ports')
        send(b'\x0c', 'fixture-pg', '127.0.0.1:25432')
        send(b'\x1b[B\x1b[B\r', 'Docker · fixture-pg-alt · 127.0.0.1:25432')
        send(b'HARPY_TEST_MISSING_DSN\r', 'Set HARPY_TEST_MISSING_DSN')
        send(b'\x1b', '[Task]', 'Draft a task')
        if 'HARPY_TEST_CONTAINER_REDIS_PORT' in env:
            send(b'/db\r' + b'\x1b[B' * 4 + b'\r', 'CONNECT · Redis')
            port = env['HARPY_TEST_CONTAINER_REDIS_PORT']
            send(b'\x0c', 'fixture-redis-alt', f'fixture-redis  127.0.0.1:{port}')
            click(None, f'fixture-redis  127.0.0.1:{port}', '[Query]', 'Redis · read-only',
                  'Database schema loaded', 'harpy-fixture-key')
            send(b'GET harpy-fixture-key\r', 'synthetic-fixture-value')
            send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/db\r\x1b[5~\r', 'CONNECT · SQLite', 'bind-mounted file')
        send(f'{external}\r'.encode(), 'view  external_view', 'Database schema loaded')
        send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/connect mongo HARPY_TEST_MISSING_DSN\r', 'Set HARPY_TEST_MISSING_DSN')
        if any(variable in env for variable in (
            'HARPY_TEST_POSTGRES_DSN', 'HARPY_TEST_MYSQL_DSN',
            'HARPY_TEST_MONGO_DSN', 'HARPY_TEST_REDIS_DSN',
        )):
            size(36, 156)
            proc.send_signal(signal.SIGWINCH)
            until('[Task]', 'Draft a task')
        if 'HARPY_TEST_POSTGRES_DSN' in env:
            send(b'/connect postgres HARPY_TEST_POSTGRES_DSN\r', 'public.harpy_fixture', 'PostgreSQL · read-only')
            send(b'\x1b', '[Task]', 'Draft a task')
        for engine, variable, expected in (
            ('mysql', 'HARPY_TEST_MYSQL_DSN', 'harpy_marker'),
            ('mongo', 'HARPY_TEST_MONGO_DSN', 'collection  tickets'),
            ('redis', 'HARPY_TEST_REDIS_DSN', 'Database  4'),
        ):
            if variable in env:
                send(f'/connect {engine} {variable}\r'.encode(), expected, 'Database schema loaded')
                send(b'\x1b', '[Task]', 'Draft a task')
        send(b'/agents\r\x1b[B\r', 'Selected Codex')
        quit_cli()
        assert b'\x1b[?1049l' in transcript
        assert b'\x1b[?1006l' in transcript
        assert termios.tcgetattr(slave) == before
        for variable in ('HARPY_TEST_POSTGRES_DSN', 'HARPY_TEST_MYSQL_DSN',
                         'HARPY_TEST_MONGO_DSN', 'HARPY_TEST_REDIS_DSN'):
            if variable in env:
                dsn = env[variable]
                assert dsn.encode() not in transcript
                for settings in (state / 'settings').glob('*.json'):
                    assert dsn not in settings.read_text()
        assert b'fixture-secret-not-for-display' not in transcript
        assert b'\x1b[5n' not in transcript
        size(34, 132)
        proc = launch()
        until('Restored Codex', 'Skill resource', 'Send a task', 'second-project', 'external schema')
        send(b'/agents\r', 'Codex  ·  Available  [Selected]')
        send(b'\x1b[A\r', 'Local mode · /verify runs checks')
        send(b'\x1b/runs\r', 'Verified runs', 'No verified runs recorded for this workspace.')
        quit_cli()
        proc = launch()
        until('Draft a task', 'external schema', 'second-project')
        quit_cli()

        pilot = Path(temp) / 'candidate-pilot'
        pilot.mkdir()

        def pilot_git(*args):
            return subprocess.run(
                ['git', '-C', str(pilot), *args], check=True, capture_output=True, text=True,
            ).stdout.strip()

        pilot_git('init', '-b', 'main')
        pilot_git('config', 'user.name', 'Harpy Fixture')
        pilot_git('config', 'user.email', 'fixture@example.invalid')
        pilot_git('config', 'commit.gpgsign', 'false')
        (pilot / 'tracked.txt').write_text('old text\n')
        (pilot / 'pubspec.yaml').write_text(
            "name: candidate_pilot\nenvironment:\n  sdk: '^3.10.0'\n"
            "dev_dependencies:\n  test: any\n"
        )
        secret = pilot / 'host-secret.txt'
        host_listener = socket.socket()
        host_listener.bind(('127.0.0.1', 0))
        host_listener.listen()
        port = host_listener.getsockname()[1]
        (pilot / 'test').mkdir()
        here = json.dumps(str(pilot.resolve()))
        private_file = json.dumps(str(secret.resolve()))
        (pilot / 'test' / 'candidate_test.dart').write_text(f"""
import 'dart:io';
import 'package:test/test.dart';

void main() {{
  test('candidate checks use an isolated checkout', () async {{
    expect(Platform.environment['AWS_SECRET_ACCESS_KEY'], isNull);
    expect(Directory.current.resolveSymbolicLinksSync(), isNot({here}));
    expect(() => File({private_file}).readAsStringSync(), throwsA(isA<FileSystemException>()));
    await expectLater(
      Socket.connect('127.0.0.1', {port}, timeout: const Duration(seconds: 2)),
      throwsA(isA<SocketException>()),
    );
    expect(File('candidate.txt').readAsStringSync().trim(), 'good candidate');
  }});
}}
""")
        pilot_git('add', 'pubspec.yaml', 'tracked.txt', 'test')
        (pilot / '.gitignore').write_text('.dart_tool/\nhost-secret.txt\n')
        pilot_git('add', '.gitignore')
        pilot_git('-c', 'core.hooksPath=/dev/null', 'commit', '-qm', 'Baseline')
        base = pilot_git('rev-parse', 'HEAD')
        secret.write_text('fixture-credential')
        pilot_env = {**env, 'AWS_SECRET_ACCESS_KEY': 'fixture-credential'}
        size(36, 180)
        proc = launch(pilot, pilot_env)
        until('candidate-pilot', 'Draft a task')
        send(b'/agents\r\x1b[B\r', 'Selected Codex')
        send(b'\x1b', '[Chat]', 'Send a task')
        send(b'candidate fixture\r', 'Fixture replied: candidate fixture', 'Turn finished')
        worktrees = pilot_git('worktree', 'list', '--porcelain').splitlines()
        candidate, = (
            Path(line.removeprefix('worktree ')) for line in worktrees
            if line.startswith('worktree ') and Path(line.removeprefix('worktree ')) != pilot.resolve()
        )
        added = candidate / 'candidate.txt'
        assert added.read_text() == 'candidate output'
        assert not (pilot / added.name).exists()

        def review(candidate_id='', content='candidate output', expected_base=base):
            os.write(master, f'/candidate review {candidate_id}\r'.encode())
            screen = until('Candidate review', 'Candidate:', 'Commit:', f'+{content}')
            found_id = re.search(r'Candidate: (\S+)', screen).group(1)
            commit = re.search(r'Commit: ([0-9a-f]{40})\b', screen).group(1)
            assert pilot_git('show', f'{commit}:candidate.txt') == content
            assert pilot_git('rev-parse', f'{commit}^') == expected_base
            send(b'\x1b', '[Chat]')
            return found_id, commit

        candidate_id, initial_commit = review()
        send(b'/new\r', 'New agent session')
        quit_cli()
        proc = launch(pilot, pilot_env)
        until('Restored Codex', 'candidate-pilot', 'Send a task')
        send(b'/candidate list\r', 'Candidates', candidate_id)
        send(b'\x1b', '[Chat]')
        send(f'/candidate {candidate_id}\r'.encode(), 'candidate.txt')
        send(b'/verify\r', 'Review this checkout and run /candidate verify.')
        send(f'/project {pilot}\r'.encode(), 'candidate-pilot', 'Send a task')

        added.write_text('bad candidate\n')
        _, bad_commit = review(candidate_id, 'bad candidate')
        assert bad_commit != initial_commit
        candidate_state = candidate.parent.parent
        with (candidate_state / 'locks' / f'{candidate_id}.lock').open('a') as lease:
            fcntl.lockf(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
            send(f'/candidate verify {candidate_id}\r'.encode(), 'Candidate is busy in another Harpy session.')
        send(f'/candidate verify {candidate_id}\r'.encode(), 'Candidate checks failed', '[Checks]', timeout=90)
        state = json.loads((candidate_state / 'records.json').read_text())
        bad_checks = state['candidates'][candidate_id]['checks']
        assert [check['exitCode'] for check in bad_checks] == [0, 1], bad_checks
        send(b'\x1b', '[Chat]')
        send(f'/candidate apply {candidate_id}\r'.encode(), 'Candidate has no passing checks')
        assert pilot_git('rev-parse', 'HEAD') == base
        assert not (pilot / added.name).exists()

        added.write_text('good candidate\n')
        _, commit = review(candidate_id, 'good candidate')
        try:
            send(f'/candidate verify {candidate_id}\r'.encode(),
                 'Candidate checks passed', '[Checks]', timeout=90)
        except AssertionError as error:
            state = json.loads((candidate_state / 'records.json').read_text())
            raise AssertionError(state['candidates'][candidate_id]['checks']) from error
        send(b'\x1b', '[Chat]')
        host_listener.close()
        assert (candidate_state / 'records.json').stat().st_mode & 0o777 == 0o600
        assert pilot_git('for-each-ref', '--format=%(objectname)',
                         'refs/harpy/candidates') == commit
        quit_cli()
        proc = launch(pilot, pilot_env)
        until('Restored Codex', 'candidate-pilot', 'Send a task')
        send(f'/candidate checks {candidate_id}\r'.encode(), '[Checks]', 'Passed')
        send(b'\x1b', '[Chat]')

        apply = f'/candidate apply {candidate_id} {commit}'
        send(f'{apply}\r'.encode(), 'Preview the candidate application first.')
        assert pilot_git('rev-parse', 'HEAD') == base

        def confirm_apply(prepare=None, expected='Candidate applied'):
            send(f'/candidate apply {candidate_id}\r'.encode(), 'Apply candidate', apply)
            if prepare is None:
                send(b'\r', expected)
                return
            send(b'\x1b', '[Chat]')
            prepare()
            send(f'{apply}\r'.encode(), expected)

        confirm_apply(
            lambda: added.write_text('after checks\n'),
            'Candidate changed. Review and verify it again.',
        )
        assert pilot_git('rev-parse', 'HEAD') == base
        assert not (pilot / added.name).exists()
        added.write_text('good candidate\n')

        tracked = pilot / 'tracked.txt'
        confirm_apply(lambda: tracked.write_text('local edit\n'), 'The destination has uncommitted changes.')
        assert tracked.read_text() == 'local edit\n'
        assert pilot_git('rev-parse', 'HEAD') == base
        assert not (pilot / added.name).exists()
        tracked.write_text('old text\n')

        confirm_apply(
            lambda: pilot_git('-c', 'core.hooksPath=/dev/null', 'commit', '--allow-empty', '-qm', 'Moved'),
            'The destination moved since the candidate was created.',
        )
        assert pilot_git('rev-parse', 'HEAD') not in (base, commit)
        assert not (pilot / added.name).exists()
        pilot_git('reset', '--soft', base)

        with (pilot / '.git' / 'harpy-apply.lock').open('a') as lease:
            fcntl.lockf(lease, fcntl.LOCK_EX | fcntl.LOCK_NB)
            confirm_apply(expected='Another candidate apply is in progress.')
        confirm_apply()
        assert pilot_git('rev-parse', 'HEAD') == commit
        assert (pilot / added.name).read_text() == 'good candidate\n'
        assert not pilot_git('status', '--porcelain')
        assert not pilot_git('for-each-ref', 'refs/harpy/candidates')

        retained_worktrees = pilot_git('worktree', 'list', '--porcelain')
        send(b'/new\r', 'New agent session')
        send(b'candidate fixture\r', 'Fixture replied: candidate fixture', 'Turn finished')
        discard_id, _ = review(expected_base=commit)
        send(f'/candidate discard {discard_id}\r'.encode(), 'Discard candidate')
        send(b'\r', 'Candidate discarded')
        assert pilot_git('worktree', 'list', '--porcelain') == retained_worktrees
        assert not pilot_git('for-each-ref', 'refs/harpy/candidates')

        custom_skill = pilot / '.agents' / 'skills' / 'triage' / 'SKILL.md'
        custom_skill.parent.mkdir(parents=True)
        custom_skill.write_text(
            '---\ndescription: Triage incoming support tickets.\n---\n'
            '# Triage fixture\nOperator-approved project instructions.\n'
        )
        (pilot / '.mcp.json').write_text(json.dumps({
            'mcpServers': {'team-docs': {
                'url': 'https://example.invalid/mcp',
                'description': 'Search the team playbook.',
            }},
        }))
        pilot_git('add', '.agents', '.mcp.json')
        pilot_git('-c', 'core.hooksPath=/dev/null', 'commit', '-qm', 'Add project integrations')
        click('nav', 'Integrations', 'SKILLS & MCP', 'HARPY SKILLS', 'PROJECT SKILLS',
              'MCP SERVERS · CODEX', '[ ] triage', '[ ] team-docs', '[x] security',
              'Triage incoming support tickets.', 'Search the team playbook.')
        click(None, '[x] security', '[ ] security', 'Disabled security')
        click(None, '[ ] triage', '[x] triage', 'Enabled triage')
        click(None, '[ ] team-docs', '[x] team-docs', 'Enabled team-docs')
        send(b'\x1b', '[Project]')
        click('nav', 'Chat', '[Chat]')
        send(b'integrations enabled\r', 'Fixture replied: integrations enabled', 'Turn finished')
        launch_settings = json.loads((Path(temp) / 'integrations enabled.json').read_text())
        launch_arguments = launch_settings['arguments']
        assert 'Operator-approved project instructions.' in launch_settings['context']
        assert '- security:' not in launch_settings['context']
        assert 'mcp_servers.team-docs.url="https://example.invalid/mcp"' in launch_arguments
        assert 'mcp_servers.team-docs.enabled=true' in launch_arguments
        assert any(arg.startswith('skills.config=') and '/triage/SKILL.md",enabled=false' in arg
                   for arg in launch_arguments)
        harpy_command = next(arg for arg in launch_arguments if arg.startswith('mcp_servers.harpy.command='))
        harpy_args = next(arg for arg in launch_arguments if arg.startswith('mcp_servers.harpy.args='))
        (Path(temp) / 'harpy-mcp-filtered.json').write_text(json.dumps([
            json.loads(harpy_command.split('=', 1)[1]),
            *json.loads(harpy_args.split('=', 1)[1]),
        ]))
        send(b'/workflow\r', 'Development workflow', '/workflow plan <request>')
        stage_checkouts = set()
        for stage, skill in [
            ('brainstorm', 'brainstorm'), ('plan', 'planning'),
            ('implement', 'critical-review-loop'), ('review', 'code-review'),
        ]:
            send(f'/workflow {stage} ticket pagination\r'.encode(),
                 f'Workflow fixture: {stage}', 'Turn finished')
            turn = json.loads((Path(temp) / f'workflow-{stage}.json').read_text())
            stage_checkouts.add(turn['cwd'])
            assert turn['cwd'] != str(pilot.resolve())
            assert f'Selected Harpy workflow · {skill}' in turn['context']
            assert 'Candidate comparison base:' in turn['context']
            assert 'resume' in turn['arguments']
            if stage in ('brainstorm', 'review'):
                assert 'mcp_servers.team-docs.enabled=false' in turn['arguments']
                assert not any('example.invalid' in arg for arg in turn['arguments'])
            else:
                assert 'mcp_servers.team-docs.enabled=true' in turn['arguments']
        assert len(stage_checkouts) == 1
        assert not (pilot / 'ticket-pagination-plan.md').exists()
        send(b'manage board from chat\r', 'Saved the cards and requested an integration change',
             'Agent request', '/agent-action')
        access = json.loads((Path(temp) / 'workspace-control-fixture.json').read_text())
        messages = [
            {'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-11-25'}},
            {'method': 'notifications/initialized'},
            {'id': 2, 'method': 'tools/call', 'params': {
                'name': 'harpy_workspace', 'arguments': {'operation': 'board_list'},
            }},
        ]
        expired = subprocess.run(access['command'], env={
            **os.environ, 'HARPY_WORKSPACE_TOKEN': access['token'],
        }, input=''.join(json.dumps({'jsonrpc': '2.0', **msg}) + '\n' for msg in messages),
            check=True, capture_output=True, text=True, timeout=15, cwd=pilot)
        assert json.loads(expired.stdout.splitlines()[-1])['result']['isError']
        send(b'/board\r', 'TASK BOARD · 2 TASKS', 'Spec file: ticket-pagination-plan.md',
             '#1  Agent pagination spec')
        send(b'\x1b[B', '#2  Agent pagination tests')
        click('nav', 'Chat', '[Chat]')
        send(b'/agent-action\r', 'Agent request', 'Disable resource (Harpy)')
        send(b'\r', 'Integration updated')
        send(b'/integrations\r', 'SKILLS & MCP', '[x] triage')
        assert '[ ] resource' in '\n'.join(frame_rows)
        click(None, '[x] code-review', '[ ] code-review', 'Disabled code-review')
        click('nav', 'Chat', '[Chat]')
        send(b'/workflow review ticket pagination\r', 'Enable code-review in /integrations')
        send(b'\x15', 'Send a task')
        send(b'/integrations\r', 'SKILLS & MCP', '[x] triage')
        click(None, '[x] triage', '[ ] triage', 'Disabled triage')
        click(None, '[x] harpy', '[ ] harpy', 'Disabled harpy')
        click(None, '[x] team-docs', '[ ] team-docs', 'Disabled team-docs')
        send(b'\x1b', '[Project]')
        click('nav', 'Chat', '[Chat]')
        send(b'integrations disabled\r', 'Fixture replied: integrations disabled', 'Turn finished')
        launch_settings = json.loads((Path(temp) / 'integrations disabled.json').read_text())
        assert 'resume' not in launch_settings['arguments']
        assert 'Operator-approved project instructions.' not in launch_settings['context']
        assert 'mcp_servers.harpy.enabled=false' in launch_settings['arguments']
        assert 'mcp_servers.team-docs.enabled=false' in launch_settings['arguments']
        assert not any('example.invalid' in arg for arg in launch_settings['arguments'])
        quit_cli()
        proc = launch(pilot, pilot_env)
        until('Restored Codex', 'candidate-pilot', 'Send a task')
        click('nav', 'Project', '[Project]')
        send(b'i', 'SKILLS & MCP', '[ ] triage', '[ ] team-docs', '[ ] harpy', '[ ] security')
        click(None, '[x] checks', '[ ] checks', 'Disabled checks')
        send(b' ', '[x] checks', 'Enabled checks')
        quit_cli()
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=3)
        os.close(slave)
        os.close(master)

    requests = [
        {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {'protocolVersion':'2025-11-25'}},
        {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
        {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
        {'jsonrpc': '2.0', 'id': 3, 'method': 'tools/call', 'params': {'name':'harpy_project'}},
        {'jsonrpc': '2.0', 'id': 4, 'method': 'tools/call', 'params': {'name':'harpy_project', 'arguments':{'path':'../'}}},
        {'jsonrpc': '2.0', 'id': 5, 'method': 'tools/call', 'params': {'name':'harpy_skill', 'arguments':{'name':'resource'}}},
        {'jsonrpc': '2.0', 'id': 6, 'method': 'tools/call', 'params': {'name':'harpy_skill', 'arguments':{'name':'../resource'}}},
        {'jsonrpc': '2.0', 'id': 7, 'method': 'tools/call', 'params': {'name':'harpy_project', 'arguments':{'path':str(other)}}},
        {'jsonrpc': '2.0', 'id': 8, 'method': 'tools/call', 'params': {'name':'read_file'}},
        {'jsonrpc': '2.0', 'id': 9, 'method': 'tools/call', 'params': {'name':'harpy_skill', 'arguments':{'name':'checks'}}},
        {'jsonrpc': '2.0', 'id': 10, 'method': 'resources/read', 'params': {'uri':'harpy://development/project'}},
        {'jsonrpc': '2.0', 'id': 11, 'method': 'resources/read', 'params': {'uri':'file:///private/fixture'}},
        {'jsonrpc': '2.0', 'id': 12, 'method': 'prompts/get', 'params': {'name':'harpy_review'}},
        {'jsonrpc': '2.0', 'id': 13, 'method': 'tools/call', 'params': {'name':'harpy_skill', 'arguments':{'name':'security'}}},
    ]
    command = json.loads((Path(temp) / 'harpy-mcp-command.json').read_text())
    mcp = subprocess.run(command, input=''.join(json.dumps(r) + '\n' for r in requests),
                         check=True, capture_output=True, text=True, timeout=20, cwd=project)
    (hello, tools, project_result, invalid, skill, invalid_skill, absolute, unknown,
     checks_skill, resource, invalid_resource, prompt, security_skill) = [
        json.loads(line) for line in mcp.stdout.splitlines()
    ]
    filtered_command = json.loads((Path(temp) / 'harpy-mcp-filtered.json').read_text())
    filtered = subprocess.run(
        filtered_command, input=''.join(json.dumps(r) + '\n' for r in requests),
        check=True, capture_output=True, text=True, timeout=20, cwd=project,
    )
    responses = {item['id']: item for item in map(json.loads, filtered.stdout.splitlines())}
    filtered_tools = responses[2]['result']['tools']
    skill_tool = next(tool for tool in filtered_tools if tool['name'] == 'harpy_skill')
    assert 'security' not in skill_tool['inputSchema']['properties']['name']['enum']
    assert responses[13]['error']['code'] == -32602
    assert 'security' not in responses[10]['result']['contents'][0]['text']
    assert hello['result']['protocolVersion'] == '2025-11-25'
    assert {tool['name'] for tool in tools['result']['tools']} == {'harpy_project', 'harpy_workflow', 'harpy_skill'}
    checks_cli = subprocess.run(
        [*cli, 'skill', 'checks'], cwd=project, check=True, capture_output=True, text=True, timeout=20,
    )
    assert checks_cli.stdout == checks_skill['result']['content'][0]['text']
    skill_tool = next(tool for tool in tools['result']['tools'] if tool['name'] == 'harpy_skill')
    reference_dir = root / 'skills' / 'harpy-development' / 'references'
    assert set(skill_tool['inputSchema']['properties']['name']['enum']) == {
        file.stem for file in reference_dir.glob('*.md')
    }
    security_cli = subprocess.run(
        [*cli, 'skill', 'security'], cwd=project, check=True, capture_output=True,
        text=True, timeout=20,
    )
    assert security_cli.stdout == security_skill['result']['content'][0]['text']
    assert 'Execute untrusted code' in security_cli.stdout
    assert 'harpy spec plan <manifest>' in checks_cli.stdout
    skill_metadata = subprocess.run(
        [*cli, 'skill', 'checks', '--json'], cwd=project, check=True, capture_output=True,
        text=True, timeout=20,
    )
    assert json.loads(skill_metadata.stdout) == checks_skill['result']['structuredContent']
    assert invalid_resource['error']['code'] == -32602
    assert prompt['result']['messages'][0]['role'] == 'user'
    assert prompt['result']['messages'][0]['content']['text'] == (
        reference_dir / 'code-review.md'
    ).read_text()
    inspection = subprocess.run(
        [*cli, 'inspect', '--json'], cwd=project, check=True, capture_output=True, text=True, timeout=20,
    )
    facts = json.loads(inspection.stdout)
    assert facts == json.loads(project_result['result']['content'][0]['text'])
    assert facts == json.loads(resource['result']['contents'][0]['text'])
    assert facts['kind'] == 'Harpy application' and facts['schemaVersion'] == 1
    assert facts['diagnostics'] == ['entrypoint_unavailable']
    assert facts['routes']['availability'] == 'partial'
    assert facts['routes']['entries'] == [{'method': 'GET', 'path': '/tickets', 'source': 'routes.dart'}]
    assert 'fixture-secret-not-for-display' not in mcp.stdout + inspection.stdout
    assert invalid['error']['code'] == -32602
    assert 'Add a Harpy HTTP resource' in skill['result']['content'][0]['text']
    assert invalid_skill['error']['code'] == -32602
    assert absolute['error']['code'] == -32602
    assert unknown['error']['code'] == -32602
    (other / 'pubspec.yaml').symlink_to(project / 'pubspec.yaml')
    isolated = subprocess.run(
        [*cli, 'inspect', '--json'], cwd=other, check=True, capture_output=True, text=True, timeout=20,
    )
    isolated_facts = json.loads(isolated.stdout)
    assert isolated_facts['kind'] == 'Unknown'
    assert isolated_facts['diagnostics'] == ['manifest_unavailable']
    print('Terminal navigation, agent activity and errors, database inspection, '
          'restart, candidate review and apply, staged workflows, and MCP passed.')
