part of 'terminal_workspace.dart';

typedef _ChatLink = ({String target, String directory});

_ChatLink? _chatLink(String target, String directory) {
  if (target.isEmpty ||
      target.length > 4096 ||
      _unsafeTerminalCharacters.hasMatch(target)) {
    return null;
  }
  final uri = Uri.tryParse(target);
  if (uri == null) return null;
  if (uri.scheme == 'http' || uri.scheme == 'https') {
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    return (target: uri.toString(), directory: '');
  }
  // Codex can emit editor-style destinations such as README.md:12.
  final file = target.replaceFirst(RegExp(r':\d+(?::\d+)?$'), '');
  final scheme = Uri.tryParse(file)?.scheme;
  if ((scheme != '' && scheme != 'file' && !path.isAbsolute(file)) ||
      (uri.hasAuthority && uri.host.isNotEmpty && uri.host != 'localhost')) {
    return null;
  }
  return (target: target, directory: directory);
}

extension _WorkspaceChatLinks on _TerminalWorkspace {
  Map<_ChatLink, int> _chatLinks(_Project project) {
    final links = <_ChatLink, int>{};
    void visit(md.Node node, String directory) {
      if (node is! md.Element) return;
      if (node.tag == 'a') {
        final link = _chatLink(node.attributes['href'] ?? '', directory);
        if (link != null) links.putIfAbsent(link, () => links.length + 1);
      }
      for (final child in node.children ?? const <md.Node>[]) {
        visit(child, directory);
      }
    }

    for (final message in project.conversation) {
      for (final node in message.markdown ?? const <md.Node>[]) {
        visit(node, message.directory ?? project.root);
      }
    }
    return links;
  }

  Future<void> _chatLinkCommand(String number) async {
    final project = _project;
    final links = _chatLinks(project);
    if (number.isEmpty) {
      _show(
        'Chat links',
        [
          if (links.isEmpty) 'No links in this conversation.',
          for (final entry in links.entries)
            '[${entry.value}] ${entry.key.target}',
          if (links.isNotEmpty) '\nUse /links <number> to open a link.',
        ].join('\n'),
      );
      return;
    }
    final index = int.tryParse(number) ?? 0;
    if (index < 1 || index > links.length) {
      _notice = 'Chat link unavailable. Use /links to list links.';
      return;
    }
    await _openChatLink(project, links.keys.elementAt(index - 1));
  }

  Future<void> _openChatLink(_Project project, _ChatLink link) async {
    try {
      if (link.directory.isEmpty) {
        final system = Platform.isWindows
            ? path.join(
                Platform.environment['SystemRoot'] ?? r'C:\Windows',
                'System32',
              )
            : null;
        final (executable, arguments) = switch (Platform.operatingSystem) {
          'macos' => ('/usr/bin/open', [link.target]),
          'windows' => (
            path.join(system!, 'rundll32.exe'),
            ['url.dll,FileProtocolHandler', link.target],
          ),
          _ => ('xdg-open', [link.target]),
        };
        final result = await Process.run(
          executable,
          arguments,
          workingDirectory: system,
        );
        if (_closed.isCompleted || !identical(_project, project)) return;
        _notice = result.exitCode == 0
            ? 'Opened in browser'
            : 'Could not open browser';
      } else {
        _previewChatFile(project, link);
      }
    } on ProcessException {
      if (identical(_project, project)) _notice = 'Could not open browser';
    } on FormatException {
      _notice = 'Chat file link is invalid';
    } finally {
      if (!_closed.isCompleted && identical(_project, project)) _draw();
    }
  }

  void _previewChatFile(_Project project, _ChatLink link) {
    final target = link.target;
    final fragment = RegExp(r'#L?(\d+)(?:-L?\d+)?$').firstMatch(target);
    final withoutFragment = fragment == null
        ? target
        : target.substring(0, fragment.start);
    final position = RegExp(r':(\d+)(?::\d+)?$').firstMatch(withoutFragment);
    final filename = position == null
        ? withoutFragment.split('#').first
        : withoutFragment.substring(0, position.start);
    final uri = Uri.parse(filename);
    final file = uri.scheme == 'file'
        ? uri.toFilePath()
        : Uri.decodeComponent(filename);
    final line = int.tryParse(fragment?.group(1) ?? position?.group(1) ?? '');
    for (final root in {link.directory, project.root}) {
      final relative = path.relative(path.join(root, file), from: root);
      final resolved = workspaceFilePath(root, relative);
      if (resolved == null || !File(resolved).existsSync()) continue;
      if (line != null && line > 0) {
        _show(
          '$relative:$line',
          workspaceFilePreview(root, relative, startLine: line),
        );
      } else {
        final format = _filePreviewFormat(relative);
        _show(
          relative,
          workspaceFilePreview(
            root,
            relative,
            numbered: format == _PreviewFormat.text,
          ),
          format: format,
        );
      }
      return;
    }
    _notice = 'Chat file link is outside the workspace or unavailable';
  }
}
