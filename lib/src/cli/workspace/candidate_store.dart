import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:harpy/src/cli/workspace/local_verification.dart';
import 'package:harpy/src/cli/workspace/workspace_settings.dart';
import 'package:path/path.dart' as path;

final _candidateId = RegExp(r'^[a-f0-9]{32}$');
final _gitObject = RegExp(r'^(?:[0-9a-f]{40}|[0-9a-f]{64})$');
const _maxLogLength = 33000;
const _retainChecks = Object();

/// A local candidate and the check results for its current sealed revision.
class CandidateRecord {
  /// Creates the record before any checks or application.
  CandidateRecord({
    required this.id,
    required this.commonDirectory,
    required this.base,
    this.branch,
    this.card,
    this.sealedCommit,
    this.sealedTree,
    List<LocalCheck>? checks,
    this.applied = false,
    this.isolatedChecks = false,
  }) : checks = checks == null
           ? null
           : List.unmodifiable([
               for (final check in checks)
                 (
                   command: check.command,
                   exitCode: check.exitCode,
                   output: check.output.length > _maxLogLength
                       ? check.output.substring(
                           check.output.length - _maxLogLength,
                         )
                       : check.output,
                 ),
             ]) {
    if (!_candidateId.hasMatch(id) ||
        !path.isAbsolute(commonDirectory) ||
        !_gitObject.hasMatch(base) ||
        (branch != null &&
            (!branch!.startsWith('refs/heads/') || branch!.length <= 11)) ||
        (card != null && card! <= 0) ||
        ((sealedCommit == null) != (sealedTree == null)) ||
        (sealedCommit != null &&
            (!_gitObject.hasMatch(sealedCommit!) ||
                !_gitObject.hasMatch(sealedTree!) ||
                sealedCommit!.length != base.length ||
                sealedTree!.length != base.length)) ||
        (sealedCommit == null && (checks != null || applied))) {
      throw const FormatException('Invalid candidate record.');
    }
  }

  /// Project-scoped identifier.
  final String id;

  /// Canonical Git common directory used to validate the checkout.
  final String commonDirectory;

  /// Commit from which the agent checkout was created.
  final String base;

  /// Full name of the destination branch, when the source was attached.
  final String? branch;

  /// Associated task board card, when the candidate began from a card.
  final int? card;

  /// Immutable candidate commit reviewed by the operator.
  final String? sealedCommit;

  /// Tree displayed when the candidate commit was sealed.
  final String? sealedTree;

  /// Results of completed local checks on the sealed commit.
  final List<LocalCheck>? checks;

  /// Whether the sealed commit reached its destination.
  final bool applied;

  /// Whether these results were produced by isolated candidate verification.
  final bool isolatedChecks;

  /// Updates the current evidence. A new seal clears previous results.
  CandidateRecord copyWith({
    String? sealedCommit,
    String? sealedTree,
    Object? checks = _retainChecks,
    bool? applied,
    bool? isolatedChecks,
  }) {
    final resealed = sealedCommit != null && sealedCommit != this.sealedCommit;
    return CandidateRecord(
      id: id,
      commonDirectory: commonDirectory,
      base: base,
      branch: branch,
      card: card,
      sealedCommit: sealedCommit ?? this.sealedCommit,
      sealedTree: sealedTree ?? this.sealedTree,
      checks: identical(checks, _retainChecks)
          ? (resealed ? null : this.checks)
          : checks as List<LocalCheck>?,
      applied: applied ?? (!resealed && this.applied),
      isolatedChecks:
          isolatedChecks ??
          (!resealed &&
              identical(checks, _retainChecks) &&
              this.isolatedChecks),
    );
  }

  /// Returns this draft with no active seal or check evidence.
  CandidateRecord withoutSeal() => CandidateRecord(
    id: id,
    commonDirectory: commonDirectory,
    base: base,
    branch: branch,
    card: card,
  );

  Map<String, Object?> _json() => {
    'commonDirectory': commonDirectory,
    'base': base,
    'branch': branch,
    'card': card,
    'sealedCommit': sealedCommit,
    'sealedTree': sealedTree,
    'checks': checks == null
        ? null
        : [
            for (final check in checks!)
              {
                'command': check.command,
                'exitCode': check.exitCode,
                'output': check.output,
              },
          ],
    'applied': applied,
    'isolatedChecks': isolatedChecks,
  };

  static CandidateRecord? _decode(String id, Object? data) {
    if (data case {
      'commonDirectory': final String commonDirectory,
      'base': final String base,
      'branch': final String? branch,
      'card': final int? card,
      'sealedCommit': final String? sealedCommit,
      'sealedTree': final String? sealedTree,
      'checks': final List<dynamic>? checks,
      'applied': final bool applied,
    }) {
      final results = <LocalCheck>[];
      for (final check in checks ?? const []) {
        if (check case {
          'command': final String command,
          'exitCode': final int exitCode,
          'output': final String output,
        }) {
          results.add((command: command, exitCode: exitCode, output: output));
        } else {
          return null;
        }
      }
      try {
        return CandidateRecord(
          id: id,
          commonDirectory: commonDirectory,
          base: base,
          branch: branch,
          card: card,
          sealedCommit: sealedCommit,
          sealedTree: sealedTree,
          checks: checks == null ? null : results,
          applied: applied,
          isolatedChecks: data['isolatedChecks'] == true,
        );
      } on FormatException {
        return null;
      }
    }
    return null;
  }
}

/// Stores candidates and persistent worktree paths for a canonical project.
class CandidateStore {
  /// Selects candidate state outside the project checkout.
  CandidateStore(String root, {String? stateDirectory})
    : _directory = _projectDirectory(root, stateDirectory);

  final String _directory;

  static String _projectDirectory(String root, String? stateDirectory) {
    final stateFile = workspaceStateFile('candidates', root).path;
    return path.absolute(
      path.join(
        stateDirectory ?? path.dirname(stateFile),
        path.basenameWithoutExtension(stateFile),
      ),
    );
  }

  File get _file => File(path.join(_directory, 'records.json'));

  /// Creates a random identifier for a candidate or verification checkout.
  String newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  /// Derives a candidate checkout path from its ID.
  String directoryFor(String id) => _pathFor('worktrees', id);

  /// Derives the path for a disposable validation checkout.
  String verificationDirectoryFor(String id) => _pathFor('verify', id);

  String _pathFor(String kind, String id) {
    if (!_candidateId.hasMatch(id)) {
      throw const FormatException('Invalid candidate identifier.');
    }
    return path.join(_directory, kind, id);
  }

  /// Loads records in creation order, omitting malformed entries.
  List<CandidateRecord> read() => [
    for (final entry in _readJson().entries)
      if (CandidateRecord._decode(entry.key, entry.value) case final record?)
        record,
  ];

  Map<String, Object?> _readJson() {
    final kind = FileSystemEntity.typeSync(_file.path, followLinks: false);
    if (kind == FileSystemEntityType.notFound) return {};
    if (kind != FileSystemEntityType.file) {
      throw const FormatException('Candidate state is unreadable.');
    }
    _restrictPermissions(_file);
    try {
      final data = jsonDecode(_file.readAsStringSync());
      if (data case {
        'version': 1,
        'candidates': final Map<String, dynamic> records,
      }) {
        return records;
      }
    } on FormatException {
      // Report unreadable state without reproducing its raw contents.
    }
    throw const FormatException('Candidate state is unreadable.');
  }

  /// Writes a record while retaining other candidates.
  void save(CandidateRecord record) {
    _update((records) {
      records[record.id] = record._json();
      return true;
    });
  }

  /// Replaces a record only if its persisted contents still match [expected].
  bool replace(CandidateRecord expected, CandidateRecord replacement) {
    if (expected.id != replacement.id) {
      throw const FormatException('Candidate identity changed.');
    }
    return _update((records) {
      final actual = CandidateRecord._decode(expected.id, records[expected.id]);
      if (actual == null ||
          jsonEncode(actual._json()) != jsonEncode(expected._json())) {
        return false;
      }
      records[replacement.id] = replacement._json();
      return true;
    });
  }

  /// Deletes a discarded record after its worktree and seals are removed.
  void remove(String id) => _update((records) => records.remove(id) != null);

  static void _restrictPermissions(File file) {
    if (Platform.isWindows || (file.statSync().mode & 0x1ff) == 0x180) return;
    final result = Process.runSync('/bin/chmod', ['600', file.path]);
    if (result.exitCode != 0) {
      throw const FormatException(
        'Could not restrict candidate state permissions.',
      );
    }
  }

  bool _update(bool Function(Map<String, Object?> records) change) {
    _file.parent.createSync(recursive: true);
    final lock = File(
      path.join(_directory, 'records.lock'),
    ).openSync(mode: FileMode.append);
    try {
      try {
        lock.lockSync();
      } on FileSystemException {
        throw const FormatException(
          'Candidate state is busy in another Harpy session.',
        );
      }
      final records = _readJson();
      if (!change(records)) return false;
      final pending = _file.parent.createTempSync('.records-');
      try {
        final staged = File(path.join(pending.path, 'records.json'))
          ..createSync(exclusive: true);
        _restrictPermissions(staged);
        staged
          ..writeAsStringSync(
            jsonEncode({'version': 1, 'candidates': records}),
            flush: true,
          )
          ..renameSync(_file.path);
      } finally {
        pending.deleteSync(recursive: true);
      }
      return true;
    } finally {
      lock.closeSync();
    }
  }

  /// Holds this candidate for one Harpy operation until the caller closes it.
  RandomAccessFile lock(String id) {
    final file = File('${_pathFor('locks', id)}.lock');
    file.parent.createSync(recursive: true);
    final handle = file.openSync(mode: FileMode.append);
    try {
      handle.lockSync();
      return handle;
    } on FileSystemException {
      handle.closeSync();
      throw const FormatException(
        'Candidate is busy in another Harpy session.',
      );
    }
  }
}
