part of 'terminal_workspace.dart';

typedef _WorkspaceApproval = ({
  String id,
  String summary,
  FutureOr<void> Function() apply,
});

extension _WorkspaceAgentControls on _TerminalWorkspace {
  Map<String, Object?> _agentWorkspace(
    _Project project,
    _Project source,
    DevelopmentSession session,
    bool readOnly,
    Map<String, dynamic> arguments,
  ) {
    if (!project.agentRunning ||
        project.cancelRequested ||
        _closed.isCompleted) {
      throw const FormatException('The active agent turn has ended.');
    }
    final operation = arguments['operation'];
    final input = arguments['input'] ?? <String, dynamic>{};
    if (input is! Map<String, dynamic> ||
        arguments.keys.any((key) => key != 'operation' && key != 'input')) {
      throw const FormatException('Invalid workspace tool arguments.');
    }
    final inspection = switch (operation) {
      'board_list' || 'integrations_list' || 'candidate_status' => true,
      _ => false,
    };
    if (inspection && input.isNotEmpty) {
      throw const FormatException('This operation takes no input.');
    }
    if (!inspection && readOnly) {
      throw const FormatException('This Harpy workflow is read-only.');
    }

    switch (operation) {
      case 'board_list':
        return {
          'cards': [
            for (final card in source.board.read())
              _cardData(source.root, card),
          ],
        };
      case 'board_save':
        final patches = input['tasks'];
        if (input.length != 1 ||
            patches is! List ||
            patches.isEmpty ||
            patches.length > 30) {
          throw const FormatException('Supply 1 to 30 tasks in input.tasks.');
        }
        final update = source.board.saveBatch([
          for (final patch in patches) _parseCardPatch(source, session, patch),
        ]);
        source.tasks = update.board;
        if (identical(_project, source)) {
          _draw();
        }
        return {
          'cards': [
            for (final card in update.saved) _cardData(source.root, card),
          ],
        };
      case 'integrations_list':
        _reloadIntegrations(source);
        return {
          'selectedSkill': source.selectedSkill ?? 'auto',
          'integrations': [
            for (final item in source.integrations)
              {
                'id': item.id,
                'name': item.name,
                'kind': item.isMcp ? 'mcp' : 'skill',
                'source': item.source,
                'description': item.description,
                'enabled': item.enabled,
              },
          ],
        };
      case 'integration_request':
        if (input case {
          'id': final String id,
          'enabled': final bool enabled,
        } when input.length == 2) {
          _reloadIntegrations(source);
          final item = source.integrations
              .where((entry) => entry.id == id)
              .firstOrNull;
          if (item == null) throw const FormatException('Unknown integration.');
          if (item.enabled == enabled) return {'status': 'unchanged'};
          final action = enabled ? 'Enable' : 'Disable';
          return _requestWorkspaceApproval(
            source,
            [
              '$action ${item.name} (${item.source})',
              item.description,
              if (enabled && item.server != null) jsonEncode(item.server),
              'Applies to the next agent turn.',
            ].join('\n'),
            () {
              _reloadIntegrations(source);
              final current = source.integrations
                  .where((entry) => entry.id == id)
                  .firstOrNull;
              if (current?.preference != item.preference ||
                  current?.enabled != item.enabled) {
                throw const FormatException(
                  'The integration changed. Ask for a new request.',
                );
              }
              source.settings.write(
                item.settingKey,
                enabled ? item.preference : false,
              );
              if (!enabled && item.id == 'harpy:${source.selectedSkill}') {
                source.selectedSkill = null;
                source.settings.write('skill', null);
              }
              _reloadIntegrations(source);
              _notice = 'Integration updated · next agent turn';
            },
          );
        }
        throw const FormatException(
          'Supply the integration ID and enabled flag.',
        );
      case 'skill_request':
        if (input case {'name': final String name} when input.length == 1) {
          _requireAgentSkill(source, name);
          final previous = source.selectedSkill ?? 'auto';
          if (name == previous) return {'status': 'unchanged'};
          return _requestWorkspaceApproval(
            source,
            'Select Harpy skill · $name',
            () {
              if ((source.selectedSkill ?? 'auto') != previous) {
                throw const FormatException(
                  'The selected skill changed. Ask for a new request.',
                );
              }
              _requireAgentSkill(source, name);
              source.settings.write('skill', name == 'auto' ? null : name);
              source.selectedSkill = name == 'auto' ? null : name;
              _notice = 'Harpy skill · $name';
            },
          );
        }
        throw const FormatException('Supply the skill name or auto.');
      case 'candidate_status':
        final record = _candidateRecord(source, session.candidateId);
        return {
          'id': record.id,
          'base': record.base,
          'commit': record.sealedCommit,
          'status': _candidateStatus(source, record),
          if (record.checks case final checks?)
            'checks': [
              for (final check in checks)
                {'command': check.command, 'exitCode': check.exitCode},
            ],
        };
      case 'candidate_request':
        if (input case {'action': final String action}
            when input.length == 1 &&
                const {
                  'review',
                  'verify',
                  'apply',
                  'discard',
                }.contains(action)) {
          final record = _candidateRecord(source, session.candidateId);
          return _requestWorkspaceApproval(
            source,
            'Candidate $action · ${record.id}\n'
            'Sealed commit: ${record.sealedCommit ?? 'pending review'}',
            () async {
              final current = _candidateRecord(source, record.id);
              if (current.sealedCommit != record.sealedCommit ||
                  current.applied != record.applied) {
                throw const FormatException(
                  'The candidate changed. Ask for a new request.',
                );
              }
              await _candidateCommand('$action ${record.id}');
            },
          );
        }
        throw const FormatException(
          'Choose review, verify, apply, or discard.',
        );
      default:
        throw const FormatException('Unknown workspace operation.');
    }
  }

  Map<String, Object?> _cardData(String root, WorkspaceTask card) => {
    'id': card.id,
    'title': card.title,
    'description': card.description,
    'stage': card.stage.name,
    'spec': card.spec,
    if (card.spec case final spec?)
      'specInProject': workspaceSpecPath(root, spec) != null,
    'outcome': card.outcome,
  };

  WorkspaceTaskPatch _parseCardPatch(
    _Project project,
    DevelopmentSession session,
    Object? value,
  ) {
    if (value is! Map ||
        value.keys.any(
          (key) => !const {
            'id',
            'title',
            'description',
            'stage',
            'spec',
          }.contains(key),
        )) {
      throw const FormatException('Invalid task fields.');
    }
    final id = value['id'];
    if (value.containsKey('id') && (id is! int || id < 1)) {
      throw const FormatException('Task ID must be a positive integer.');
    }
    final title = _cardText(value, 'title', 160);
    final description = _cardText(value, 'description', 4000);
    if (title == '' || (id == null && title == null)) {
      throw const FormatException('Supply a nonempty title for new cards.');
    }
    final stage = TaskStage.values
        .where((stage) => stage.name == value['stage'])
        .firstOrNull;
    if (value.containsKey('stage') && stage == null) {
      throw const FormatException('Unknown card stage.');
    }
    final filename = value['spec'];
    String? spec;
    if (filename != null) {
      if (filename is String &&
          filename.length <= 1024 &&
          !RegExp(r'[\x00-\x1f\x7f]').hasMatch(filename)) {
        spec =
            workspaceSpecPath(session.directory, filename) ??
            workspaceSpecPath(project.root, filename);
      }
      if (spec == null) {
        throw const FormatException(
          'Choose a Markdown file in the project or its candidate.',
        );
      }
    }
    return (
      id: id as int?,
      title: title,
      description: description,
      spec: value.containsKey('spec') ? (path: spec) : null,
      stage: stage,
    );
  }

  String? _cardText(Map<dynamic, dynamic> input, String key, int limit) {
    if (!input.containsKey(key)) return null;
    final value = input[key];
    final control = key == 'description'
        ? RegExp(r'[\x00-\x08\x0b-\x1f\x7f-\x9f]')
        : RegExp(r'[\x00-\x1f\x7f-\x9f]');
    if (value is! String || value.length > limit || control.hasMatch(value)) {
      throw FormatException('Invalid card $key.');
    }
    return value.trim();
  }

  void _requireAgentSkill(_Project project, String name) {
    if (name == 'auto') return;
    _reloadIntegrations(project);
    if (!project.integrations.any(
      (item) => item.id == 'harpy:$name' && item.enabled,
    )) {
      throw const FormatException('Choose an enabled bundled skill.');
    }
  }

  Map<String, Object?> _requestWorkspaceApproval(
    _Project project,
    String summary,
    FutureOr<void> Function() apply,
  ) {
    if (project.workspaceApproval != null) {
      throw const FormatException(
        'An agent request is already awaiting review.',
      );
    }
    project.workspaceApproval = (
      id: project.candidates.newId(),
      summary: summary,
      apply: apply,
    );
    if (identical(project, _project)) {
      _notice = 'Agent request · /agent-action to review';
      _draw();
    }
    return {'status': 'pending', 'review': '/agent-action'};
  }

  Future<void> _workspaceApprovalCommand(String value) async {
    final project = _project;
    final request = project.workspaceApproval;
    if (request == null) {
      _notice = 'No agent request awaiting review';
      return;
    }
    final command = '/agent-action confirm ${request.id}';
    if (value.isEmpty) {
      _show(
        'Agent request',
        '${request.summary}\n\nEnter to approve · /agent-action reject to dismiss',
        confirmCommand: command,
      );
    } else if (value == 'reject') {
      project.workspaceApproval = null;
      _clearPreview();
      _notice = 'Agent request rejected';
    } else if ('/agent-action $value' == command &&
        project.previewTitle == 'Agent request') {
      if (project.agentRunning) {
        _notice = 'Wait for the agent turn to finish';
        _show('Agent request', request.summary, confirmCommand: command);
        return;
      }
      project.workspaceApproval = null;
      _clearPreview();
      try {
        await request.apply();
      } on FormatException catch (error) {
        _notice = error.message;
      } on FileSystemException {
        _notice = 'Unable to apply the agent request';
      }
    } else {
      _notice = 'Use /agent-action to review the request';
    }
  }
}
