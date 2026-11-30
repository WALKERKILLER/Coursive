# Check assignment completion in its owning service

## Status

Accepted

Class: architecture

## Context and Problem Statement

An assistant confirmation or undo read the schedule and then changed a learning-platform assignment. Another action could change the assignment between the read and the write.

## Decision Drivers

The saved confirmation identifies the assignment the user reviewed. Manual completion and hiding use the existing schedule controls. A source refresh and a user override both affect the completion value shown to the user.

## Considered Options

- Read the schedule again in the assistant immediately before the write.
- Check the confirmation in the service that owns assignment completion.

## Decision Outcome

The existing schedule endpoint carries the saved baseline to the learning-platform service. The check and override run under the same lock as a source refresh, using the same effective completion and deadline fields as the schedule.

## Pros and Cons of the Options

A fresh read leaves a gap before the write. Passing the baseline to the owning service avoids the gap and avoids fetching the full list. Older daemons reject the additional field, so the host and daemon need to ship together.

## Links

- [Assistant course workspace](../specs/0037-assistant-course-workspace.md)
- [Learning-platform assignment service](../../daemon/internal/lms/lms.go)
- [Schedule HTTP regressions](../../daemon/internal/server/lms_done_test.go)
