import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/harpy_context.dart';
import 'package:harpy/src/cli/skill_manifest.dart';
import 'package:harpy/src/cli/workspace/workspace_control.dart';

const _revision = '2025-11-25';
const _workflowUri = 'harpy://development/workflow';
const _projectUri = 'harpy://development/project';
const _reviewPrompt = 'harpy_review';

// A lightweight entry point for managed MCP launched by the Dart SDK.
Future<void> main(List<String> arguments) async {
  exitCode = await runDevelopmentMcpCommand(arguments.skip(1), arguments.first);
}

/// Runs the development MCP command with the active CLI version.
Future<int> runDevelopmentMcpCommand(
  Iterable<String> arguments,
  String version,
) async {
  final options = <String, String>{};
  for (final option in arguments) {
    final equals = option.indexOf('=');
    if (equals < 0) continue;
    options[option.substring(0, equals)] = option.substring(equals + 1);
  }
  final portOption = options['--workspace-port'];
  final port = int.tryParse(portOption ?? '');
  if (options.length != arguments.length ||
      options.keys.any(
        (key) => key != '--skills' && key != '--workspace-port',
      ) ||
      (portOption != null && (port == null || port < 1 || port > 65535))) {
    stderr.writeln('Usage: harpy mcp [--skills=name,...]');
    return 64;
  }
  await runDevelopmentMcp(
    Directory.current.path,
    version,
    skillNames: options['--skills']?.split(','),
    workspacePort: port,
  );
  return 0;
}

List<Map<String, Object>> _tools(List<String> skills, bool managed) => [
  {
    'name': 'harpy_project',
    'description': 'Describe the current Harpy workspace.',
    'inputSchema': {'type': 'object', 'additionalProperties': false},
    'annotations': {'readOnlyHint': true, 'openWorldHint': false},
  },
  {
    'name': 'harpy_workflow',
    'description': 'Explain Harpy conventions and the development workflow.',
    'inputSchema': {'type': 'object', 'additionalProperties': false},
    'annotations': {'readOnlyHint': true, 'openWorldHint': false},
  },
  if (skills.isNotEmpty)
    {
      'name': 'harpy_skill',
      'description': 'Read a bundled Harpy workflow.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'name': {'type': 'string', 'enum': skills},
        },
        'required': ['name'],
        'additionalProperties': false,
      },
      'annotations': {'readOnlyHint': true, 'openWorldHint': false},
    },
  if (managed)
    {
      'name': workspaceControlToolName,
      'description':
          'Use the active project board, integrations, and candidate. '
          'board_list returns cards. board_save accepts {tasks:[{id?,title?,description?,spec?,stage?}]} '
          'and creates or updates cards as one batch. Use stages backlog, active, review, or done. '
          'integrations_list lists skills and MCP. integration_request accepts {id,enabled}. '
          'skill_request accepts {name} (an enabled bundled skill or auto). '
          'candidate_status returns the active candidate and saved verification evidence. '
          'candidate_request accepts {action} (review, verify, apply, or discard). '
          'Requests await operator confirmation. In brainstorm and review turns use list and status operations.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'operation': {
            'type': 'string',
            'enum': [
              'board_list',
              'board_save',
              'integrations_list',
              'integration_request',
              'skill_request',
              'candidate_status',
              'candidate_request',
            ],
          },
          'input': {'type': 'object'},
        },
        'required': ['operation'],
        'additionalProperties': false,
      },
      'annotations': {'readOnlyHint': false, 'openWorldHint': false},
    },
];

/// Serves Harpy development metadata and managed workspace controls over MCP.
Future<void> runDevelopmentMcp(
  String root,
  String version, {
  List<String>? skillNames,
  int? workspacePort,
}) async {
  final token = Platform.environment['HARPY_WORKSPACE_TOKEN'];
  final managed = workspacePort != null && token != null && token.isNotEmpty;
  final skills = harpySkillNames
      .where((name) => skillNames?.contains(name) ?? true)
      .toList();
  final catalog = harpySkillCatalogFor(skills);
  var negotiated = false;
  var initialized = false;
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      _error(null, -32700, 'Parse error');
      continue;
    }
    if (decoded is! Map<String, dynamic> || decoded['jsonrpc'] != '2.0') {
      _error(null, -32600, 'Invalid request');
      continue;
    }
    if (!decoded.containsKey('id')) {
      if (negotiated && decoded['method'] == 'notifications/initialized') {
        initialized = true;
      }
      continue;
    }
    final id = decoded['id'];
    final method = decoded['method'];
    if (id is! String && id is! int || method is! String) {
      _error(null, -32600, 'Invalid request');
      continue;
    }
    if (method == 'initialize') {
      final params = decoded['params'];
      final requested = params is Map<String, dynamic>
          ? params['protocolVersion']
          : null;
      const compatible = {'2025-06-18', '2025-03-26', '2024-11-05'};
      if (negotiated || requested is! String) {
        _error(id, -32602, 'Invalid initialization');
        continue;
      }
      negotiated = true;
      _result(id, {
        'protocolVersion': compatible.contains(requested)
            ? requested
            : _revision,
        'capabilities': {
          for (final kind in ['tools', 'resources', 'prompts'])
            kind: <String, Object?>{},
        },
        'serverInfo': {'name': 'harpy-development', 'version': version},
        'instructions':
            'Use Harpy project facts and workflow conventions to guide development.',
      });
      continue;
    }
    if (method == 'ping') {
      _result(id, {});
      continue;
    }
    if (!initialized) {
      _error(id, -32002, 'Server not initialized');
      continue;
    }
    switch (method) {
      case 'resources/list':
        _result(id, {
          'resources': [
            {
              'uri': _workflowUri,
              'name': 'Harpy workflow',
              'mimeType': 'text/markdown',
            },
            {
              'uri': _projectUri,
              'name': 'Harpy project facts',
              'mimeType': 'application/json',
            },
          ],
        });
      case 'resources/read':
        final params = decoded['params'];
        final uri = params is Map ? params['uri'] : null;
        final content = switch (uri) {
          _workflowUri => (
            text: '$harpyWorkflow\n$catalog',
            type: 'text/markdown',
          ),
          _projectUri => (
            text: jsonEncode(harpyProjectFacts(root)),
            type: 'application/json',
          ),
          _ => null,
        };
        if (content == null) {
          _error(id, -32602, 'Unknown Harpy resource');
        } else {
          _result(id, {
            'contents': [
              {'uri': uri, 'mimeType': content.type, 'text': content.text},
            ],
          });
        }
      case 'prompts/list':
        _result(id, {
          'prompts': [
            if (skills.contains('code-review'))
              {
                'name': _reviewPrompt,
                'description':
                    'Review a Harpy change for correctness and simplicity.',
              },
          ],
        });
      case 'prompts/get':
        final params = decoded['params'];
        if (params is! Map ||
            params['name'] != _reviewPrompt ||
            !skills.contains('code-review') ||
            switch (params['arguments']) {
              null || Map(isEmpty: true) => false,
              _ => true,
            }) {
          _error(id, -32602, 'Unknown prompt or invalid arguments');
        } else {
          _result(id, {
            'messages': [
              {
                'role': 'user',
                'content': {'type': 'text', 'text': harpySkill('code-review')},
              },
            ],
          });
        }
      case 'tools/list':
        _result(id, {'tools': _tools(skills, managed)});
      case 'tools/call':
        final params = decoded['params'];
        if (params is! Map<String, dynamic>) {
          _error(id, -32602, 'Tool parameters required');
          continue;
        }
        final arguments = params['arguments'];
        if (managed &&
            params['name'] == workspaceControlToolName &&
            arguments is Map<String, dynamic>) {
          final result = await callWorkspaceControl(
            workspacePort,
            token,
            arguments,
          );
          _result(id, {
            'content': [
              {'type': 'text', 'text': jsonEncode(result)},
            ],
            'structuredContent': result,
            if (result.containsKey('error')) 'isError': true,
          });
          continue;
        }
        final text = switch ((params['name'], arguments)) {
          ('harpy_skill', {'name': final String name})
              when arguments is Map &&
                  arguments.length == 1 &&
                  skills.contains(name) =>
            harpySkill(name),
          ('harpy_project', null || Map(isEmpty: true)) => jsonEncode(
            harpyProjectFacts(root),
          ),
          ('harpy_workflow', null || Map(isEmpty: true)) =>
            '$harpyWorkflow\n$catalog',
          _ => null,
        };
        if (text == null) {
          _error(id, -32602, 'Unknown tool or invalid arguments');
        } else {
          _result(id, {
            'content': [
              {'type': 'text', 'text': text},
            ],
            if ((params['name'], arguments) case (
              'harpy_skill',
              {'name': final String name},
            ))
              'structuredContent': inspectBundledSkill(root, name, version),
          });
        }
      default:
        _error(id, -32601, 'Method not found');
    }
  }
}

void _result(Object id, Map<String, Object?> value) =>
    stdout.writeln(jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': value}));

void _error(Object? id, int code, String message) => stdout.writeln(
  jsonEncode({
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  }),
);
