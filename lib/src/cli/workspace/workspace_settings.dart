import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

/// Returns a user-state file keyed by the canonical project root.
File workspaceStateFile(String category, String root) {
  final env = Platform.environment;
  final state = env['HARPY_STATE_DIR'] ??
      (env['XDG_STATE_HOME'] != null
          ? path.join(env['XDG_STATE_HOME']!, 'harpy')
          : path.join(
              env['HOME'] ?? env['USERPROFILE'] ?? Directory.systemTemp.path,
              '.local',
              'state',
              'harpy',
            ));
  return File(path.join(
    state,
    category,
    '${sha256.convert(utf8.encode(root))}.json',
  ));
}

/// Stores explicit workspace choices outside the source tree.
class WorkspaceSettings {
  /// Selects the settings for a project.
  WorkspaceSettings(String root) : _file = workspaceStateFile('settings', root);

  final File _file;

  /// Loads the saved settings or defaults.
  Map<String, Object?> read() {
    if (!_file.existsSync()) return {};
    final data = jsonDecode(_file.readAsStringSync());
    return data is Map<String, Object?> ? data : {};
  }

  /// Updates one setting while preserving changes from other Harpy instances.
  void write(String key, Object? value) {
    _file.parent.createSync(recursive: true);
    final lock = File('${_file.path}.lock').openSync(mode: FileMode.append);
    try {
      lock.lockSync();
      final data = read();
      final pending = Directory(_file.parent.path).createTempSync('.settings-');
      try {
        File(path.join(pending.path, 'settings.json'))
          ..writeAsStringSync(jsonEncode(data..[key] = value), flush: true)
          ..renameSync(_file.path);
      } finally {
        pending.deleteSync(recursive: true);
      }
    } finally {
      lock.closeSync();
    }
  }
}
