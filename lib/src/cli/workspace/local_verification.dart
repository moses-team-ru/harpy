import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/workspace/candidate_sandbox.dart';
import 'package:harpy/src/cli/workspace/workspace_settings.dart';
import 'package:path/path.dart' as path;

/// Result of one check run by the local harness.
typedef LocalCheck = ({String command, int exitCode, String output});

/// Fixed Dart arguments reported by inspection and run by verification.
const localCheckArguments = [
  ['analyze', '--fatal-infos'],
  ['test', '--reporter', 'expanded'],
];

/// Dependency preparation reported separately from the local pipeline.
const candidateSetupCommand = 'dart pub get --offline';

/// Identifies candidate state even when opened as an ordinary project path.
bool isManagedCandidateCheckout(String directory) {
  final state = Directory(path.join(workspaceStateDirectory(), 'candidates'));
  if (!state.existsSync()) return false;
  final candidates = state.resolveSymbolicLinksSync();
  final checkout = Directory(directory).resolveSymbolicLinksSync();
  if (!path.isWithin(candidates, checkout)) return false;
  final parts = path.split(path.relative(checkout, from: candidates));
  return parts.length >= 3 && (parts[1] == 'worktrees' || parts[1] == 'verify');
}

/// Runs fixed project checks using the local Dart toolchain.
class LocalVerification {
  /// Creates a verification run for an explicitly selected project.
  LocalVerification(this.directory, {bool isolateCandidate = false})
    : isolateCandidate =
          isolateCandidate || isManagedCandidateCheckout(directory);

  /// Requires sandboxing when running code from a candidate checkout.
  final bool isolateCandidate;
  CandidateSandbox? _sandbox;

  /// Working directory used for both checks.
  final String directory;
  Process? _process;
  bool _cancelled = false;

  /// Stops the current check and skips any remaining checks.
  void cancel() {
    _cancelled = true;
    _process?.kill(
      Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigkill,
    );
  }

  /// Removes temporary candidate verification state.
  void close() => _sandbox?.close();

  String get _dart {
    final executable = Platform.resolvedExecutable;
    return path.basenameWithoutExtension(executable) == 'dart'
        ? executable
        : 'dart';
  }

  /// Resolves packages from the local pub cache in a fresh checkout.
  Future<LocalCheck> prepare() =>
      _runCheck(_dart, ['pub', 'get', '--offline'], candidateSetupCommand);

  /// Runs the analyzer and test suite and returns their actual exit codes.
  Future<List<LocalCheck>> run({
    void Function(String command)? onStart,
    void Function(LocalCheck result)? onResult,
  }) async {
    final checks = <LocalCheck>[];
    for (final arguments in localCheckArguments) {
      if (_cancelled) break;
      final command = 'dart ${arguments.join(' ')}';
      onStart?.call(command);
      final result = await _runCheck(_dart, arguments, command);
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
      final sandbox = isolateCandidate
          ? (_sandbox ??= CandidateSandbox(directory))
          : null;
      final process = await Process.start(
        sandbox?.executable ?? dart,
        [...?sandbox?.arguments, ...arguments],
        workingDirectory: directory,
        environment: sandbox?.environment,
        includeParentEnvironment: sandbox == null,
      );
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
      final output = process.stdout.transform(decoder).listen(capture);
      final errors = process.stderr.transform(decoder).listen(capture);
      final status = process.exitCode;
      final finished = Future.wait<void>([
        output.asFuture<void>(),
        errors.asFuture<void>(),
        status,
      ]);
      try {
        if (sandbox == null) {
          await finished;
        } else {
          await finished.timeout(const Duration(minutes: 5));
        }
      } on TimeoutException {
        process.kill(ProcessSignal.sigkill);
        return (
          command: command,
          exitCode: 124,
          output: 'Candidate check exceeded five minutes.\n$messages',
        );
      } finally {
        await output.cancel();
        await errors.cancel();
      }
      return (
        command: command,
        exitCode: await status,
        output: '${truncated ? 'Earlier output truncated\n' : ''}$messages',
      );
    } on FormatException catch (error) {
      return (command: command, exitCode: 127, output: error.message);
    } on ProcessException catch (error) {
      return (command: command, exitCode: 127, output: error.message);
    } finally {
      _process = null;
    }
  }
}

/// Indicates whether the full local check suite succeeded.
bool localChecksPassed(List<LocalCheck> checks) =>
    checks.length == localCheckArguments.length &&
    checks.indexed.every(
      (entry) =>
          entry.$2.exitCode == 0 &&
          entry.$2.command == 'dart ${localCheckArguments[entry.$1].join(' ')}',
    );

/// Formats local results for the terminal workspace and the command line.
String formatLocalChecks(List<LocalCheck> checks) => [
  for (final check in checks) ...[
    '${check.exitCode == 0 ? 'Passed' : 'Failed'} · ${check.command}',
    if (check.output.isNotEmpty) check.output.trimRight(),
    '',
  ],
].join('\n');
