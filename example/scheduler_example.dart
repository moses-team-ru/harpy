import 'dart:io';

import 'package:harpy/harpy.dart';

// Periodic task example
class SchedulerExample extends Task {
  SchedulerExample()
    : super.periodic(id: 'cleanup', interval: const Duration(seconds: 30));

  @override
  Future<void> execute() async {
    stdout.writeln('[${DateTime.now()}] Running cleanup task...');
    // Simulate cleanup work
    await Future<void>.delayed(const Duration(seconds: 2));
    stdout.writeln('[${DateTime.now()}] Cleanup completed');
  }

  @override
  void finalize() {
    stdout.writeln('Cleanup task finalized');
  }
}

// Scheduled task example
class DailyReportTask extends Task {
  DailyReportTask()
    : super.scheduled(
        id: 'daily-report',
        scheduled: DateTime.now().add(const Duration(minutes: 1)),
      );

  @override
  Future<void> execute() async {
    stdout.writeln('[${DateTime.now()}] Generating daily report...');
    await Future<void>.delayed(const Duration(seconds: 1));
    stdout.writeln('[${DateTime.now()}] Report generated');
  }

  @override
  void finalize() {
    stdout.writeln('Daily report task finalized');
  }
}

// Instant task example
class InitTask extends Task {
  InitTask() : super.instant(id: 'init');

  @override
  Future<void> execute() async {
    stdout.writeln('[${DateTime.now()}] Running initialization...');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    stdout.writeln('[${DateTime.now()}] Initialization completed');
  }

  @override
  void finalize() {
    stdout.writeln('Init task finalized');
  }
}

Future<void> main() async {
  final Harpy app = Harpy()
    // Enable scheduler middleware
    ..enableScheduler()
    // Add tasks
    ..addTask(SchedulerExample())
    ..addTask(DailyReportTask())
    ..addTask(InitTask())
    // Basic routes
    ..get(
      '/',
      (Request req, Response res) => res.json(<String, dynamic>{
        'message': 'Scheduler example running',
        'timestamp': DateTime.now().toIso8601String(),
      }),
    )
    ..get(
      '/tasks',
      (Request req, Response res) => res.json(<String, dynamic>{
        'message': 'Check console for task execution logs',
        'tasks': <String>['cleanup', 'daily-report', 'init'],
      }),
    );

  stdout
    ..writeln('🚀 Starting server with scheduled tasks...')
    ..writeln('📋 Active tasks:')
    ..writeln('  • CleanupTask (periodic, every 30s)')
    ..writeln('  • DailyReportTask (scheduled, runs in 1 minute)')
    ..writeln('  • InitTask (instant, runs immediately)')
    ..writeln();

  await app.listen(host: '127.0.0.1', port: 3003);
}
