# Give unattended assistant runs a separate daemon credential

## Status
Accepted

Class: architecture

## Context and Problem Statement
A timed run and an interactive chat can execute tools concurrently in one assistant host. A scheduled canvas skill also calls the daemon directly. A tool name or stored task grant alone cannot establish who is making a request at the HTTP boundary.

## Decision Drivers
Preserve ordinary interactive access, support reopening old task conversations, keep accepted canvas documents under user control, and support offline task scheduling.

## Considered Options
- Issue a separate in-memory credential for scheduled calls and check the matched HTTP route in the daemon.
- Use the ordinary bearer credential with an optional scheduled-mode header.
- Rely on tool registration and the host's task grant checks.

## Decision Outcome
The daemon issues a random credential for its supervised host at startup. The host binds it to scheduled tool invocations and canvas skills across asynchronous calls. The daemon admits the reads those tools need, pending draft submission, and ephemeral reading events. The user reviews a submitted draft using the ordinary application session. The scheduler and session bookkeeping run outside the tool invocation.

## Pros and Cons of the Options
The separate credential lets the daemon reject newly added routes by default. Adding a scheduled capability requires checking its route and effects. An optional header would give an omitted header ordinary access. A host-only check cannot constrain a direct daemon call. Native code executing with full host-process privileges remains inside the trusted process boundary.

## Links
- [Scheduled assistant tasks](../specs/0003-scheduled-agent-tasks.md)
- [HTTP authorization regression](../../daemon/internal/server/scheduled_access_test.go)
