import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Git operations for local candidate review and integration.
class CandidateGit {
  CandidateGit._(this.root, this.commonDirectory, this.base, this.branch);

  /// Canonical root of the source checkout.
  final String root;

  /// Canonical path to the repository's shared Git directory.
  final String commonDirectory;

  /// The source checkout's exact commit at discovery.
  final String base;

  /// The full branch ref, if the source has a branch checked out.
  final String? branch;

  static final _objectId = RegExp(r'^(?:[a-f0-9]{40}|[a-f0-9]{64})$');
  static final _candidateId = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}$');
  // POSIX record locks are process-scoped. Also serialize calls in this isolate.
  static final _applying = <String>{};
  static const _refPrefix = 'refs/harpy/candidates';

  /// Discovers a repository and captures the current checkout identity.
  static Future<CandidateGit> open(String directory) async {
    final fields = await _read(directory, [
      'rev-parse',
      '--path-format=absolute',
      '--show-toplevel',
      '--git-common-dir',
      'HEAD',
      '--symbolic-full-name',
      'HEAD',
    ], 'A committed Git checkout is required.');
    final lines = fields.split('\n');
    final base = lines[lines.length - 2];
    final ref = lines.last;
    _requireObject(base);
    // Fall back to individual path queries when a path contains a newline.
    final root = lines.length == 4
        ? await Directory(lines[0]).resolveSymbolicLinks()
        : await _gitPath(directory, ['rev-parse', '--show-toplevel']);
    final common = lines.length == 4
        ? await Directory(lines[1]).resolveSymbolicLinks()
        : await _gitPath(root, [
            'rev-parse',
            '--path-format=absolute',
            '--git-common-dir',
          ]);
    return CandidateGit._(root, common, base, ref == 'HEAD' ? null : ref);
  }

  /// Checks that a verification worktree remains at the sealed revision.
  Future<void> validateRevision(String directory, String commit) async {
    _requireObject(commit);
    await validateWorktree(directory);
    final head = await _read(directory, [
      'rev-parse',
      '--verify',
      'HEAD^{commit}',
    ], 'Could not read the verification revision.');
    final changes = await _read(directory, [
      'status',
      '--porcelain=v1',
      '--untracked-files=no',
      '--ignore-submodules=none',
    ], 'Could not check the verification checkout.');
    if (head != commit || changes.isNotEmpty) {
      throw const FormatException(
        'The verification checkout changed during checks.',
      );
    }
  }

  /// Creates a detached checkout at the exact Git object ID.
  Future<void> createWorktree(String directory, String revision) async {
    _requireObject(revision);
    await _read(root, [
      'worktree',
      'add',
      '--detach',
      '--',
      path.absolute(directory),
      revision,
    ], 'Could not create a detached worktree.');
  }

  /// Ensures the directory is an existing linked worktree of this repository.
  Future<void> validateWorktree(String directory) async {
    final actual = await Directory(directory).resolveSymbolicLinks();
    final parent = await Directory(
      path.dirname(directory),
    ).resolveSymbolicLinks();
    if (actual != path.join(parent, path.basename(directory))) {
      throw const FormatException('The candidate worktree path changed.');
    }
    final top = await _gitPath(actual, ['rev-parse', '--show-toplevel']);
    final common = await _gitPath(actual, [
      'rev-parse',
      '--path-format=absolute',
      '--git-common-dir',
    ]);
    final gitDirectory = await _gitPath(actual, [
      'rev-parse',
      '--absolute-git-dir',
    ]);
    if (actual != top ||
        common != commonDirectory ||
        !path.isWithin(path.join(commonDirectory, 'worktrees'), gitDirectory)) {
      throw const FormatException(
        'The candidate worktree belongs to another checkout.',
      );
    }
    final registration = _line(
      await File(path.join(gitDirectory, 'gitdir')).readAsString(),
    );
    final linked = path.normalize(path.join(gitDirectory, registration));
    if (await File(linked).resolveSymbolicLinks() !=
        path.join(actual, '.git')) {
      throw const FormatException(
        'The candidate worktree registration changed.',
      );
    }
    final list = await _read(root, [
      'worktree',
      'list',
      '--porcelain',
      '-z',
    ], 'Could not read the linked worktrees.');
    if (!list.split('\x00').contains('worktree $actual')) {
      throw const FormatException(
        'The candidate worktree is no longer registered.',
      );
    }
  }

  /// Captures the candidate's current files through a private temporary index.
  Future<String> candidateTree(String directory, String base) async {
    _requireObject(base);
    await validateWorktree(directory);
    final scratch = await Directory.systemTemp.createTemp(
      'harpy-candidate-index-',
    );
    try {
      final index = path.join(scratch.path, 'index');
      final existing = await _read(directory, [
        'rev-parse',
        '--path-format=absolute',
        '--git-path',
        'index',
      ], 'Could not locate the candidate index.');
      final env = {'GIT_INDEX_FILE': index};
      if (File(existing).existsSync()) {
        await File(existing).copy(index);
      } else {
        await _read(
          directory,
          ['read-tree', base],
          'Could not initialize the candidate index.',
          environment: env,
        );
      }
      await _read(
        directory,
        ['add', '--all', '--', '.'],
        'Could not capture candidate files.',
        environment: env,
      );
      final tree = await _read(
        directory,
        ['write-tree'],
        'Could not record the candidate tree.',
        environment: env,
      );
      final modes = await _boundedDiff([
        '--raw',
        '--no-renames',
        '-z',
        base,
        tree,
        '--',
      ]);
      for (var index = 0; index < modes.length; index += 2) {
        final header = modes[index].split(' ');
        if (header.first == ':160000' ||
            header.elementAtOrNull(1) == '160000') {
          throw const FormatException('Review submodule changes separately.');
        }
      }
      return tree;
    } finally {
      await scratch.delete(recursive: true);
    }
  }

  /// Returns a bounded patch between the reviewed base and candidate tree.
  Future<String> diff(String base, String tree) async {
    _requireObject(base);
    _requireObject(tree);
    return (await _diffText([
      '--no-renames',
      '--full-index',
      '--patch',
      base,
      tree,
      '--',
    ])).trimRight();
  }

  Future<List<String>> _boundedDiff(List<String> args) async =>
      (await _diffText(args)).split('\x00');

  Future<String> _diffText(List<String> args) async {
    final process = await Process.start(
      'git',
      _arguments(['diff', '--no-ext-diff', '--no-textconv', ...args]),
      workingDirectory: root,
      environment: _environment(const {}),
      includeParentEnvironment: false,
    );
    // Always drain both pipes so a failed command cannot block waiting on IO.
    final errors = process.stderr.drain<void>();
    final bytes = <int>[];
    var full = false;
    await for (final chunk in process.stdout) {
      if (full) continue;
      if (bytes.length + chunk.length > 512 * 1024) {
        full = true;
        process.kill();
      } else {
        bytes.addAll(chunk);
      }
    }
    await errors;
    final status = await process.exitCode;
    if (full) {
      throw const FormatException(
        'The candidate diff exceeds 512 KiB. Review smaller changes.',
      );
    }
    if (status != 0) {
      throw const FormatException('Could not read the candidate diff.');
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Seals a reviewed tree as a one-parent commit and keeps it reachable.
  Future<String> seal(String id, String base, String tree) async {
    if (!_candidateId.hasMatch(id)) {
      throw const FormatException('Invalid candidate ID.');
    }
    _requireObject(base);
    _requireObject(tree);
    final original = await _read(root, [
      'rev-parse',
      '$base^{tree}',
    ], 'Could not identify the candidate base tree.');
    if (original == tree) {
      throw const FormatException('The candidate has no changes.');
    }
    final commit = await _read(root, [
      'commit-tree',
      tree,
      '-p',
      base,
      '-m',
      'Harpy candidate $id',
    ], 'Could not seal the candidate. Configure your Git author identity.');
    await _read(root, [
      'update-ref',
      '$_refPrefix/$id/$commit',
      commit,
    ], 'Could not retain the sealed candidate.');
    return commit;
  }

  /// Drops obsolete candidate seals, optionally retaining the current commit.
  Future<void> pruneSeals(String id, {String? keep}) async {
    if (!_candidateId.hasMatch(id)) {
      throw const FormatException('Invalid candidate ID.');
    }
    final prefix = '$_refPrefix/$id/';
    final refs = await _read(root, [
      'for-each-ref',
      '--format=%(refname) %(objectname)',
      prefix,
    ], 'Could not list the candidate seals.');
    for (final line in refs.split('\n')) {
      final fields = line.split(' ');
      if (fields.length != 2 ||
          !fields[0].startsWith(prefix) ||
          fields[0] == '$prefix$keep') {
        continue;
      }
      await _read(root, [
        'update-ref',
        '-d',
        fields[0],
        fields[1],
      ], 'Could not remove a candidate seal. Retry the candidate action.');
    }
  }

  /// Confirms the specified candidate still owns this seal.
  Future<void> requireSeal(String id, String commit) async {
    if (!_candidateId.hasMatch(id)) {
      throw const FormatException('Invalid candidate ID.');
    }
    _requireObject(commit);
    const failure = 'The commit does not match the candidate seal.';
    final seal = await _read(root, [
      'rev-parse',
      '--verify',
      '$_refPrefix/$id/$commit',
    ], failure);
    if (seal != commit) throw const FormatException(failure);
  }

  /// Advances a clean matching checkout to the sealed and reviewed commit.
  Future<void> apply({
    required String id,
    required String branch,
    required String base,
    required String commit,
  }) async {
    if (!_candidateId.hasMatch(id)) {
      throw const FormatException('Invalid candidate ID.');
    }
    if (!branch.startsWith('refs/heads/')) {
      throw const FormatException('Select a destination branch.');
    }
    _requireObject(base);
    _requireObject(commit);
    if (!_applying.add(commonDirectory)) {
      throw const FormatException('Another candidate apply is in progress.');
    }
    RandomAccessFile? lock;
    try {
      lock = await File(
        path.join(commonDirectory, 'harpy-apply.lock'),
      ).open(mode: FileMode.append);
      try {
        await lock.lock();
      } on FileSystemException {
        throw const FormatException('Another candidate apply is in progress.');
      }
      final current = await _destination(branch);
      final parents = await _read(root, [
        'rev-list',
        '--parents',
        '-n',
        '1',
        commit,
      ], 'Could not validate the sealed candidate commit.');
      // Git may have advanced the branch before Harpy recorded completion.
      if (current.base == commit && parents == '$commit $base') return;
      await requireSeal(id, commit);
      if (parents != '$commit $base') {
        throw const FormatException(
          'The commit does not match the candidate seal.',
        );
      }
      if (current.base != base) {
        throw const FormatException(
          'The destination moved since the candidate was created.',
        );
      }
      await _requireClean();
      if ((await _destination(branch)).base != base) {
        throw const FormatException(
          'The destination moved since the candidate was created.',
        );
      }
      await _read(root, [
        'merge',
        '--ff-only',
        '--no-edit',
        '--no-autostash',
        '--no-overwrite-ignore',
        '--',
        commit,
      ], 'Could not fast-forward the destination. Review its Git status.');
      if ((await _destination(branch)).base != commit) {
        throw const FormatException(
          'The destination changed during application. Review its Git status.',
        );
      }
    } finally {
      try {
        await lock?.close();
      } finally {
        _applying.remove(commonDirectory);
      }
    }
  }

  Future<CandidateGit> _destination(String branch) async {
    final current = await CandidateGit.open(root);
    if (current.root != root ||
        current.branch != branch ||
        current.commonDirectory != commonDirectory) {
      throw const FormatException('The destination branch changed.');
    }
    return current;
  }

  Future<void> _requireClean() async {
    final changes = await _read(root, [
      'status',
      '--porcelain=v1',
      '--untracked-files=all',
      '--ignore-submodules=none',
    ], 'Could not check the destination status.');
    if (changes.isNotEmpty) {
      throw const FormatException('The destination has uncommitted changes.');
    }
    for (final marker in [
      'MERGE_HEAD',
      'CHERRY_PICK_HEAD',
      'REVERT_HEAD',
      'rebase-apply',
      'rebase-merge',
      'sequencer',
    ]) {
      final location = await _read(root, [
        'rev-parse',
        '--path-format=absolute',
        '--git-path',
        marker,
      ], 'Could not check the destination Git operation.');
      if (FileSystemEntity.typeSync(location) !=
          FileSystemEntityType.notFound) {
        throw const FormatException(
          'Finish the destination Git operation first.',
        );
      }
    }
  }

  /// Removes a disposable verification checkout created by this caller.
  Future<void> removeVerificationWorktree(String directory) =>
      _removeWorktree(directory);

  /// Removes a draft after explicit discard confirmation.
  Future<void> removeCandidateWorktree(String directory) =>
      _removeWorktree(directory);

  Future<void> _removeWorktree(String directory) async {
    await validateWorktree(directory);
    await _read(root, [
      'worktree',
      'remove',
      '--force',
      '--',
      directory,
    ], 'Could not remove the candidate worktree.');
  }

  static void _requireObject(String value) {
    if (!_objectId.hasMatch(value)) {
      throw const FormatException('Invalid Git object ID.');
    }
  }

  static Future<String> _gitPath(
    String directory,
    List<String> arguments,
  ) async {
    final value = await _read(
      directory,
      arguments,
      'A Git worktree is required.',
    );
    return Directory(value).resolveSymbolicLinks();
  }

  static String _line(String value) => value.endsWith('\r\n')
      ? value.substring(0, value.length - 2)
      : value.endsWith('\n')
      ? value.substring(0, value.length - 1)
      : value;

  static Future<String> _read(
    String directory,
    List<String> args,
    String failure, {
    Map<String, String> environment = const {},
  }) async {
    final result = await _run(directory, args, environment: environment);
    if (result.exitCode != 0) throw FormatException(failure);
    return _line(result.stdout as String);
  }

  static Future<ProcessResult> _run(
    String directory,
    List<String> args, {
    Map<String, String> environment = const {},
  }) => Process.run(
    'git',
    _arguments(args),
    workingDirectory: directory,
    includeParentEnvironment: false,
    environment: _environment(environment),
  );

  static List<String> _arguments(List<String> args) => [
    '--no-replace-objects',
    '-c',
    'core.hooksPath=${Platform.isWindows ? 'NUL' : '/dev/null'}',
    '-c',
    'core.fsmonitor=false',
    '-c',
    'core.splitIndex=false',
    '-c',
    'submodule.recurse=false',
    '-c',
    'commit.gpgSign=false',
    '-c',
    'merge.verifySignatures=false',
    ...args,
  ];

  static Map<String, String> _environment(Map<String, String> extra) => {
    for (final entry in Platform.environment.entries)
      if (!entry.key.toUpperCase().startsWith('GIT_')) entry.key: entry.value,
    ...extra,
  };
}
