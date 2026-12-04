part of 'terminal_workspace.dart';

extension _WorkspaceIntegrationPanel on _TerminalWorkspace {
  _Project get _integrationProject => _project.candidateSource ?? _project;

  void _reloadIntegrations(_Project project) {
    try {
      final settings = project.settings.read();
      project
        ..integrationIssue = null
        ..integrations = readWorkspaceIntegrations(
          project.root,
          settings,
          onProblem: (message) => project.integrationIssue = message,
        );
    } on FileSystemException {
      project
        ..integrations = []
        ..integrationIssue = 'Could not read project integrations.';
    } on FormatException {
      project
        ..integrations = []
        ..integrationIssue = 'Could not read project integration settings.';
    }
    project.integrationCursor = project.integrationCursor.clamp(
      0,
      max(0, project.integrations.length - 1),
    );
  }

  void _toggleIntegration() {
    final project = _integrationProject;
    final item = project.integrations.elementAtOrNull(
      project.integrationCursor,
    );
    if (item == null) return;
    _reloadIntegrations(project);
    final fresh = project.integrations
        .where((entry) => entry.id == item.id)
        .firstOrNull;
    if (fresh == null ||
        fresh.preference != item.preference ||
        fresh.enabled != item.enabled) {
      _notice = 'Integration changed. Review the current row.';
      return;
    }
    try {
      project.settings.write(
        item.settingKey,
        item.enabled ? false : item.preference,
      );
      if (item.enabled && item.id == 'harpy:${project.selectedSkill}') {
        project.selectedSkill = null;
      }
      _notice =
          '${item.enabled ? 'Disabled' : 'Enabled'} ${item.name} · next agent turn';
    } on FormatException {
      _notice = 'Unable to save workspace settings';
    } on FileSystemException {
      _notice = 'Unable to save workspace settings';
    }
    _reloadIntegrations(project);
  }

  List<_Line> _integrationView(int width, int height) {
    final project = _integrationProject;
    final items = project.integrations;
    final header = [
      _title('SKILLS & MCP · ${project.name}', _Panel.integrations),
      if (project.integrationIssue case final issue?)
        _line('  $issue', _warning),
      _line('  ↑↓ Select · Space toggles · Esc back', _muted),
    ];
    if (items.isEmpty) {
      return [...header, _line('  No integrations available', _muted)];
    }

    final selected = items[project.integrationCursor];
    final selectedServer = selected.server;
    final detail = switch (selectedServer) {
      {'command': final String command} => '  Local command: $command',
      {'url': final String url} => '  Endpoint: ${Uri.parse(url).origin}',
      _ when !selected.bundled => '  Source: ${selected.source}',
      _ => null,
    };
    final showDetail = detail != null && height >= 8;
    final available = max(0, height - header.length - (showDetail ? 1 : 0));
    if (available == 0) return header;

    final columns = width >= 66;
    final nameWidth = columns ? (width ~/ 3).clamp(28, 34) : width;
    final descriptionWidth = max(1, width - (columns ? nameWidth : 6));
    final rows = <_Line>[];
    final itemStarts = <int>[];
    String? section;
    var selectedStart = 0;
    var selectedEnd = 0;
    for (final (index, item) in items.indexed) {
      itemStarts.add(rows.length);
      final group = switch ((item.isMcp, item.bundled)) {
        (true, _) => 'MCP SERVERS · CODEX',
        (false, true) => 'HARPY SKILLS',
        (false, false) => 'PROJECT SKILLS',
      };
      if (group != section) {
        if (section != null) rows.add(_line(''));
        rows.add(_line('  $group', '$_surface$_blue$_bold'));
        section = group;
      }

      final active = index == project.integrationCursor;
      if (active) selectedStart = rows.length;
      final marker = active ? '› ' : '  ';
      final highlight = active ? _selected : '';
      final check = item.enabled ? '[x]' : '[ ]';
      final markTone = item.enabled ? _accent : _muted;
      final text = item.description;
      final description = text[0].toUpperCase() + text.substring(1);
      final wrapped = _wrap(description, descriptionWidth).toList();
      void toggle() {
        project.integrationCursor = index;
        _focus(_Panel.integrations);
        _toggleIntegration();
      }

      rows.add((
        text: '',
        tone: '',
        cells: [
          (text: '$marker$check ', tone: '$highlight$markTone', width: 6),
          (
            text: item.name,
            tone: '$highlight$_bold',
            width: max(0, nameWidth - (columns ? 8 : 6)),
          ),
          if (columns) (text: '  ', tone: highlight, width: 2),
          if (columns)
            (
              text: wrapped.first,
              tone: '$highlight$_muted',
              width: width - nameWidth,
            ),
        ],
        links: const [],
        panel: _Panel.integrations,
        action: toggle,
      ));
      final inset = ' ' * (columns ? nameWidth : 6);
      for (final line in wrapped.skip(columns ? 1 : 0)) {
        rows.add(
          _line(
            '$inset$line',
            '$highlight$_muted',
            _Panel.integrations,
            toggle,
          ),
        );
      }
      if (active) selectedEnd = rows.length;
    }
    final overflow = max(0, selectedEnd - available);
    final start = min(
      selectedStart,
      itemStarts.firstWhere(
        (row) => row >= overflow,
        orElse: () => selectedStart,
      ),
    );
    return [
      ...header,
      ...rows.skip(start).take(available),
      if (showDetail) _line(detail, '$_surface$_muted'),
    ];
  }
}
