part of 'harpy_spec.dart';

/// Usage for the offline task manifest migration command.
const specMigrationUsage =
    'harpy spec migrate <manifest> --to 2 [--ref REF] [--expect PREVIEW_SHA256]';

final _previewDigest = RegExp(r'^[a-f0-9]{64}$');

/// Previews a committed v1 manifest migration and optionally applies it by hash.
Future<int> runSpecMigrationCommand(
  List<String> arguments, {
  required String root,
}) async {
  if (arguments.length < 3 ||
      arguments.length.isEven ||
      arguments[1] != '--to' ||
      int.tryParse(arguments[2]) == null) {
    stderr.writeln('Usage: $specMigrationUsage');
    return 64;
  }
  final from = arguments.first;
  final target = int.parse(arguments[2]);
  String? ref;
  String? expect;
  for (var index = 3; index < arguments.length; index += 2) {
    final option = arguments[index];
    final value = arguments[index + 1];
    if (option == '--ref' && ref == null) {
      ref = value;
    } else if (option == '--expect' &&
        expect == null &&
        _previewDigest.hasMatch(value)) {
      expect = value;
    } else {
      stderr.writeln('Usage: $specMigrationUsage');
      return 64;
    }
  }
  try {
    final project = await workspaceRoot(root);
    final result = await migrateHarpySpec(
      root: project,
      manifestPath: from,
      revision: ref ?? 'HEAD',
      targetVersion: target,
      expectedPreview: expect,
    );
    stdout.writeln(jsonEncode(result));
    return 0;
  } on HarpySpecException catch (error) {
    stdout.writeln(
      jsonEncode({
        'version': 1,
        'error': {'code': error.code, 'subject': error.subject},
      }),
    );
    return 1;
  }
}

/// Migrates a reviewed manifest, applying only after an exact preview match.
///
/// Validation resolves both formats against the same committed registry and
/// OpenSpec files. The working copy may change only from its exact source bytes.
/// The resulting manifest must be reviewed and committed as a new baseline.
Future<Map<String, Object?>> migrateHarpySpec({
  required String root,
  required String manifestPath,
  String revision = 'HEAD',
  int targetVersion = 2,
  String? expectedPreview,
}) async {
  if (targetVersion != 2) {
    throw HarpySpecException('unsupported_migration_target', '$targetVersion');
  }
  final previous = await _resolveHarpySpec(root, manifestPath, revision);
  if (previous.plan['manifestVersion'] != 1) {
    throw HarpySpecException('migration_unavailable', manifestPath);
  }
  final base = previous.plan['revision']! as String;
  final change = previous.manifest['change']! as String;
  final scenarios = (previous.manifest['acceptance']! as List<Object?>)
      .cast<Map<String, Object?>>();
  final next = {
    'version': 2,
    'change': change,
    'relatedChanges': <String>[],
    'policy': previous.manifest['policy'],
    'acceptance': [
      for (final scenario in scenarios) {...scenario, 'change': change},
    ],
  };
  final replacement = '${const JsonEncoder.withIndent('  ').convert(next)}\n';
  final validated = await _resolveHarpySpec(
    root,
    manifestPath,
    base,
    replacement: replacement,
  );
  final sourceHash = _manifestDigest(previous, manifestPath);
  final targetHash = _manifestDigest(validated, manifestPath);
  final result = {
    'version': 1,
    'manifest': manifestPath,
    'revision': base,
    'fromManifestVersion': 1,
    'toManifestVersion': 2,
    'sourceSha256': sourceHash,
    'targetSha256': targetHash,
    'requiresNewBaseline': true,
    'diff': [
      {'op': 'replace', 'path': '/version', 'value': 2},
      {'op': 'add', 'path': '/relatedChanges', 'value': <String>[]},
      for (final (index, _) in scenarios.indexed)
        {'op': 'add', 'path': '/acceptance/$index/change', 'value': change},
    ],
    'proposedManifest': next,
  };
  final preview = sha256.convert(utf8.encode(jsonEncode(result))).toString();
  if (expectedPreview != null) {
    if (expectedPreview != preview) {
      throw HarpySpecException('migration_preview_changed', manifestPath);
    }
    _applySpecMigration(root, manifestPath, sourceHash, replacement);
  }
  return {
    ...result,
    'previewSha256': preview,
    'applied': expectedPreview != null,
  };
}

String _manifestDigest(_ResolvedSpec spec, String manifest) =>
    (spec.plan['documents']! as Map<String, String>)[manifest]!;

void _applySpecMigration(
  String root,
  String relative,
  String expected,
  String replacement,
) {
  final project = Directory(root).resolveSymbolicLinksSync();
  final target = File(path.joinAll([project, ...relative.split('/')]));
  bool unchanged() {
    if (FileSystemEntity.typeSync(target.path, followLinks: false) !=
            FileSystemEntityType.file ||
        target.resolveSymbolicLinksSync() != target.path) {
      return false;
    }
    final handle = target.openSync();
    try {
      final bytes = handle.readSync(_maxDocumentBytes + 1);
      return bytes.length <= _maxDocumentBytes &&
          sha256.convert(bytes).toString() == expected;
    } finally {
      handle.closeSync();
    }
  }

  try {
    if (!unchanged()) throw HarpySpecException('manifest_changed', relative);
    final staged = target.parent.createTempSync('.harpy-spec-migration-');
    try {
      final next = File(path.join(staged.path, 'manifest.json'))
        ..writeAsStringSync(replacement, flush: true);
      if (!unchanged()) throw HarpySpecException('manifest_changed', relative);
      next.renameSync(target.path);
    } finally {
      staged.deleteSync(recursive: true);
    }
  } on FileSystemException {
    throw HarpySpecException('manifest_write_failed', relative);
  }
}
