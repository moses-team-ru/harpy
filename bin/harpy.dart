#!/usr/bin/env dart

import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/cli/development_mcp.dart';
import 'package:harpy/src/cli/harpy_context.dart';
import 'package:harpy/src/cli/harpy_spec.dart';
import 'package:harpy/src/cli/project_cli_generator.dart';
import 'package:harpy/src/cli/project_manifest.dart';
import 'package:harpy/src/cli/resource_command.dart';
import 'package:harpy/src/cli/schema_command.dart';
import 'package:harpy/src/cli/skill_manifest.dart';
import 'package:harpy/src/cli/workspace/local_verification.dart';
import 'package:harpy/src/cli/workspace/terminal_workspace.dart';
import 'package:harpy/src/cli/workspace/workspace_data.dart';
import 'package:harpy/src/providers/provider_command.dart';
import 'package:harpy/src/runs/run_command.dart';
import 'package:talker/talker.dart';

const String packageVersion = '1.0.0';
const String version = 'Harpy CLI v$packageVersion';
const String frameworkVersion = 'Harpy Framework v$packageVersion';

final Talker talker = Talker(
  settings: TalkerSettings(
    titles: {TalkerKey.info: version, TalkerKey.verbose: version},
  ),
);

void main(List<String> arguments) async {
  if (arguments.isEmpty) {
    if (stdin.hasTerminal &&
        stdout.hasTerminal &&
        Platform.environment['TERM'] != 'dumb') {
      await runTerminalWorkspace(
        root: Directory.current.path,
        version: packageVersion,
      );
    } else {
      printUsage();
    }
    return;
  }

  final String? command = arguments.elementAtOrNull(
    0,
  ); // Safe because we checked isEmpty above

  switch (command) {
    case 'create':
      await createProject(arguments.skip(1).toList());
      break;
    case 'providers':
      exitCode = runProviderCommand(
        arguments.skip(1).toList(),
        root: Directory.current.path,
        harpyVersion: packageVersion,
      );
      break;
    case 'runs':
      exitCode = await runRunCommand(
        arguments.skip(1).toList(),
        root: Directory.current.path,
      );
      break;
    case 'verify':
      if (arguments.length > 2 ||
          (arguments.length == 2 && arguments[1] != '--json')) {
        stderr.writeln('Usage: harpy verify [--json]');
        exitCode = 64;
        break;
      }
      final verification = LocalVerification(Directory.current.path);
      final List<LocalCheck> checks;
      try {
        if (verification.isolateCandidate) {
          final setup = await verification.prepare();
          checks = setup.exitCode == 0 ? await verification.run() : [setup];
        } else {
          checks = await verification.run();
        }
      } finally {
        verification.close();
      }
      final passed = localChecksPassed(checks);
      if (arguments.length == 2) {
        stdout.writeln(
          jsonEncode({
            'passed': passed,
            'checks': [
              for (final check in checks)
                {
                  'command': check.command,
                  'exitCode': check.exitCode,
                  'output': check.output,
                },
            ],
          }),
        );
      } else {
        stdout.writeln(formatLocalChecks(checks));
      }
      if (!passed) exitCode = 1;
      break;
    case 'skill':
      if (arguments.length == 1) {
        stdout.write(harpySkillCatalog);
      } else if (arguments.length == 2 && harpySkill(arguments[1]) != null) {
        stdout.write(harpySkill(arguments[1]));
      } else if (arguments.length == 3 &&
          ['--json', '--preview'].contains(arguments[2]) &&
          harpySkill(arguments[1]) != null) {
        final name = arguments[1];
        final result = inspectBundledSkill(
          Directory.current.path,
          name,
          packageVersion,
        )!;
        stdout.writeln(
          jsonEncode({
            ...result,
            if (arguments[2] == '--preview')
              'proposedContent': harpySkill(name),
          }),
        );
      } else if (arguments.length == 4 && arguments[2] == '--apply') {
        try {
          applyBundledSkill(
            Directory.current.path,
            arguments[1],
            packageVersion,
            expectedCopy: arguments[3],
          );
          stdout.writeln('Installed Harpy skill ${arguments[1]}.');
        } on FormatException catch (error) {
          stderr.writeln(error.message);
          exitCode = 1;
        } on FileSystemException {
          stderr.writeln('Unable to update the workspace skill.');
          exitCode = 1;
        }
      } else {
        stderr.writeln(
          'Usage: harpy skill [name [--json|--preview|--apply EXPECTED_COPY]]',
        );
        exitCode = 64;
      }
      break;
    case 'inspect':
      if (arguments.length != 2 || arguments[1] != '--json') {
        stderr.writeln('Usage: harpy inspect --json');
        exitCode = 64;
        break;
      }
      stdout.writeln(jsonEncode(harpyProjectFacts(Directory.current.path)));
      break;
    case 'resource':
      exitCode = runResourceCommand(
        arguments.skip(1).toList(),
        root: Directory.current.path,
      );
      break;
    case 'schema':
      exitCode = await runSchemaCommand(arguments.skip(1).toList());
      break;
    case 'spec':
      if (arguments.elementAtOrNull(1) == 'migrate') {
        exitCode = await runSpecMigrationCommand(
          arguments.skip(2).toList(),
          root: Directory.current.path,
        );
        break;
      }
      if ((arguments.length != 4 && arguments.length != 6) ||
          arguments[1] != 'plan' ||
          arguments[3] != '--json' ||
          (arguments.length == 6 && arguments[4] != '--ref')) {
        stderr.writeln('Usage: harpy spec plan <manifest> --json [--ref REF]');
        exitCode = 64;
        break;
      }
      try {
        final root = await workspaceRoot(Directory.current.path);
        final plan = await resolveHarpySpec(
          root: root,
          manifestPath: arguments[2],
          revision: arguments.length == 6 ? arguments[5] : 'HEAD',
        );
        stdout.writeln(jsonEncode(plan));
      } on HarpySpecException catch (error) {
        stdout.writeln(
          jsonEncode({
            'version': 1,
            'error': {'code': error.code, 'subject': error.subject},
          }),
        );
        exitCode = 1;
      }
      break;
    case 'mcp':
      final options = <String, String>{};
      for (final option in arguments.skip(1)) {
        final equals = option.indexOf('=');
        if (equals < 0) continue;
        options[option.substring(0, equals)] = option.substring(equals + 1);
      }
      final portOption = options['--workspace-port'];
      final port = int.tryParse(portOption ?? '');
      if (options.length != arguments.length - 1 ||
          options.keys.any(
            (key) => key != '--skills' && key != '--workspace-port',
          ) ||
          (portOption != null && (port == null || port < 1 || port > 65535))) {
        stderr.writeln('Usage: harpy mcp [--skills=name,...]');
        exitCode = 64;
        break;
      }
      await runDevelopmentMcp(
        Directory.current.path,
        packageVersion,
        skillNames: options['--skills']?.split(','),
        workspacePort: port,
      );
      break;
    case 'version':
      printVersion();
      break;
    case 'help':
      printUsage();
      break;
    default:
      talker.warning('Unknown command: ${command ?? '--unknown--'}');
      printUsage();
      exit(1);
  }
}

void printUsage() => talker.verbose('''
Harpy Framework CLI - Global tool for project management

Usage:
  harpy <command> [arguments]

Available commands:
  create <project_name>  Create a new Harpy project with local CLI
  inspect --json         Report offline project metadata and diagnostics
  resource <plan|apply|adopt|upgrade> <declaration.json>
                         Generate resources or review scaffold upgrades
  schema inspect <DSN_ENV> <schema>...
                         Capture PostgreSQL schema metadata as JSON
  schema compare <baseline.json> <proposed.json>
                         Review schema changes offline
  spec plan <manifest> --json [--ref REF]
                         Resolve a committed task and its registered checks
  $specMigrationUsage
                         Review or apply a Harpy Spec migration
  providers [PROFILE]    Inspect local provider capabilities
  providers acp [--initialize-request|--init-response FILE]
                         Inspect ACP version negotiation
  $runCommandUsage
                         Prepare and inspect verified run records
  verify [--json]       Run checks in a trusted local checkout
  skill [name [--json|--preview|--apply EXPECTED_COPY]]
                         Display or inspect bundled Harpy skills
  mcp                   Serve local development tools over stdio
  version               Show Harpy framework version
  help                  Show this help message

Examples:
  harpy create my_api   Create a new project called 'my_api'
  harpy version         Show framework version

Note: Each created project will have its own CLI tool in bin/<project_name>.dart
      with commands like 'serve' and 'task' for project-specific operations.

For more information: https://github.com/moses-team-ru/harpy
''');

void printVersion() => talker.info(frameworkVersion);

Future<void> createProject(List<String> args) async {
  if (args.isEmpty) {
    talker
      ..error('Project name is required!')
      ..verbose('Usage: harpy create <project_name>');
    exit(1);
  }

  final String projectName = args.elementAtOrNull(0)!;
  final Directory projectDir = Directory(projectName);

  // ignore: avoid_slow_async_io
  if (await projectDir.exists()) {
    talker.error('Directory $projectName already exists');
    exit(1);
  }

  talker.verbose('Creating Harpy project: $projectName');

  // Create project directory
  await projectDir.create();

  // Create pubspec.yaml
  final String pubspecContent =
      '''
name: $projectName
description: A Harpy backend application
version: 1.0.0
publish_to: 'none' # Remove this line if you wish to publish to pub.dev

environment:
  sdk: '>=3.10.0 <4.0.0'

dependencies:
  harpy: ^$packageVersion

dev_dependencies:
  lints: ^6.1.0
  test: ^1.31.1
''';

  await File('$projectName/pubspec.yaml').writeAsString(pubspecContent);

  final routes = {
    '/':
        '''
{
      'message': 'Welcome to $projectName!',
      'timestamp': DateTime.now().toIso8601String(),
    }''',
    '/health': "{'status': 'healthy'}",
  };
  final String mainContent =
      '''
import 'package:harpy/harpy.dart';

void main() async {
  final app = Harpy(config: Configuration.fromMap({'port': 3000}));
  
  // Enable CORS and logging
  app.enableCors();
  app.enableLogging();
  
  // Basic routes
${routes.entries.map((route) => '''
  app.get('${route.key}', (req, res) {
    return res.json(${route.value});
  });
''').join('\n')}
  
  // Start server
  await app.serve();
}
''';

  await File('$projectName/lib/main.dart').create(recursive: true);
  await File('$projectName/lib/main.dart').writeAsString(mainContent);
  await File(
    '$projectName/$harpyProjectManifest',
  ).writeAsString('${scaffoldProjectManifest(routes.keys)}\n');

  // Create CLI utility for project management using generator
  final ProjectCliGenerator cliGenerator = ProjectCliGenerator(
    projectName: projectName,
    frameworkVersion: frameworkVersion,
  );
  final String cliContent = cliGenerator.generate();

  await File('$projectName/bin/$projectName.dart').create(recursive: true);
  await File('$projectName/bin/$projectName.dart').writeAsString(cliContent);

  // Create README.md
  final String readmeContent =
      '''
# $projectName

A Harpy backend application.

## Getting Started

1. Install dependencies:
   ```bash
   dart pub get
   ```

2. Run the application using the CLI tool:
   ```bash
   dart run bin/$projectName.dart serve
   ```

   Or run directly:
   ```bash
   dart run lib/main.dart
   ```

3. Test the API:
   ```bash
   curl http://localhost:3000
   ```

## Project Structure

```
$projectName/
  ├── bin/
  │   └── $projectName.dart    # CLI management tool
  ├── lib/
  │   └── main.dart            # Main application
  ├── pubspec.yaml
  ├── harpy.project.json     # Offline declarations for CLI and MCP
  └── README.md
```

## CLI Commands

The project includes a CLI tool for managing your application:

- **serve** - Start the development server
  ```bash
  dart run bin/$projectName.dart serve
  ```

- **task** - Create or list task classes
  ```bash
  dart run bin/$projectName.dart task help
  ```

- **version** - Show version information
  ```bash
  dart run bin/$projectName.dart version
  ```

- **help** - Show help message
  ```bash
  dart run bin/$projectName.dart help
  ```

## API Endpoints

- `GET /` - Welcome message
- `GET /health` - Health check

## Development

Add your routes and middleware in `lib/main.dart`. 
The CLI tool in `bin/$projectName.dart` can be extended with additional commands as needed.

For more information about Harpy, visit: https://github.com/moses-team-ru/harpy
''';

  await File('$projectName/README.md').writeAsString(readmeContent);

  // Create .gitignore
  const String gitignoreContent = '''
.dart_tool/
.packages
pubspec.lock
build/

# IDE
.vscode/
.idea/

# OS
.DS_Store

# Environment
.env
''';

  await File('$projectName/.gitignore').writeAsString(gitignoreContent);

  talker
    ..info('✅ Project $projectName created successfully!')
    ..verbose(
      '📁 Project structure:'
      '   $projectName/'
      '     ├── bin/'
      '     │   └── $projectName.dart    # CLI management tool'
      '     ├── lib/'
      '     │   └── main.dart            # Main application'
      '     ├── pubspec.yaml'
      '     └── README.md'
      ' '
      '🚀 Next steps:'
      '  cd $projectName'
      '  dart pub get'
      '  dart run bin/$projectName.dart serve'
      ' '
      '💡 Available CLI commands:'
      '  dart run bin/$projectName.dart serve    # Start the server'
      '  dart run bin/$projectName.dart task help  # Manage tasks'
      '  dart run bin/$projectName.dart help     # Show help'
      ' '
      'Your API will be available at http://localhost:3000',
    );
}
