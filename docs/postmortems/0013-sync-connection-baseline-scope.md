# Sync connection and baseline scope

Artifact-Version: 1

## Executive summary

The sync configuration and its acknowledged file baseline could disagree. Switching from course-folder sync to ordinary WebDAV could move unchanged local files to sync trash.

## Summary

An isolated NAS fixture reproduced two effects. Updating settings while a receipt was publishing attached the old round's status to the new connection. Switching protocols at the same NAS collection left the course-folder baseline in place, so the ordinary WebDAV engine classified two local files as removed remotely.

## Timeline

On 2026-11-30, deterministic tests paused a WebDAV manifest write and reproduced the protocol switch using two synthetic course files in a temporary working directory.

## Root cause

Plain WebDAV settings and disconnect bypassed the operation gate. The reset predicate compared address, collection and account. Both protocols could use the same tuple while recording different file inventories.

## Guardrails

- [Transport regressions](../../daemon/internal/datasync/datasync_test.go) hold a real WebDAV manifest publication open and verify connection isolation. A separate test switches to plain WebDAV at the same collection and checks the working bytes.
- [Registered handler regression](../../daemon/internal/server/folder_integration_test.go) checks that disconnect reports an HTTP conflict during an active operation.
- [Connection lifecycle contract](../decisions/0070-serialize-sync-connection-changes.md) assigns configuration and baseline publication to one gate.
