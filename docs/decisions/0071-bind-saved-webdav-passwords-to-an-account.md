# Bind saved WebDAV passwords to an account

## Status

Accepted

Class: architecture

## Context and Problem Statement

WebDAV configuration and folder preview receive an optional password. Reusing the last saved password before resolving the destination can send it to an unrelated service or account.

## Decision Drivers

Keep one credential rule in the daemon. Let users change collections within the same account. Preserve unauthenticated connections and explicit password clearing.

## Considered Options

- Reuse the last password for every settings request that omits it.
- Match the normalized base address and account before reusing a password.
- Require the user to enter a password for every preview and save.

## Decision Outcome

Ordinary WebDAV setup, NAS folder setup and folder preview use the same credential resolver. A supplied password takes precedence, including an explicit empty string. An omitted or null value can use a saved password only for the same base address and account.

## Pros and Cons of the Options

An unconditional fallback treats credentials as a connection preference with no owner. Requiring re-entry every time interrupts safe edits within an account. Matching the saved owner permits those edits and protects each new address and account from receiving a previous password.

## Links

- [Account credential contract](../specs/0014-data-sync-and-backup.md)
- [Credential selection](../../daemon/internal/datasync/service.go)
- [Authentication regressions](../../daemon/internal/datasync/credentials_test.go)
