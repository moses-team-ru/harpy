// The official MCP client is installed in the directory passed on the command line.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { resolve } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

if (process.argv.length !== 3) {
  throw new Error('Pass a directory containing @modelcontextprotocol/client@2.4.0');
}
const load = createRequire(resolve(process.argv[2], 'package.json'));
const { Client, StreamableHTTPClientTransport } = load('@modelcontextprotocol/client');
const root = fileURLToPath(new URL('../../', import.meta.url));
const harpy = spawn('dart', [
  `--packages=${root}.dart_tool/package_config.json`,
  `${root}test/mcp/runtime_fixture.dart`,
], { cwd: root, stdio: ['pipe', 'pipe', 'inherit'] });
const ready = createInterface({ input: harpy.stdout });
const watchdog = setTimeout(() => harpy.kill(), 30000);
try {
  const { port } = await new Promise((resolvePort, rejectPort) => {
    ready.once('line', (line) => {
      try {
        resolvePort(JSON.parse(line));
      } catch (error) {
        rejectPort(error);
      }
    });
    harpy.once('error', rejectPort);
    harpy.once('exit', (code) => rejectPort(new Error(`Fixture terminated (${code})`)));
  });
  const transport = new StreamableHTTPClientTransport(
    new URL(`http://127.0.0.1:${port}/mcp`),
    { requestInit: { headers: { Authorization: 'Bearer fixture' } } },
  );
  const client = new Client(
    { name: 'harpy-independent-fixture', version: '1.0.0' },
    { versionNegotiation: { mode: { pin: '2026-07-28' } } },
  );
  try {
    await client.connect(transport);
    assert.equal(client.getProtocolEra(), 'modern');
    assert.equal((await client.listTools()).tools[0].name, 'ticket');
    assert.equal((await client.callTool({ name: 'ticket' })).content[0].text, 'T1');
    assert.equal((await client.listResources()).resources[0].uri, 'harpy://fixture/ticket');
    assert.equal((await client.readResource({ uri: 'harpy://fixture/ticket' })).contents[0].text, 'T1');
    assert.equal((await client.listPrompts()).prompts[0].name, 'ticket');
    assert.equal((await client.getPrompt({ name: 'ticket' })).messages[0].content.text, 'T1');
    console.log('Official MCP client passed modern discovery, tools, resources and prompts.');
  } finally {
    await client.close();
  }
} finally {
  clearTimeout(watchdog);
  ready.close();
  if (harpy.stdin.writable) harpy.stdin.end('\n');
}
