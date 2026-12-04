part of 'terminal_workspace.dart';

extension _WorkspaceCandidates on _TerminalWorkspace {
  List<String> _candidateChoices(String value) {
    const actions = ['list', 'review', 'verify', 'checks', 'apply', 'discard'];
    final separator = value.indexOf(' ');
    final action = separator < 0 ? '' : value.substring(0, separator);
    if (separator >= 0 && (!actions.contains(action) || action == 'list')) {
      return [];
    }
    final prefix = separator < 0 ? value : value.substring(separator + 1);
    final lead = separator < 0 ? '' : '$action ';
    final source = _project.candidateSource ?? _project;
    try {
      return [
        if (separator < 0)
          for (final action in actions)
            if (action.startsWith(prefix)) '$action ',
        for (final record in source.candidates.read().reversed)
          if (record.id.startsWith(prefix)) '$lead${record.id}',
      ];
    } on FormatException {
      return [];
    } on FileSystemException {
      return [];
    }
  }

  Future<DevelopmentSession> _createDevelopmentSession(
    _Project project,
    String executable,
    int? card,
  ) async {
    final git = await CandidateGit.open(project.root);
    final store = project.candidates;
    final record = CandidateRecord(
      id: store.newId(),
      commonDirectory: git.commonDirectory,
      base: git.base,
      branch: git.branch,
      card: card,
    );
    final directory = store.directoryFor(record.id);
    store.save(record);
    await git.createWorktree(directory, record.base);
    return DevelopmentSession(
      await Directory(directory).resolveSymbolicLinks(),
      executable,
      record.id,
      version,
    );
  }

  CandidateRecord _candidateRecord(_Project project, String? id) {
    final records = project.candidates.read();
    if (id == null && records.isNotEmpty) return records.last;
    for (final record in records) {
      if (record.id == id) return record;
    }
    throw const FormatException('No matching candidate. Use /candidate list.');
  }

  Future<CandidateGit> _candidateGit(
    _Project project,
    CandidateRecord record,
  ) async {
    final git = await CandidateGit.open(project.root);
    if (git.root != project.root ||
        git.commonDirectory != record.commonDirectory) {
      throw const FormatException(
        'Candidate belongs to a different repository.',
      );
    }
    return git;
  }

  void _saveCandidate(
    _Project project,
    CandidateRecord previous,
    CandidateRecord next,
  ) {
    if (!project.candidates.replace(previous, next)) {
      throw const FormatException('Candidate state changed. Try again.');
    }
  }

  Future<void> _candidateCommand(String value) async {
    final selected = _project;
    final source = selected.candidateSource ?? selected;
    final words = value.isEmpty
        ? const <String>[]
        : value.split(RegExp(r'\s+'));
    final action = words.firstOrNull;
    final changesCandidate =
        action == 'review' ||
        action == 'verify' ||
        action == 'apply' ||
        action == 'discard';
    if (changesCandidate &&
        (source.candidateActionRunning || source.agentRunning)) {
      _notice = 'Wait for the active candidate action or agent turn.';
      return;
    }
    if (changesCandidate) source.candidateActionRunning = true;
    RandomAccessFile? lease;
    try {
      if (action == 'list' && words.length == 1) {
        final records = source.candidates.read();
        _show(
          'Candidates',
          [
            for (final record in records.reversed)
              [
                record.id,
                _candidateStatus(source, record),
                if (record.card case final card?) 'card #$card',
              ].join(' · '),
            if (records.isEmpty) 'No candidates for this project.',
          ].join('\n'),
        );
        return;
      }
      final identifiedAction = changesCandidate || action == 'checks';
      final allowed = action == 'apply' || action == 'discard'
          ? 3
          : (identifiedAction ? 2 : 1);
      if (words.length > allowed) {
        throw const FormatException(
          'Use /candidate [ID], list, review, verify, checks, apply, or discard.',
        );
      }
      final id = identifiedAction ? words.elementAtOrNull(1) : action;
      var record = _candidateRecord(source, id ?? selected.openCandidateId);
      if (action == 'checks') {
        _showCandidateChecks(source, record);
        return;
      }
      if (changesCandidate) {
        lease = source.candidates.lock(record.id);
        record = _candidateRecord(source, record.id);
      }
      final git = await _candidateGit(source, record);
      if (!_stillViewing(selected)) return;
      final directory = source.candidates.directoryFor(record.id);
      if (!changesCandidate) {
        if (record.applied && !Directory(directory).existsSync()) {
          throw const FormatException(
            'The applied candidate worktree is missing.',
          );
        }
        await git.validateWorktree(directory);
        if (!_stillViewing(selected)) return;
        final index = _register(
          Directory(directory).resolveSymbolicLinksSync(),
        );
        projects[index]
          ..candidateSource = source
          ..openCandidateId = record.id;
        _select(index);
        _notice = 'Candidate ${record.id} · /candidate review';
        return;
      }
      final sealedCommit = record.sealedCommit;
      if (!record.applied &&
          sealedCommit != null &&
          record.branch != null &&
          git.branch == record.branch &&
          git.base == sealedCommit) {
        final recovered = record.copyWith(applied: true);
        _saveCandidate(source, record, recovered);
        record = recovered;
      }
      if (record.applied) {
        await git.pruneSeals(record.id);
        _notice = 'Candidate applied · ${record.id}';
        return;
      }
      if (action != 'apply' || words.length < 3) {
        source.candidateConfirmation = null;
      }
      switch (action) {
        case 'discard':
          final command = '/candidate discard ${record.id} confirm';
          if (words.length == 2) {
            _show(
              'Discard candidate',
              'Remove candidate ${record.id} and its worktree?\n\n$command',
              confirmCommand: command,
            );
            return;
          }
          if (words.length != 3 || words.last != 'confirm') {
            throw const FormatException(
              'Use /candidate discard ID to preview.',
            );
          }
          if (FileSystemEntity.typeSync(directory, followLinks: false) !=
              FileSystemEntityType.notFound) {
            await git.removeCandidateWorktree(directory);
          }
          await git.pruneSeals(record.id);
          source.candidates.remove(record.id);
          if (source.developmentSession?.candidateId == record.id) {
            source.developmentSession = null;
          }
          final visible = _project;
          projects.removeWhere(
            (project) =>
                identical(project.candidateSource, source) &&
                project.openCandidateId == record.id,
          );
          final index = projects.indexOf(visible);
          if (index < 0) {
            _select(projects.indexOf(source));
          } else {
            _projectIndex = index;
            _projectCursor = index;
          }
          _clearPreview();
          _notice = 'Candidate discarded · ${record.id}';
        case 'review':
          await _reviewCandidate(selected, source, record, git, directory);
        case 'verify':
          await _verifyCandidate(selected, source, record, git, directory);
        case 'apply':
          await _applyCandidate(
            selected,
            source,
            record,
            git,
            directory,
            words.elementAtOrNull(2),
          );
      }
    } on FormatException catch (error) {
      if (_stillViewing(selected) || _stillViewing(source)) {
        _notice = error.message;
      }
    } on FileSystemException {
      if (_stillViewing(selected) || _stillViewing(source)) {
        _notice = 'Could not access the candidate workspace or state.';
      }
    } on ProcessException {
      if (_stillViewing(selected) || _stillViewing(source)) {
        _notice = 'Could not start Git. Check PATH.';
      }
    } finally {
      lease?.closeSync();
      if (changesCandidate) source.candidateActionRunning = false;
      if (!_closed.isCompleted) _draw();
    }
  }

  bool _stillViewing(_Project project) =>
      !_closed.isCompleted && identical(project, _project);

  void _showCandidateChecks(_Project source, CandidateRecord record) {
    if (source.verification != null || source.candidateActionRunning) {
      throw const FormatException('Local checks are already running.');
    }
    final checks = record.checks;
    if (checks == null) {
      throw const FormatException('This candidate has no saved check results.');
    }
    if (!identical(source, _project)) _select(projects.indexOf(source));
    if (checks.firstOrNull?.command == candidateSetupCommand) {
      _show('Candidate dependencies', formatLocalChecks(checks));
      return;
    }
    source
      ..checkCandidateCommit = record.sealedCommit
      ..checks = checks
      ..checkIndex = 0
      ..checksLogOpen = false
      ..checksOffset = 0
      ..checksCancelled = false
      ..cancelledCheck = null;
    _focus(_Panel.checks);
  }

  String _candidateStatus(_Project project, CandidateRecord record) {
    if (record.applied) return 'applied';
    if (!Directory(project.candidates.directoryFor(record.id)).existsSync()) {
      return 'worktree missing';
    }
    final checks = record.checks;
    if (checks != null) {
      final result = localChecksPassed(checks)
          ? (record.isolatedChecks ? 'passed' : 'needs isolated verification')
          : 'failed';
      return 'checks $result · ${record.sealedCommit!.substring(0, 12)}';
    }
    return record.sealedCommit == null ? 'draft' : 'awaiting checks';
  }

  Future<void> _reviewCandidate(
    _Project selected,
    _Project source,
    CandidateRecord record,
    CandidateGit git,
    String directory,
  ) async {
    final tree = await git.candidateTree(directory, record.base);
    final diff = await git.diff(record.base, tree);
    if (!_stillViewing(selected)) return;
    if (diff.isEmpty) {
      if (record.sealedCommit != null) {
        _saveCandidate(source, record, record.withoutSeal());
      }
      await git.pruneSeals(record.id);
      if (!_stillViewing(selected)) return;
      _notice = 'Candidate has no changes to review.';
      return;
    }
    final currentCommit = record.sealedCommit;
    final commit = currentCommit != null && tree == record.sealedTree
        ? currentCommit
        : await git.seal(record.id, record.base, tree);
    if (commit != currentCommit) {
      _saveCandidate(
        source,
        record,
        record.copyWith(sealedCommit: commit, sealedTree: tree),
      );
    }
    await git.pruneSeals(record.id, keep: commit);
    if (!_stillViewing(selected)) return;
    _show(
      'Candidate review',
      [
        'Candidate: ${record.id}',
        'Commit: $commit',
        'Base: ${record.base}',
        'Target: ${record.branch ?? 'detached checkout'}',
        'Run /candidate verify ${record.id} after reviewing this diff.',
        '',
        diff,
      ].join('\n'),
      diff: true,
    );
  }

  Future<void> _checkCandidateTree(
    CandidateRecord record,
    CandidateGit git,
    String directory,
  ) async {
    final tree = await git.candidateTree(directory, record.base);
    if (record.sealedTree != tree) {
      throw const FormatException(
        'Candidate changed. Review and verify it again.',
      );
    }
  }

  Future<void> _verifyCandidate(
    _Project selected,
    _Project source,
    CandidateRecord record,
    CandidateGit git,
    String directory,
  ) async {
    final commit = record.sealedCommit;
    if (commit == null) {
      throw const FormatException('Review and seal the candidate first.');
    }
    if (source.verification != null) {
      throw const FormatException('Local checks are already running.');
    }
    await git.requireSeal(record.id, commit);
    await _checkCandidateTree(record, git, directory);
    if (!_stillViewing(selected)) return;
    final cleared = record.copyWith(checks: null);
    _saveCandidate(source, record, cleared);
    final store = source.candidates;
    final checkout = store.verificationDirectoryFor(store.newId());
    await git.createWorktree(checkout, commit);
    List<LocalCheck>? checks;
    try {
      if (!_stillViewing(selected) || source.verification != null) return;
      if (!identical(source, selected)) _select(projects.indexOf(source));
      checks = await _verify(
        source,
        directory: checkout,
        candidateCommit: commit,
        checkRevision: () => git.validateRevision(checkout, commit),
      );
      if (checks != null) {
        _saveCandidate(
          source,
          cleared,
          cleared.copyWith(
            checks: checks,
            isolatedChecks: localChecksPassed(checks),
          ),
        );
      }
    } finally {
      await git.removeVerificationWorktree(checkout);
    }
    if (_stillViewing(source)) {
      if (checks != null &&
          checks.firstOrNull?.command != candidateSetupCommand) {
        final result = localChecksPassed(checks) ? 'passed' : 'failed';
        _notice = 'Candidate checks $result';
      } else if (source.checksCancelled) {
        _notice = 'Candidate checks cancelled';
      }
    }
  }

  Future<void> _applyCandidate(
    _Project selected,
    _Project source,
    CandidateRecord record,
    CandidateGit git,
    String directory,
    String? confirmation,
  ) async {
    final commit = record.sealedCommit;
    final branch = record.branch;
    if (branch == null) {
      throw const FormatException('Candidate has no destination branch.');
    }
    if (confirmation != null) {
      final pending = source.candidateConfirmation;
      source.candidateConfirmation = null;
      if (pending?.id != record.id ||
          pending?.commit != commit ||
          confirmation != commit) {
        throw const FormatException('Preview the candidate application first.');
      }
      _clearPreview();
    }
    if (commit == null ||
        !record.isolatedChecks ||
        !localChecksPassed(record.checks ?? const [])) {
      throw const FormatException(
        'Candidate has no passing checks from isolated verification for this commit.',
      );
    }
    await _checkCandidateTree(record, git, directory);
    if (!_stillViewing(selected)) return;
    if (confirmation == null) {
      source.candidateConfirmation = (id: record.id, commit: commit);
      final command = '/candidate apply ${record.id} $commit';
      _show(
        'Apply candidate',
        [
          'Candidate: ${record.id}',
          'Target: $branch',
          'Base: ${record.base}',
          'Commit: $commit',
          '',
          'Enter to confirm the fast-forward',
          command,
        ].join('\n'),
        confirmCommand: command,
      );
      return;
    }
    await git.apply(
      id: record.id,
      branch: branch,
      base: record.base,
      commit: commit,
    );
    _saveCandidate(source, record, record.copyWith(applied: true));
    await git.pruneSeals(record.id);
    if (_stillViewing(selected)) {
      _clearPreview();
      _notice = 'Candidate applied · ${record.id}';
    }
    unawaited(_refresh(source));
  }
}
