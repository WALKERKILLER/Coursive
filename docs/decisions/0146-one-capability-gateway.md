# Let assistants operate the app through one capability gateway

## Status

Proposed

Class: architecture

## Context and Problem Statement

An assistant should be able to do what a learner can do. Alma gives assistants a broad command line over its local server and teaches it with bundled skills. Coursive has separate assistant tools, external tools, canvas actions and plugin actions, each with its own coverage and permission checks. A choice is needed for how the whole application becomes operable without giving a model the learner's own authority.

## Decision Drivers

- Report what happened rather than what was requested.
- Decide permission from the authenticated caller, outside the model's reach.
- Cover new features without a second implementation.
- Keep undo, evidence and review.

## Considered Options

1. Expose the daemon HTTP API or a command line that holds the owner token.
2. Let assistants drive the interface with screenshots and simulated input.
3. Keep adding tools to each assistant surface.
4. Define each capability once and enforce it in the daemon, with generated surfaces for assistants, MCP, a command line and paired devices.

## Decision Outcome

Choose option 4. The daemon resolves the caller, scope, approval and receipt. Work on data runs in the daemon. Work on a visible view runs through the same action object as the app's button and returns that action's outcome. The command line is one client with an external client's authority.

## Pros and Cons of the Options

- An owner token gives immediate coverage. It also exposes credentials, trust policy and deletion, and a prompt injection would inherit them.
- Simulated input needs no integration. It competes with the learner for the pointer, breaks with layout changes and cannot provide a receipt.
- Separate tools are quick to add individually. Their coverage and permissions drift apart.
- One gateway requires classifying the existing surface first. After that a new feature becomes available to every surface with one definition and one test.

## Links

- [Capability contract](../specs/0061-capability-gateway.md)
- [Tool registry](../specs/0052-tool-registry.md), [assistant operations](../specs/0016-agent-acts.md) and [external assistant trust](0102-device-local-external-assistant-trust.md)
- Alma at the reviewed revision, MIT: [command line](https://github.com/yetone/alma/blob/95894901c6fb24366683bb98f5c90a8e99a6aba4/bin/alma) and [self-management skill](https://github.com/yetone/alma/blob/95894901c6fb24366683bb98f5c90a8e99a6aba4/electron/skills/bundled/self-management/SKILL.md)
