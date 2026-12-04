import 'dart:io';

import 'package:harpy/src/cli/workspace/candidate_git.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  late Directory fixture;
  late String root;
  late String candidate;
  late CandidateGit git;

  Future<String> run(String directory, List<String> args) async {
    final result = await Process.run('git', args, workingDirectory: directory);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trimRight();
  }

  setUp(() async {
    fixture = await Directory.systemTemp.createTemp(
      'harpy-candidate-git-test-',
    );
    root = await Directory(
      path.join(fixture.path, 'source'),
    ).create().then((directory) => directory.resolveSymbolicLinks());
    candidate = path.join(path.dirname(root), 'candidate draft');
    await run(root, ['init', '--initial-branch=pilot']);
    await run(root, ['config', 'user.name', 'Candidate Fixture']);
    await run(root, ['config', 'user.email', 'candidate@example.invalid']);
    await run(root, ['config', 'commit.gpgSign', 'false']);
    await File(
      path.join(root, '.gitignore'),
    ).writeAsString('ignored.txt\nstaged.txt\n');
    await File(path.join(root, 'tracked.txt')).writeAsString('base\n');
    await run(root, ['add', '.']);
    await run(root, ['commit', '-m', 'Base']);
    git = await CandidateGit.open(root);
    await git.createWorktree(candidate, git.base);
  });

  tearDown(() => fixture.delete(recursive: true));

  test(
    'rejects an alias for another candidate checkout',
    () async {
      final alias = path.join(path.dirname(root), 'different candidate');
      await Link(alias).create(candidate);
      await expectLater(git.validateWorktree(alias), throwsFormatException);
      await git.validateWorktree(candidate);
    },
    skip: Platform.isWindows
        ? 'Symbolic links require Windows privileges.'
        : false,
  );

  test(
    'snapshots new files and working bytes without changing the index',
    () async {
      final tracked = File(path.join(candidate, 'tracked.txt'));
      await tracked.writeAsString('staged version\n');
      await run(candidate, ['add', 'tracked.txt']);
      await tracked.writeAsString('working version\n');
      await File(path.join(candidate, 'new.txt')).writeAsString('new file\n');
      await File(
        path.join(candidate, 'ignored.txt'),
      ).writeAsString('ignored\n');
      await File(
        path.join(candidate, 'staged.txt'),
      ).writeAsString('approved ignored file\n');
      await run(candidate, ['add', '-f', 'staged.txt']);
      final indexBefore = await run(candidate, ['ls-files', '--stage']);

      final tree = await git.candidateTree(candidate, git.base);
      final preview = await git.diff(git.base, tree);
      expect(preview, contains('+working version'));
      expect(preview, contains('+new file'));
      expect(preview, contains('+approved ignored file'));
      expect(preview, isNot(contains('ignored.txt')));
      expect(await run(candidate, ['ls-files', '--stage']), indexBefore);

      final commit = await git.seal('candidate-1', git.base, tree);
      expect(await run(root, ['rev-parse', '$commit^']), git.base);
      expect(await run(root, ['rev-parse', '$commit^{tree}']), tree);
      expect(
        await run(root, [
          'rev-parse',
          'refs/harpy/candidates/candidate-1/$commit',
        ]),
        commit,
      );

      final checkout = path.join(path.dirname(root), 'verification');
      await git.createWorktree(checkout, commit);
      await File(
        path.join(checkout, 'generated.txt'),
      ).writeAsString('generated');
      await git.validateRevision(checkout, commit);
      await File(
        path.join(checkout, 'tracked.txt'),
      ).writeAsString('unexpected edit');
      await expectLater(
        git.validateRevision(checkout, commit),
        throwsFormatException,
      );
      await git.removeVerificationWorktree(checkout);
      expect(Directory(checkout).existsSync(), isFalse);
      expect(Directory(candidate).existsSync(), isTrue);
    },
  );

  test(
    'applies exactly the sealed commit after a clean destination check',
    () async {
      await File(
        path.join(candidate, 'tracked.txt'),
      ).writeAsString('candidate\n');
      final tree = await git.candidateTree(candidate, git.base);
      final commit = await git.seal('candidate-2', git.base, tree);
      Future<void> apply() => git.apply(
        id: 'candidate-2',
        branch: git.branch!,
        base: git.base,
        commit: commit,
      );

      final draft = await File(
        path.join(root, 'draft.txt'),
      ).writeAsString('keep me');
      await expectLater(apply(), throwsFormatException);
      expect(await run(root, ['rev-parse', 'HEAD']), git.base);
      expect(await draft.readAsString(), 'keep me');

      await draft.delete();
      await apply();
      await apply(); // The first application may have finished before recording it.
      expect(await run(root, ['rev-parse', 'HEAD']), commit);
      expect(await run(root, ['status', '--porcelain']), isEmpty);

      await run(root, ['commit', '--allow-empty', '-m', 'Later work']);
      final later = await run(root, ['rev-parse', 'HEAD']);
      await expectLater(apply(), throwsFormatException);
      expect(await run(root, ['rev-parse', 'HEAD']), later);
    },
  );
}
