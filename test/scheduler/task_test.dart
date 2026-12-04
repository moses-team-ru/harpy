import 'dart:async';

import 'package:harpy/harpy.dart';
import 'package:test/test.dart';

class _CallbackTask extends Task {
  _CallbackTask(this.callback) : super.instant(id: 'test-task');

  final Future<void> Function() callback;

  @override
  Future<void> execute() => callback();

  @override
  void finalize() {}
}

void main() {
  test('can run again after execute throws synchronously', () async {
    final failure = StateError('First execution failed');
    var executions = 0;
    final task = _CallbackTask(() {
      executions++;
      if (executions == 1) throw failure;
      return Future<void>.value();
    });

    await expectLater(task.run(), throwsA(same(failure)));
    await task.run();
    expect(executions, 2);
  });

  test('skips an overlapping run and recovers after an async failure',
      () async {
    final failure = StateError('First execution failed');
    final pending = Completer<void>();
    var executions = 0;
    final task = _CallbackTask(() {
      executions++;
      return executions == 1 ? pending.future : Future<void>.value();
    });

    final firstRun = task.run();
    final failed = expectLater(firstRun, throwsA(same(failure)));

    await task.run();
    expect(executions, 1);

    pending.completeError(failure);
    await failed;
    await task.run();
    expect(executions, 2);
  });
}
