import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

/// Isolates candidate check code from the operator's machine and credentials.
class CandidateSandbox {
  /// Provisions an isolated execution environment for a disposable checkout.
  factory CandidateSandbox(String directory) {
    if (!Platform.isLinux && !Platform.isMacOS) {
      throw const FormatException(
        'Candidate verification needs Linux with bubblewrap or macOS with sandbox-exec.',
      );
    }
    final dart = _dartExecutable();
    final sdk = path.dirname(path.dirname(dart));
    final checkout = Directory(directory).resolveSymbolicLinksSync();
    final env = Platform.environment;
    final userHome = env['HOME'];
    final cache =
        env['PUB_CACHE'] ??
        (userHome == null || userHome.isEmpty
            ? ''
            : path.join(userHome, '.pub-cache'));
    final scratch = Directory.systemTemp.createTempSync(
      'harpy-candidate-check-',
    );
    try {
      final home = Directory(scratch.resolveSymbolicLinksSync());
      final pub = Directory(path.join(home.path, 'pub-cache'))..createSync();
      final tmp = Directory(path.join(home.path, 'tmp'))..createSync();
      // Only mount package data. Pub credentials and global tooling live
      // elsewhere in the cache or in the operator's home.
      final packages = <String, String>{};
      for (final name in ['hosted', 'hosted-hashes', 'git']) {
        if (cache.isEmpty) break;
        final source = Directory(path.join(cache, name));
        if (source.existsSync()) {
          packages[path.join(pub.path, name)] = source
              .resolveSymbolicLinksSync();
        }
      }
      final environment = {
        'PATH': '${path.dirname(dart)}:/usr/bin:/bin',
        'HOME': home.path,
        'TMPDIR': tmp.path,
        'PUB_CACHE': pub.path,
        'DART_SUPPRESS_ANALYTICS': 'true',
        'LANG': 'C',
      };
      if (Platform.isLinux) {
        // Resolve only the OS-installed launcher. The candidate cannot supply it.
        final executable = [
          '/usr/bin/bwrap',
          '/bin/bwrap',
        ].firstWhere(FileSystemEntity.isFileSync, orElse: () => '');
        if (executable.isEmpty) {
          throw const FormatException(
            'Install bubblewrap to run isolated candidate checks on Linux.',
          );
        }
        return CandidateSandbox._(
          executable,
          [
            '--unshare-all',
            '--die-with-parent',
            '--new-session',
            '--cap-drop',
            'ALL',
            '--proc',
            '/proc',
            '--dev',
            '/dev',
            for (final system in ['/usr', '/bin', '/lib', '/lib64'])
              if (Directory(system).existsSync()) ...[
                '--ro-bind',
                system,
                system,
              ],
            '--ro-bind-try',
            '/etc/ld.so.cache',
            '/etc/ld.so.cache',
            '--ro-bind',
            sdk,
            sdk,
            '--bind',
            home.path,
            home.path,
            for (final package in packages.entries) ...[
              '--ro-bind',
              package.value,
              package.key,
            ],
            '--bind',
            checkout,
            checkout,
            '--ro-bind-try',
            path.join(checkout, '.git'),
            path.join(checkout, '.git'),
            '--chdir',
            checkout,
            '--',
            dart,
          ],
          environment,
          home,
        );
      }

      for (final package in packages.entries) {
        Link(package.key).createSync(package.value);
      }
      // The macOS profile denies sockets (including loopback and Unix sockets)
      // and exposes only the SDK, OS runtime, package data and private checkout.
      final readable = [
        '/System/Library',
        '/System/Volumes/Preboot/Cryptexes/OS/System/Library',
        '/usr/lib',
        '/usr/bin',
        '/bin',
        '/private/var/db/dyld',
        sdk,
        checkout,
        home.path,
        ...packages.values,
      ];
      final dyldSupport = File(
        '/System/Library/Sandbox/Profiles/dyld-support.sb',
      );
      final profile = [
        '(version 1)',
        '(deny default)',
        if (dyldSupport.existsSync()) '(import "dyld-support.sb")',
        '(deny network*)',
        '(allow process-fork process-exec sysctl-read)',
        '(allow file-read* file-map-executable ${readable.map(_subpath).join(' ')}',
        ' (literal "/") (literal "/dev/null") (literal "/dev/urandom"))',
        // Permit stat on ancestors and symlinks needed during path resolution.
        '(allow file-read-metadata)',
        '(allow file-read-data file-write-data (subpath "/dev/fd"))',
        '(allow signal (target same-sandbox))',
        '(allow file-write* ${_subpath(checkout)} ${_subpath(home.path)}',
        ' (literal "/dev/null"))',
        '(deny file-write* (literal ${jsonEncode(path.join(checkout, '.git'))}))',
      ].join('\n');
      return CandidateSandbox._(
        '/usr/bin/sandbox-exec',
        ['-p', profile, dart],
        environment,
        home,
      );
    } catch (_) {
      scratch.deleteSync(recursive: true);
      rethrow;
    }
  }

  CandidateSandbox._(
    this.executable,
    this.arguments,
    this.environment,
    this._home,
  );

  /// Trusted platform launcher.
  final String executable;

  /// Sandbox policy and the SDK executable, before Dart command arguments.
  final List<String> arguments;

  /// Complete child environment.
  final Map<String, String> environment;
  final Directory _home;

  static String _subpath(String directory) =>
      '(subpath ${jsonEncode(directory)})';

  static String _dartExecutable() {
    final candidates = [
      Platform.resolvedExecutable,
      for (final location in (Platform.environment['PATH'] ?? '').split(':'))
        if (path.isAbsolute(location)) path.join(location, 'dart'),
    ];
    for (final candidate in candidates) {
      if (!File(candidate).existsSync()) continue;
      final actual = File(candidate).resolveSymbolicLinksSync();
      // Flutter exposes Dart through a shell launcher. Use the actual SDK.
      for (final dart in [
        actual,
        path.join(path.dirname(actual), 'cache', 'dart-sdk', 'bin', 'dart'),
      ]) {
        if (path.basename(dart) == 'dart' &&
            File(dart).existsSync() &&
            Directory(
              path.join(path.dirname(dart), 'snapshots'),
            ).existsSync()) {
          return dart;
        }
      }
    }
    throw const FormatException(
      'Could not locate a Dart SDK for candidate checks.',
    );
  }

  /// Removes private home, temp, and package cache overlays.
  void close() => _home.deleteSync(recursive: true);
}
