import 'dart:io';

import 'package:harpy/src/cli/skill_manifest.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

void main() {
  test('applies a managed copy after preview and preserves local edits', () {
    final workspace = Directory.systemTemp.createTempSync('harpy-skill-test-');
    addTearDown(() => workspace.deleteSync(recursive: true));
    const name = 'checks';
    final missing = inspectBundledSkill(workspace.path, name, '1.0.0')!;
    expect(missing['status'], 'missing');
    applyBundledSkill(workspace.path, name, '1.0.0', expectedCopy: 'missing');
    final copy = inspectBundledSkill(workspace.path, name, '1.0.1')!;
    expect(copy['status'], 'incompatible');
    applyBundledSkill(
      workspace.path,
      name,
      '1.0.1',
      expectedCopy: copy['expectedCopy']! as String,
    );
    final current = inspectBundledSkill(workspace.path, name, '1.0.1')!;
    expect(current['status'], 'current');

    final file = File(path.join(workspace.path, current['path']! as String));
    const change = '\nCustom workspace instruction\n';
    file.writeAsStringSync(change, mode: FileMode.append);
    expect(
      inspectBundledSkill(workspace.path, name, '1.0.1')!['status'],
      'modified',
    );
    expect(
      () => applyBundledSkill(
        workspace.path,
        name,
        '1.0.1',
        expectedCopy: current['expectedCopy']! as String,
      ),
      throwsFormatException,
    );
    expect(file.readAsStringSync(), endsWith(change));
  });
}
