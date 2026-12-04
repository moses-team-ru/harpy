import 'package:harpy/src/scheduler/task.dart';
import 'package:harpy/src/work/durable_work.dart';
import 'package:harpy/src/work/work_json.dart';

/// Bridges Harpy's timer scheduler to persistent queue occurrences.
///
/// Periodic slots are aligned to the Unix epoch in UTC so concurrent
/// schedulers and restarted processes name the same slot consistently.
/// The timer scheduler emits observed ticks. Use [DurableWorkQueue.enqueueOccurrence]
/// to backfill missed slots explicitly.
final class DurableScheduledTask extends Task {
  /// Registers a periodic durable job with a fixed interval.
  DurableScheduledTask.periodic({
    required super.id,
    required Duration interval,
    required this.queue,
    required this.tenantId,
    required this.operation,
    required this.version,
    required Map<String, Object?> payload,
    DateTime Function()? clock,
  }) : _payload = decodeWorkJson(encodeWorkJson(payload)),
       _clock = clock ?? DateTime.now,
       _oneOff = null,
       super.periodic(interval: interval) {
    if (interval < const Duration(milliseconds: 1)) {
      throw ArgumentError('A durable schedule requires a positive interval.');
    }
  }

  /// Immediately queues a durable job to become available at the given time.
  ///
  /// Harpy's scheduler submits this task on registration. The persistent queue
  /// holds the future occurrence without an in-process timer.
  DurableScheduledTask.at({
    required super.id,
    required DateTime scheduled,
    required this.queue,
    required this.tenantId,
    required this.operation,
    required this.version,
    required Map<String, Object?> payload,
  }) : _payload = decodeWorkJson(encodeWorkJson(payload)),
       _clock = DateTime.now,
       _oneOff = scheduled.toUtc(),
       super.instant();

  /// The queue to which the schedule submits jobs.
  final DurableWorkQueue queue;

  /// The destination tenant.
  final String tenantId;

  /// The registered job operation to enqueue.
  final String operation;

  /// The registered payload and handler version.
  final int version;

  final Map<String, Object?> _payload;
  final DateTime Function() _clock;
  final DateTime? _oneOff;

  @override
  Future<void> execute() async {
    queue.enqueueOccurrence(
      tenantId: tenantId,
      scheduleId: id,
      occurrence: _oneOff ?? _periodicOccurrence(),
      operation: operation,
      version: version,
      payload: _payload,
    );
  }

  DateTime _periodicOccurrence() {
    final now = _clock().millisecondsSinceEpoch;
    final intervalMilliseconds = interval!.inMilliseconds;
    return DateTime.fromMillisecondsSinceEpoch(
      now - now % intervalMilliseconds,
      isUtc: true,
    );
  }

  @override
  void finalize() {}
}
