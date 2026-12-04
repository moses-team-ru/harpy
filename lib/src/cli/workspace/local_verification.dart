import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Result of one check run by the local harness.
typedef LocalCheck = ({String command, int exitCode, String output});

/// Fixed Dart arguments reported by inspection and run by verification.
const localCheckArguments = [
  ['analyze', '--fatal-infos'],
  ['test', '--reporter', 'expanded'],
];

/// Runs fixed project checks using the local Dart toolchain.
class LocalVerification {
  /// Creates a verification run for an explicitly selected project.
  LocalVerification(this.directory);

  /// Working directory used for both checks.
  final String directory;
  Process? _process;
  bool _cancelled = false;

  /// Stops the current check and skips any remaining checks.
  void cancel() {
    _cancelled = true;
    _process?.kill();
  }

  /// Runs the analyzer and test suite and returns their actual exit codes.
  Future<List<LocalCheck>> run({
    void Function(String command)? onStart,
    void Function(LocalCheck result)? onResult,
  }) async {
    final executable = Platform.resolvedExecutable;
    final dart = path.basenameWithoutExtension(executable) == 'dart'
        ? executable
        : 'dart';
    final checks = <LocalCheck>[];
    for (final arguments in localCheckArguments) {
      if (_cancelled) break;
      final command = 'dart ${arguments.join(' ')}';
      onStart?.call(command);
      final result = await _runCheck(dart, arguments, command);
      checks.add(result);
      onResult?.call(result);
    }
    return checks;
  }

  Future<LocalCheck> _runCheck(
    String dart,
    List<String> arguments,
    String command,
  ) async {
    try {
      final process =
          await Process.start(dart, arguments, workingDirectory: directory);
      _process = process;
      if (_cancelled) process.kill();
      const limit = 32000;
      var messages = '';
      var truncated = false;
      void capture(String chunk) {
        messages += chunk;
        if (messages.length > limit) {
          messages = messages.substring(messages.length - limit);
          truncated = true;
        }
      }

      const decoder = Utf8Decoder(allowMalformed: true);
      final output = process.stdout.transform(decoder).forEach(capture);
      final errors = process.stderr.transform(decoder).forEach(capture);
      await Future.wait([output, errors]);
      final status = await process.exitCode;
      return (
        command: command,
        exitCode: status,
        output: '${truncated ? 'Earlier output truncated\n' : ''}$messages',
      );
    } on ProcessException catch (error) {
      return (command: command, exitCode: 127, output: error.message);
    } finally {
      _process = null;
    }
  }
}

/// Indicates whether the full local check suite succeeded.
bool localChecksPassed(List<LocalCheck> checks) =>
    checks.length == 2 && checks.every((check) => check.exitCode == 0);

/// Formats local results for the terminal workspace and the command line.
String formatLocalChecks(List<LocalCheck> checks) => [
      for (final check in checks) ...[
        '${check.exitCode == 0 ? 'Passed' : 'Failed'} · ${check.command}',
        if (check.output.isNotEmpty) check.output.trimRight(),
        '',
      ],
    ].join('\n');
