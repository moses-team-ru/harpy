## Context

`Task.run` sets its running flag before invoking the subclass's `execute` method, then uses the returned future to clear the flag on completion. A synchronous throw bypasses completion handling.

## Goals / Non-Goals

**Goals**

- Start eligible tasks immediately and keep the overlap guard active until completion.
- Preserve the error and stack trace while releasing the running flag for both synchronous and asynchronous failures.

**Non-Goals**

- Change timer behavior, retry policy, or scheduler error logging.

## Decisions

Wrap `execute` in `Future<void>.sync` and keep the existing `whenComplete` cleanup. This invokes `execute` immediately and gives both forms of failure the same completion path.
