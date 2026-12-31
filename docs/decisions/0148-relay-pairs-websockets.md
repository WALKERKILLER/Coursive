# Relay encrypted bytes over paired WebSockets

## Status

Proposed

Class: architecture

## Context and Problem Statement

[Device links](0145-device-links-between-replicas.md) carry mutual TLS on every path, including through a relay that cannot read it. The relay has to run on an ordinary server and as a one-click deployment in a learner's Cloudflare account, and later as a public service. Workers accept WebSocket and HTTP, cannot slow a sender down, and bill the time an object is awake.

## Decision Drivers

- One protocol for every place where a relay runs.
- Keep content, device identity and accounts away from the relay.
- Bound memory without backpressure, and let an idle relay sleep.
- Little code in each relay, and the same tests for all.

## Considered Options

1. A raw TCP or QUIC relay.
2. One WebSocket per device that carries many numbered streams.
3. One waiting WebSocket per host, and a pair of WebSockets for each connection.
4. A relay that understands HTTP requests, as Alma's does.

## Decision Outcome

Choose option 3. A host waits on one WebSocket. For each guest it opens another, and the relay copies messages between the two. The link inside is the TLS stream that a direct connection carries, so the daemon serves it with the same code. The devices keep a window of 1 MiB themselves. A room is the digest of a secret that only its host has, so the relay checks a claim without storage.

The daemon uses `github.com/coder/websocket` (ISC, no dependencies). `golang.org/x/net/websocket` lacks close codes, contexts and proxy support.

## Pros and Cons of the Options

- A TCP or QUIC relay has the least overhead. It cannot run on Workers and needs an open port and its own certificate handling.
- Numbered streams use one connection. They repeat the multiplexing that HTTP/2 does inside TLS, and one slow stream needs separate accounting in the relay.
- Paired WebSockets cost one more connection per meeting and a round trip to open it. The relay stays a copy loop.
- A relay that understands requests can limit and route by path. It needs an encryption layer of its own, because TLS between devices would hide the requests from it.

## Links

- [Relay protocol](../reference/relay-protocol.md) and [device link contract](../specs/0060-device-links.md)
- [Alma's relay](https://github.com/yetone/alma-relay), MIT, for the deployment model: a key for hosts, an address in the pairing code, Docker or Workers. No code is taken from it.
- [WebSockets in Durable Objects](https://developers.cloudflare.com/durable-objects/best-practices/websockets/), [when an object sleeps](https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/) and [what is billed](https://developers.cloudflare.com/durable-objects/platform/pricing/)
