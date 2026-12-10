# Bound workspace leases to an approval and foreground view

## Status
Proposed
Class: architecture

## Context and Problem Statement
Repeated canvas reads during a lesson should keep an approved session usable. Background polling can otherwise outlive the learner's original intent.

## Decision Drivers
Limit unattended access while preserving the result of each completed operation.

## Considered Options
Use fixed expiry, approve every call, use one idle window for all sessions, or combine idle renewal with a bounded opt-in trust window.

## Decision Outcome
Successful workspace calls renew only the current workspace key. Its 30-minute idle window ends within two hours of issuance. Explicit session trust allows a 60-minute idle window within four hours. Changing view or revoking access invalidates the grant. A failed renewal after a committed operation signals expiry alongside its successful result.

## Pros and Cons of the Options
Fixed expiry interrupts active work. Per-call approval interrupts every read. One idle window gives learners no choice for a long session. An absolute ceiling requires fresh authorization even during continuous polling.

## Links
[External MCP bridge contract](../specs/0041-external-mcp-canvas-and-material-bridge.md)
