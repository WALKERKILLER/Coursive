# Discovery and workspace authority

Artifact-Version: 1

## Executive summary

Review of the external bridge found that a metadata session could obtain workspace authority without a learner decision. Creating a closed canvas also bypassed the foreground inbox.

## Summary

The implementation used focus to identify a workspace. Focus establishes which canvas is displayed. The learner must also authorize the requesting session to use it.

## Timeline

- On 2026-12-06 the maintainer identified both authorization gaps during review of the local integration.
- The bridge separated catalog discovery, review requests and scoped content capabilities. Creation and new target selection enter the foreground review queue.

## Root cause

An empty workspace field represented discovery and also bypassed the target comparison. The attachment path treated a focused view as a grant for a new caller.

## Guardrails

[Bridge authorization tests](../../daemon/internal/server/desk_app_test.go) cover the discovery boundary, revocation and independent session budgets. The [bridge contract](../specs/0041-external-mcp-canvas-and-material-bridge.md) defines which decisions require the learner.
