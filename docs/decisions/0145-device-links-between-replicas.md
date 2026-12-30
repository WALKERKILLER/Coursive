# Link complete replicas instead of controlling one host

## Status

Proposed

Class: architecture

## Context and Problem Statement

Learners want several devices to feel like one workspace. Alma reaches that by treating a desktop as the host and phones as clients through an end-to-end encrypted relay. Every Coursive device already runs a daemon with a complete library, because study continues offline and handwriting cannot wait for a network. The question is how devices should cooperate, and what secures a connection that may cross an untrusted relay.

## Decision Drivers

- Keep offline study and the replication v5 conflict rules.
- Give each device its own identity, grants and revocation.
- Use one protocol over LAN, USB, overlay networks and a relay.
- Avoid a new cryptographic protocol and a required account.

## Considered Options

1. Make other devices thin clients of a desktop host.
2. Extend replication with messages for presence, approvals and commands.
3. Add a control link between complete replicas, secured by mutual TLS on every path.
4. As option 3, with an application-level encrypted channel modelled on Alma's relay handshake.

## Decision Outcome

Choose option 3. Replication remains the only path for durable library data. A link between two daemons carries wakeups, presence, handoff, approvals and capability requests. Both ends pin the other device's certificate. A relay forwards the TLS stream without terminating it, so its operator sees routing data and traffic volume but no content.

Adopt these lessons from Alma: address candidates raced in parallel, continued probing for a direct path while relayed, a `replaced` state that ends a reconnect contest, heartbeats and acknowledged requests, and publishing a setting only after a local choice.

## Pros and Cons of the Options

- Thin clients have one source of truth and little storage. They fail without the host and would discard the offline library.
- Commands inside replication reuse one transport. Ephemeral presence would become durable history, and a request could run long after it was relevant.
- A control link adds a second plane and an identity store. It keeps failures separate: study and sync continue when the link is unavailable.
- An application-level channel works where a client lacks a TLS socket, such as a browser. Coursive clients reach the network through a Go daemon on every platform, so it would add protocol code without that benefit.

## Links

- [Device link contract](../specs/0060-device-links.md)
- [Replication contract](../specs/0051-replication-v5.md) and [live library join](0137-live-library-join.md)
- Alma at the reviewed revision, MIT: [relay encryption](https://github.com/yetone/alma/blob/95894901c6fb24366683bb98f5c90a8e99a6aba4/shared/lib/relayE2E/crypto.ts), [pairing takeover](https://github.com/yetone/alma/blob/95894901c6fb24366683bb98f5c90a8e99a6aba4/postmortem/266-mobile-relay-pairing-takeover-war.md), [send reliability](https://github.com/yetone/alma/blob/95894901c6fb24366683bb98f5c90a8e99a6aba4/postmortem/269-mobile-relay-send-reliability.md), [LAN discovery](https://github.com/yetone/alma/blob/95894901c6fb24366683bb98f5c90a8e99a6aba4/postmortem/298-ios-relay-lan-discovery.md), [competing settings](https://github.com/yetone/alma/blob/95894901c6fb24366683bb98f5c90a8e99a6aba4/postmortem/714-two-clients-each-insisted-on-their-effort.md)
- [Alma relay protocol](https://github.com/yetone/alma-relay/blob/main/docs/PROTOCOL.md)
