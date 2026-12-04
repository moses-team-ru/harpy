import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/providers/provider_readiness.dart';
import 'package:path/path.dart' as path;

/// Usage for the read-only profile readiness command.
const providerCommandUsage =
    'providers [PROFILE]'
    '\n  providers acp [--initialize-request|--init-response FILE]';

/// Reports existing adapters or validates a saved ACP v1 initialize response.
int runProviderCommand(
  List<String> arguments, {
  required String root,
  required String harpyVersion,
}) {
  final probe = AcpReadiness(harpyVersion);
  if (arguments.isEmpty) {
    return _report({
      'providers': [...nativeProviderReadiness(), probe.unresolved],
    });
  }
  if (arguments case ['acp', '--initialize-request']) {
    stdout.writeln(jsonEncode(probe.request()));
    return 0;
  }
  if (arguments case ['acp', '--init-response', final input]) {
    try {
      final project = Directory(root).resolveSymbolicLinksSync();
      final file = File(
        path.normalize(
          path.isAbsolute(input) ? input : path.join(project, input),
        ),
      );
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          !path.isWithin(project, file.resolveSymbolicLinksSync())) {
        return _report({
          'error': 'initialization_response_unavailable',
        }, error: true);
      }
      final handle = file.openSync();
      try {
        final bytes = handle.readSync(AcpReadiness.maxResponseBytes + 1);
        if (bytes.length > AcpReadiness.maxResponseBytes) {
          return _report({
            'error': 'initialization_response_too_large',
          }, error: true);
        }
        final result = probe.inspectResponse(utf8.decode(bytes));
        return _report({
          'provider': result,
        }, error: result['readiness'] != 'initialization_compatible');
      } finally {
        handle.closeSync();
      }
    } on FileSystemException {
      return _report({
        'error': 'initialization_response_unavailable',
      }, error: true);
    } on FormatException {
      return _report({'error': 'invalid_initialization_response'}, error: true);
    }
  }
  if (arguments case [final profile]) {
    if (profile == 'acp') return _report({'provider': probe.unresolved});
    final provider = nativeProviderReadiness()
        .where((candidate) => candidate['profile'] == profile)
        .firstOrNull;
    return provider == null
        ? _report({'error': 'profile_unknown'}, error: true)
        : _report({'provider': provider});
  }
  stderr.writeln('Usage: harpy $providerCommandUsage');
  return 64;
}

int _report(Map<String, Object?> output, {bool error = false}) {
  stdout.writeln(jsonEncode({'version': 1, ...output}));
  return error ? 1 : 0;
}
