part of 'resource_command.dart';

const _maxEvolutionFileBytes = 128 * 1024;
final _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');

String _receiptPath(_ResourceDefinition definition) =>
    'lib/resources/${definition.name}/.harpy-resource.json';

String _hashResourceText(String text) =>
    sha256.convert(utf8.encode(text)).toString();

Map<String, String> _resourceRecipe(
  _ResourceDefinition definition,
  int version,
) {
  final files = _resourceTemplates(definition);
  if (version == 2) {
    final view = 'lib/resources/${definition.name}/view.dart';
    files[view] = files[view]!.replaceFirst(
      '<table><thead><tr>',
      '<table><caption>${definition.name}</caption><thead><tr>',
    );
  }
  return files;
}

String _generationReceipt(
  _ResourceDefinition definition,
  int version,
  Map<String, String> files,
) {
  final declared = jsonEncode({
    'name': definition.name,
    'fields': definition.fields,
  });
  return '${const JsonEncoder.withIndent('  ').convert({
    'version': 1,
    'declarationSha256': _hashResourceText(declared),
    'recipe': 'tenant-scoped-resource',
    'recipeVersion': version,
    'files': {for (final file in files.entries) file.key: _hashResourceText(file.value)},
  })}\n';
}

Map<String, String> _generatedResource(
  _ResourceDefinition definition,
  int version,
) {
  final files = _resourceRecipe(definition, version);
  final receipt = _generationReceipt(definition, version, files);
  return {...files, _receiptPath(definition): receipt};
}

typedef _Snapshot = ({_PathState state, String? text});

_Snapshot _snapshot(
  String root,
  String relative, {
  int maximumBytes = _maxEvolutionFileBytes,
}) {
  final state = _targetState(root, relative);
  if (state != _PathState.file) return (state: state, text: null);
  final file = File(path.join(root, relative)).openSync();
  try {
    final bytes = file.readSync(maximumBytes + 1);
    if (bytes.length <= maximumBytes) {
      return (state: state, text: utf8.decode(bytes));
    }
  } on FormatException {
    // Binary and invalid UTF-8 files require manual review.
  } finally {
    file.closeSync();
  }
  return (state: _PathState.blocked, text: null);
}

typedef _EvolutionChange = ({
  String relative,
  _Snapshot current,
  String? output,
  String action,
});

typedef _EvolutionOptions = ({
  int target,
  bool adoptionApply,
  String? expected,
  String? resolution,
});

_EvolutionOptions? _evolutionOptions(
  List<String> arguments, {
  required bool adopting,
}) {
  if (arguments.length < 4 || arguments[2] != '--recipe') return null;
  final target = int.tryParse(arguments[3]);
  if (target == null) return null;
  final remaining = arguments.sublist(4);
  if (adopting) {
    if (remaining.isNotEmpty &&
        (remaining.length != 1 || remaining[0] != '--apply')) {
      return null;
    }
    return (
      target: target,
      adoptionApply: remaining.isNotEmpty,
      expected: null,
      resolution: null,
    );
  }

  String? expected;
  String? resolution;
  if (remaining.length.isOdd) return null;
  for (var index = 0; index < remaining.length; index += 2) {
    final option = remaining[index];
    final value = remaining[index + 1];
    if (option == '--expect' &&
        expected == null &&
        (_sha256Pattern.hasMatch(value) || path.extension(value) == '.json')) {
      expected = value;
    } else if (option == '--resolution' && resolution == null) {
      resolution = value;
    } else {
      return null;
    }
  }
  return (
    target: target,
    adoptionApply: false,
    expected: expected,
    resolution: resolution,
  );
}

int _evolveResource(List<String> arguments, String root) {
  final adopting = arguments.first == 'adopt';
  final options = _evolutionOptions(arguments, adopting: adopting);
  if (options == null) {
    stderr.writeln(
      'Usage: harpy resource adopt DECLARATION --recipe VERSION [--apply]\n'
      '       harpy resource upgrade DECLARATION --recipe VERSION '
      '[--resolution FILE] [--expect PREVIEW_JSON_OR_SHA256]',
    );
    return 64;
  }
  final (:target, :adoptionApply, :expected, :resolution) = options;
  try {
    if (target != 1 && target != 2) {
      throw const FormatException('Unsupported resource recipe version.');
    }
    final project = Directory(root).resolveSymbolicLinksSync();
    if (_targetState(project, 'pubspec.yaml') != _PathState.file) {
      throw const FormatException(
        'Run resource generation from a Dart project root.',
      );
    }
    final definition = _definition(project, arguments[1]);
    final pathToReceipt = _receiptPath(definition);
    final receipt = _snapshot(project, pathToReceipt);
    final generated = _resourceRecipe(definition, target);
    final newReceipt = _generationReceipt(definition, target, generated);
    final original = adopting ? null : _recordedRecipe(definition, receipt);
    if (original != null && original > target) {
      throw const FormatException(
        'Resource recipe downgrades require manual review.',
      );
    }

    final base = original == null
        ? generated
        : _resourceRecipe(definition, original);
    final proposed = [
      for (final file in generated.entries)
        _classifyChange(
          project,
          file.key,
          base[file.key],
          file.value,
          adopting: adopting,
        ),
      (
        relative: pathToReceipt,
        current: receipt,
        output: newReceipt,
        action: switch (receipt) {
          (state: _PathState.missing, text: null) when adopting => 'create',
          (state: _PathState.file, text: final text) when text == newReceipt =>
            'unchanged',
          (state: _PathState.file, text: _) when !adopting => 'update',
          _ => 'conflict',
        },
      ),
    ];
    final changes = resolution == null
        ? proposed
        : _resolveConflicts(project, proposed, resolution);
    final report = [
      for (final change in changes)
        {
          'path': change.relative,
          'action': change.action,
          'expectedSha256': switch (change.current.text) {
            final String input => _hashResourceText(input),
            null => null,
          },
          'sha256': switch (change.output) {
            final String output => _hashResourceText(output),
            null => null,
          },
          if (_writes(change.action)) ...{
            'before': change.current.text,
            'after': change.output,
          },
        },
    ];
    final previewHash = _previewDigest(
      arguments.first,
      original,
      target,
      report,
    );
    final conflicts = changes.any((change) => change.action == 'conflict');
    final previous = expected != null && !_sha256Pattern.hasMatch(expected)
        ? _readPreview(project, expected)
        : null;
    final stale =
        expected != null && previewHash != (previous?.digest ?? expected);
    final applied = !conflicts && !stale && (adoptionApply || expected != null);
    if (applied) _applyEvolution(project, changes);
    stdout.writeln(
      jsonEncode({
        'version': 1,
        'resource': definition.name,
        'fromRecipe': original,
        'toRecipe': target,
        'applied': applied,
        'previewSha256': previewHash,
        if (stale) 'error': 'resource_preview_changed',
        if (stale && previous != null)
          'changedPaths': [
            for (final file in report)
              if (previous.hashes[file['path']] != file['expectedSha256'])
                file['path'],
          ],
        'files': report,
        'migrations': [
          for (final change in changes)
            if (change.relative.endsWith('/migration.dart') &&
                _writes(change.action))
              change.relative,
        ],
      }),
    );
    return conflicts || stale ? 1 : 0;
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    return 1;
  } on FileSystemException {
    stderr.writeln('Unable to read or write the resource files.');
    return 1;
  } on ProcessException {
    stderr.writeln('Git is required to merge changed resource templates.');
    return 1;
  }
}

String _previewDigest(
  String operation,
  Object? before,
  Object? after,
  Object? files,
) => _hashResourceText(
  jsonEncode({
    'operation': operation,
    'fromRecipe': before,
    'toRecipe': after,
    'files': files,
  }),
);

({String digest, Map<String, Object?> hashes}) _readPreview(
  String root,
  String input,
) {
  final preview = _readProjectJson(
    root,
    input,
    maximumBytes: 4 * _maxEvolutionFileBytes,
  );
  final files = preview['files'];
  final digest = preview['previewSha256'];
  if (preview['version'] != 1 ||
      files is! List<Object?> ||
      digest is! String ||
      digest !=
          _previewDigest(
            'upgrade',
            preview['fromRecipe'],
            preview['toRecipe'],
            files,
          )) {
    throw const FormatException('Saved upgrade preview digest is invalid.');
  }
  final hashes = <String, Object?>{};
  for (final file in files) {
    final relative = file is Map<String, Object?> ? file['path'] : null;
    if (relative is! String ||
        hashes.containsKey(relative) ||
        file is! Map<String, Object?>) {
      throw const FormatException(
        'Saved upgrade preview contains invalid file records.',
      );
    }
    hashes[relative] = file['expectedSha256'];
  }
  return (digest: digest, hashes: hashes);
}

Map<String, Object?> _readProjectJson(
  String root,
  String input, {
  int maximumBytes = _maxEvolutionFileBytes,
}) {
  final absolute = path.normalize(
    path.isAbsolute(input) ? input : path.join(root, input),
  );
  if (!path.isWithin(root, absolute) || path.extension(absolute) != '.json') {
    throw const FormatException(
      'Choose a review JSON file inside the project.',
    );
  }
  final source = _snapshot(
    root,
    path.relative(absolute, from: root),
    maximumBytes: maximumBytes,
  ).text;
  if (source == null) {
    throw const FormatException(
      'Review must be a bounded regular UTF-8 JSON file.',
    );
  }
  requireUniqueJsonKeys(source);
  final value = jsonDecode(source);
  if (value is! Map<String, Object?> || value.isEmpty) {
    throw const FormatException('Review must be a nonempty JSON object.');
  }
  return value;
}

int _recordedRecipe(_ResourceDefinition definition, _Snapshot receipt) {
  if (receipt.state == _PathState.missing) {
    throw const FormatException(
      'Resource receipt missing. Adopt a matching historical recipe first.',
    );
  }
  for (final version in [1, 2]) {
    if (receipt.text ==
        _generationReceipt(
          definition,
          version,
          _resourceRecipe(definition, version),
        )) {
      return version;
    }
  }
  throw const FormatException(
    'Resource receipt or declaration does not match a supported recipe.',
  );
}

_EvolutionChange _classifyChange(
  String root,
  String relative,
  String? base,
  String target, {
  required bool adopting,
}) {
  final current = _snapshot(root, relative);
  final text = current.text;
  final (action, output) = switch (current.state) {
    _PathState.blocked => ('conflict', null),
    _PathState.missing when !adopting && base == null => ('create', target),
    _PathState.missing => ('conflict', null),
    _PathState.file when text == target => ('unchanged', target),
    _PathState.file when adopting => ('conflict', null),
    _PathState.file when text == base => ('update', target),
    _PathState.file when target == base => ('preserve', text),
    _PathState.file when base != null => switch (_mergeResource(
      text!,
      base,
      target,
    )) {
      final String merged => (merged == text ? 'preserve' : 'merge', merged),
      null => ('conflict', null),
    },
    _PathState.file => ('conflict', null),
  };
  return (relative: relative, current: current, output: output, action: action);
}

String? _mergeResource(String current, String base, String target) {
  final scratch = Directory.systemTemp.createTempSync('harpy-resource-merge-');
  try {
    for (final (name, content) in [
      ('current', current),
      ('base', base),
      ('target', target),
    ]) {
      File(path.join(scratch.path, name)).writeAsStringSync(content);
    }
    final result = Process.runSync(
      'git',
      ['merge-file', '-p', '--', 'current', 'base', 'target'],
      workingDirectory: scratch.path,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final text = result.stdout;
    if (result.exitCode != 0 ||
        text is! String ||
        utf8.encode(text).length > _maxEvolutionFileBytes) {
      return null;
    }
    return text;
  } finally {
    scratch.deleteSync(recursive: true);
  }
}

List<_EvolutionChange> _resolveConflicts(
  String root,
  List<_EvolutionChange> changes,
  String input,
) {
  final review = _readProjectJson(root, input);
  final result = <_EvolutionChange>[];
  for (final change in changes) {
    if (!review.containsKey(change.relative)) {
      result.add(change);
      continue;
    }
    final instruction = review.remove(change.relative);
    final text = change.current.text;
    if (change.action != 'conflict' ||
        text == null ||
        instruction is! Map<String, Object?> ||
        instruction.length != 2 ||
        instruction['expectedSha256'] != _hashResourceText(text) ||
        instruction['content'] is! String) {
      throw FormatException(
        'Resolution does not match the current conflict: ${change.relative}',
      );
    }
    result.add((
      relative: change.relative,
      current: change.current,
      action: 'resolve',
      output: instruction['content']! as String,
    ));
  }
  if (review.isNotEmpty) {
    throw const FormatException(
      'A resolution targets an unknown generated path.',
    );
  }
  return result;
}

bool _writes(String action) =>
    action == 'create' ||
    action == 'update' ||
    action == 'merge' ||
    action == 'resolve';

void _applyEvolution(String root, List<_EvolutionChange> changes) {
  for (final change in changes) {
    if (_snapshot(root, change.relative) != change.current) {
      throw FormatException(
        'Resource changed after preview: ${change.relative}',
      );
    }
  }
  final applied = <_EvolutionChange>[];
  try {
    for (final change in changes.where((change) => _writes(change.action))) {
      _writeExpected(root, change.relative, change.current, change.output!);
      applied.add(change);
    }
  } on Object {
    for (final change in applied.reversed) {
      final expected = (state: _PathState.file, text: change.output);
      if (_snapshot(root, change.relative) != expected) continue;
      final prior = change.current.text;
      if (prior == null) {
        File(path.join(root, change.relative)).deleteSync();
      } else {
        _writeExpected(root, change.relative, expected, prior);
      }
    }
    rethrow;
  }
}

void _writeExpected(
  String root,
  String relative,
  _Snapshot expected,
  String output,
) {
  final target = File(path.join(root, relative));
  final parentRelative = path.dirname(relative);
  // Evolution writes only into validated existing generated directories.
  if (_targetState(root, parentRelative) == _PathState.file ||
      target.parent.resolveSymbolicLinksSync() != target.parent.path ||
      _snapshot(root, relative) != expected) {
    throw FormatException('Resource changed after preview: $relative');
  }
  final staged = target.parent.createTempSync('.harpy-evolution-');
  try {
    final next = File(path.join(staged.path, 'next'))
      ..writeAsStringSync(output, flush: true);
    if (_snapshot(root, relative) != expected) {
      throw FormatException('Resource changed after preview: $relative');
    }
    if (expected.state == _PathState.missing) {
      // Exclusive creation guards adoption against a concurrent new receipt.
      // Output is recoverable by a later explicit adoption if writing fails.
      target.createSync(exclusive: true);
      try {
        target.writeAsStringSync(output, flush: true);
      } on Object {
        if (_targetState(root, relative) == _PathState.file) {
          target.deleteSync();
        }
        rethrow;
      }
    } else {
      next.renameSync(target.path);
    }
  } finally {
    staged.deleteSync(recursive: true);
  }
}
