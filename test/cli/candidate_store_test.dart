import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/workspace/candidate_store.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  late Directory temporary;
  late String state;
  late String project;
  late CandidateStore store;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('harpy-candidate-store-');
    state = path.join(temporary.path, 'state');
    project = path.join(temporary.path, 'project');
    store = CandidateStore(project, stateDirectory: state);
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  CandidateRecord candidate() => CandidateRecord(
    id: store.newId(),
    commonDirectory: path.join(project, '.git'),
    base: 'a' * 40,
    branch: 'refs/heads/main',
    card: 3,
  );

  test('reopens project candidates and their check results', () {
    final first = candidate();
    final second = candidate().copyWith(
      sealedCommit: 'b' * 40,
      sealedTree: 'c' * 40,
      checks: [(command: 'dart test', exitCode: 0, output: 'passed')],
      isolatedChecks: true,
    );
    store
      ..save(first)
      ..save(second);

    final reopened = CandidateStore(project, stateDirectory: state);
    final candidates = reopened.read();
    expect(candidates.map((entry) => entry.id), [first.id, second.id]);
    expect(candidates.last.commonDirectory, second.commonDirectory);
    expect(candidates.last.base, second.base);
    expect(candidates.last.branch, 'refs/heads/main');
    expect(candidates.last.card, 3);
    expect(candidates.last.checks?.single.output, 'passed');
    expect(candidates.last.isolatedChecks, isTrue);
    expect(reopened.directoryFor(second.id), store.directoryFor(second.id));
    expect(
      CandidateStore('$project-other', stateDirectory: state).read(),
      isEmpty,
    );
  });

  test('rejects stale evidence updates and clears results on a new seal', () {
    final first = candidate();
    store.save(first);
    final verified = first.copyWith(
      sealedCommit: 'b' * 40,
      sealedTree: 'c' * 40,
      checks: [(command: 'dart test', exitCode: 0, output: 'passed')],
      isolatedChecks: true,
    );
    expect(store.replace(first, verified), isTrue);
    expect(store.replace(first, first), isFalse);

    final resealed = verified.copyWith(
      sealedCommit: 'd' * 40,
      sealedTree: 'e' * 40,
    );
    expect(store.replace(verified, resealed), isTrue);
    expect(store.read().single.sealedCommit, resealed.sealedCommit);
    expect(store.read().single.checks, isNull);
    expect(store.read().single.isolatedChecks, isFalse);
    expect(verified.copyWith(checks: null).checks, isNull);
  });

  test('omits one malformed record without losing later records', () {
    final first = candidate();
    final second = candidate();
    store
      ..save(first)
      ..save(second);

    final projectState = Directory(
      state,
    ).listSync().whereType<Directory>().single;
    final file = File(path.join(projectState.path, 'records.json'));
    final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    final entries = data['candidates'] as Map<String, dynamic>;
    entries[first.id] = {'base': 'invalid'};
    file.writeAsStringSync(jsonEncode(data));

    expect(store.read().single.id, second.id);
    final third = candidate();
    store.save(third);
    expect(store.read().map((entry) => entry.id), [second.id, third.id]);
  });

  test(
    'restricts legacy record permissions and requires new check evidence',
    () {
      final record = candidate();
      store.save(record);
      final file = File(
        path.join(
          path.dirname(path.dirname(store.directoryFor(record.id))),
          'records.json',
        ),
      );
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final records = data['candidates'] as Map<String, dynamic>;
      (records[record.id] as Map<String, dynamic>).remove('isolatedChecks');
      file.writeAsStringSync(jsonEncode(data));
      expect(Process.runSync('/bin/chmod', ['644', file.path]).exitCode, 0);
      expect(store.read().single.isolatedChecks, isFalse);
      expect(file.statSync().mode & 0x1ff, 0x180);
    },
    skip: Platform.isWindows,
  );

  test('keeps candidate, verifier, and lock paths within project state', () {
    final id = store.newId();
    expect(path.isWithin(state, store.directoryFor(id)), isTrue);
    expect(path.isWithin(state, store.verificationDirectoryFor(id)), isTrue);
    expect(store.directoryFor(id), isNot(store.verificationDirectoryFor(id)));
    expect(() => store.directoryFor('../elsewhere'), throwsFormatException);
    expect(() => store.lock('../elsewhere'), throwsFormatException);
  });
}
