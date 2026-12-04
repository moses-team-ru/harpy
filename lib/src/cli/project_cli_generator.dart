/// Generator for project-specific CLI tools
///
/// This class generates the CLI utility that will be placed in
/// `bin/<project_name>.dart` of each created Harpy project.
class ProjectCliGenerator {
  /// Creates a new CLI generator
  const ProjectCliGenerator({
    required this.projectName,
    required this.frameworkVersion,
  });

  /// The name of the project
  final String projectName;

  /// The framework version string
  final String frameworkVersion;

  /// Generate the complete CLI file content
  String generate() =>
      '''
#!/usr/bin/env dart

import 'dart:io';

void main(List<String> args) async {
  if (args.isEmpty) {
    printHelp();
    exit(0);
  }

  final command = args[0];

  switch (command) {
    case 'serve':
      await serve();
      break;
    case 'task':
      await handleTask(args.skip(1).toList());
      break;
    case 'version':
      printVersion();
      break;
    case 'help':
    case '--help':
    case '-h':
      printHelp();
      break;
    default:
      print('Unknown command: \$command');
      printHelp();
      exit(1);
  }
}

Future<void> serve() async {
  print('🚀 Starting $projectName server...');
  print('');
  
  // Run the main application
  final result = await Process.start(
    'dart',
    ['run', 'lib/main.dart'],
    mode: ProcessStartMode.inheritStdio,
  );
  
  exitCode = await result.exitCode;
}

Future<void> handleTask(List<String> args) async {
  if (args.isEmpty) {
    printTaskHelp();
    exit(1);
  }
  
  final subcommand = args[0];
  
  switch (subcommand) {
    case 'add':
      await taskAdd(args.skip(1).toList());
      break;
    case 'list':
      await taskList();
      break;
    case 'help':
      printTaskHelp();
      break;
    default:
      print('Unknown task command: \$subcommand');
      printTaskHelp();
      exit(1);
  }
}

Future<void> taskAdd(List<String> args) async {
  if (args.isEmpty) {
    print('❌ Task name is required!');
    print('Usage: dart run bin/$projectName.dart task add <task_name>');
    exit(1);
  }
  
  final taskName = args[0];
  if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9]*([-_][a-zA-Z0-9]+)*\$').hasMatch(taskName)) {
    stderr.writeln('Use a task name that starts with a letter and contains only letters, digits, hyphens, or underscores.');
    exit(1);
  }
  final className = _toCamelCase(taskName);
  
  print('🔨 Creating task: \$taskName');
  
  print('');
  print('Select task type:');
  print('  1. Periodic (runs at regular intervals)');
  print('  2. Scheduled (runs at specific time)');
  print('  3. Instant (runs once immediately)');
  print('');
  stdout.write('Enter choice [1-3]: ');
  
  final choice = stdin.readLineSync() ?? '1';
  
  final taskContent = _generateTaskContent(className, taskName, choice);
  
  final tasksDir = Directory('lib/tasks');
  await tasksDir.create(recursive: true);
  
  final taskFile = File('lib/tasks/\${taskName}_task.dart');
  try {
    await taskFile.create(exclusive: true);
  } on FileSystemException catch (error) {
    stderr.writeln('Could not create \${taskFile.path}: \${error.message}');
    exit(1);
  }
  await taskFile.writeAsString(taskContent);
  
  print('');
  print('✅ Task created: \${taskFile.path}');
  print('');
  print('📝 Next steps:');
  print('  1. Implement the execute() method in \$className');
  print('  2. Register the task in lib/main.dart:');
  print('     app.addTask(\$className());');
  print('  3. Run your app: dart run bin/$projectName.dart serve');
}

String _generateTaskContent(String className, String taskName, String type) {
  final constructor = switch (type) {
    '1' => "periodic(id: '\$taskName', interval: const Duration(minutes: 5))",
    '2' => "scheduled(id: '\$taskName', "
        "scheduled: DateTime.now().toUtc().add(const Duration(hours: 1)))",
    _ => "instant(id: '\$taskName')",
  };
  return \'\'\'
import 'package:harpy/harpy.dart';

class \$className extends Task {
  \$className() : super.\$constructor;

  @override
  Future<void> execute() async {
    // Implement the task here.
  }

  @override
  void finalize() {}
}
\'\'\';
}

Future<void> taskList() async {
  print('📋 Tasks in project:');
  print('');
  
  final tasksDir = Directory('lib/tasks');
  const suffix = '_task.dart';
  final tasks = await tasksDir.exists()
      ? await tasksDir.list()
          .where((entity) => entity is File && entity.path.endsWith(suffix))
          .toList()
      : <FileSystemEntity>[];
  
  if (tasks.isEmpty) {
    print('  No tasks found.');
    print('  Create one with: dart run bin/$projectName.dart task add <name>');
    return;
  }
  
  for (final task in tasks) {
    final name = task.uri.pathSegments.last;
    print('  • \${name.substring(0, name.length - suffix.length)}');
  }
  
  print('');
  print('Total: \${tasks.length} task(s)');
}

String _toCamelCase(String str) {
  final parts = str.split(RegExp(r'[-_]'));
  return parts.map((part) {
    if (part.isEmpty) return '';
    return part[0].toUpperCase() + part.substring(1).toLowerCase();
  }).join('') + 'Task';
}

void printVersion() {
  print('$projectName CLI v1.0.0');
  print('$frameworkVersion');
}

void printHelp() {
  print(\'\'\'
$projectName - Project Management CLI

Usage:
  dart run bin/$projectName.dart <command> [arguments]

Available commands:
  serve      Start the development server
  task       Manage scheduled tasks (add, list, help)
  version    Show version information
  help       Show this help message

Examples:
  dart run bin/$projectName.dart serve
  dart run bin/$projectName.dart task add cleanup
  dart run bin/$projectName.dart task list

For more information about tasks:
  dart run bin/$projectName.dart task help

This CLI tool is specific to the $projectName project.
For framework-level operations, use the global 'harpy' command.
\'\'\');
}

void printTaskHelp() {
  print(\'\'\'
Task Management Commands

Usage:
  dart run bin/$projectName.dart task <command> [arguments]

Available commands:
  add <task_name>   Create a new task
  list              List all tasks in the project
  help              Show this help message

Examples:
  dart run bin/$projectName.dart task add cleanup
  dart run bin/$projectName.dart task add daily-report
  dart run bin/$projectName.dart task list

Task Types:
  1. Periodic   - Runs at regular intervals (e.g., every 5 minutes)
  2. Scheduled  - Runs once at a specific time
  3. Instant    - Runs once immediately on startup
\'\'\');
}
''';
}
