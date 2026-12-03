# Admit automatic sync with current settings

## Status

Accepted

Class: architecture

## Context and Problem Statement

Automatic synchronization starts from regular polling and from a timer after local saves. A previously scheduled callback can fire after automatic sync switches off or after a different destination is configured. A busy transfer can also leave an automatic round due.

## Decision Drivers

Keep one transfer path. Check the current connection and scheduling preference at admission. Coalesce changes without dropping a due round on contention.

## Considered Options

- Cancel timers when settings change and let their callbacks invoke manual sync.
- Admit automatic rounds inside the transfer gate and identify the current timer.
- Delegate scheduling to a separate persistent job queue.

## Decision Outcome

The existing transfer entry point distinguishes manual calls, periodic ticks and the current save timer. Its gate and configuration lock cover admission. A settings update invalidates the pending timer and resets the periodic cadence. Turning automatic sync off invalidates the timer while leaving manual sync available.

A busy gate leaves a periodic round due. A save timer can retry at the polling interval while its request is still current. A successful admission consumes only that timer.

## Pros and Cons of the Options

Stopping a timer cannot retract a callback that already started. Gate admission checks both the preference and the actual timer request. The service already owns polling and transfer serialization, so it can provide bounded retries with one outstanding save timer.

## Links

- [Automatic scheduling](../../daemon/internal/datasync/automatic.go)
- [Transfer admission](../../daemon/internal/datasync/sync.go)
- [Virtual-clock regressions](../../daemon/internal/datasync/automatic_test.go)
