# Device links

Artifact-Version: 1
Status: Approved
Approved-By: maintainer, explicit approval of 2026-12-30; self-hosted relay on a server or Cloudflare, explicit request of 2026-12-31

## Intent

A learner pairs a phone, tablet or second computer once and then stops thinking about the connection. Each device keeps its own complete library and works offline. Paired devices find each other again after an address change, show which edits have arrived, continue the same study position, and let a phone start work or answer a question on the computer.

The [replication contract](0051-replication-v5.md) and [live study](0056-live-study.md) move library data between replicas. They leave four gaps. A pairing code names one address, so a learner chooses an interface and re-enters a connection after the address changes. The dialog draws a QR code that the app cannot scan. Every client redeems the same host token, so one lost device cannot be revoked alone. The event stream discards messages for a slow subscriber without telling it.

Non-goals: a hosted account, mirrored screens, a thin client without a library, sharing a library between owners, and publication of presence or device authority through sync.

## Contract

### Two planes

- The **data plane** is replication v5. Every durable change reaches another device through it, including the results of remote work.
- The **control plane** is a device link. It carries wakeups, presence, handoff, approvals and capability requests. It never carries a library write outside a capability and never advances a sync cursor.

The local daemon owns every link. The app and the assistant host speak only to their local daemon. A remote peer never receives the daemon owner token, the host key or a general proxy to the local HTTP API.

### Identity and pairing

- Each installation holds one device key and certificate under its private data directory. Backups, sync and copied libraries exclude them. The peer record holds a device ID, name, platform, certificate digest, grants, address candidates and last contact. It stays on the device that stores it.
- An invitation is one QR code and one short link. It carries a version, all current address candidates, the certificate digest and a single-use code valid for five minutes. The app scans it on devices with a camera and accepts paste elsewhere.
- The joining device proves the code over TLS that pins the certificate in the invitation, and enrols its own certificate. The inviting device shows the name and platform and asks its owner to accept and select grants. Every later session requires both certificates.
- Pairing a device and joining its library are separate confirmations. A foreign library keeps the [staged join](../decisions/0137-live-library-join.md).
- Removing a device closes its sessions immediately and refuses its certificate. Other peers keep working. The learner is told that files already copied to the removed device remain there.

### Reaching a peer

- Peers exchange address candidates while connected: LAN addresses, USB loopback, overlay-network or manual addresses, and an optional relay route. A connection attempt races direct candidates and starts the relay after a short delay. The certificate identifies the peer. The address never does.
- A relayed session keeps probing for a direct path after a network change, on resume and with bounded backoff. Traffic in progress does not cancel the probe, and an active VPN does not disqualify a local address. Migration drains requests on the old path.
- Heartbeats detect a dead path within 30 seconds. Every request has a deadline.
- One device ID has one active session per peer. A duplicate installation receives `replaced` and stops redialing until its owner chooses which copy keeps the identity.
- The relay forwards the same mutually authenticated TLS bytes between two outbound connections. It sees routing identifiers, timing, sizes and network addresses. It cannot read or alter content. It holds no queue, library object or device certificate.
- The relay is off by default and self-hosted, on a server or in the owner's Cloudflare account ([tutorial](../tutorials/self-hosted-relay.md), [protocol](../reference/relay-protocol.md)). A computer that uses one gives its address to paired devices and in invitations, so a phone needs no setup. The relay key stays on the computer and is never returned by the API. A connection that arrives through a relay never reaches the shared-token host.
- A public relay for devices without their own is intended after the self-hosted one. It speaks the same protocol. Admission, quotas, cost and its privacy notice need their own approved spec first.

### Grants

| Grant | Allows | Default at pairing |
| --- | --- | --- |
| `sync` | Replication v5 over the link | On after the library join |
| `presence` | Last canvas or lecture position, handoff | On |
| `approve` | Answer pending cards of the other device | Off |
| `run` | Request capabilities listed as remote | Off |

A remote approval names the card and the digest of its operation. A changed, answered or expired card refuses it. No grant permits a peer to change trust policy, approval mode, pairings, credentials, provider sign-in or remembered cloud consent. These stay on the device they affect.

### Handoff

- Presence holds device, canvas or lecture, position, camera, age and the newest changes of the canvas. It is held in memory, expires, and is excluded from files, logs and sync. The learner can turn it off per device.
- **Continue here** waits for the revision that the other device reported. If it has not arrived, the app names the device and offers to open the version already present. Two devices may keep the same canvas open. Concurrent edits follow replication v5.

### Remote work

- A request carries a stable `request_id`, capability, target, arguments and expiry. The executing device resolves its own grants and policy through the [capability gateway](0061-capability-gateway.md). Repeating an ID returns the recorded outcome.
- `accepted` means that the executor stored the request. A lost reply is `unknown` and is resolved by reading the ID, never by a new request.
- A request for an unreachable device waits visibly on the requesting device until its expiry. The learner can cancel it. An expired request never runs.
- The requesting device reports completion only after the resulting files arrive through sync.
- The first remote capability is `download.start` for slides and transcripts, whose files sync. The executing device runs what its own download button runs, with its own sign-ins, transcription settings and storage. Video stays out because it does not sync by default.
- A request expires after 24 hours unless the other device stored it before. Removing a request that was sent takes it off the list and does not stop the work there. After the grant ends, a device can still read the outcome of its earlier requests.

### Events

Each event carries the daemon run ID and a sequence. A client resumes with its last sequence. The daemon replays from a bounded buffer or sends `resync` when the gap exceeds it, the run changed or the subscriber fell behind. `resync` refreshes affected readers and preserves the current view and unsaved edits. A device publishes a setting only when its learner changes it, never in response to receiving a different value.

### Interface

One Devices page replaces the separate host and join controls. Each device shows one state: up to date, syncing with a remaining count, offline with the number of edits waiting, or needs attention with one action. Transport names, ports, certificate digests and cursors appear only under details.

### Compatibility

Existing shared-token connections continue until the learner pairs the device again. The host then rotates the shared token once no unpaired client depends on it, after a confirmation that names the devices last seen using it. Folder and WebDAV transports are unchanged.

## Plan

1. Sequence events and add `resync` with no link dependency.
2. Add device identity, invitations, per-device revocation, candidate racing and the Devices page. Carry replication v5 over the link.
3. Add presence and handoff, then remote approval and remote capabilities.
4. Add the relay mode and re-probing. Consider push delivery separately because it needs a third-party service.

Desktop devices accept connections first. Android and iPadOS dial out and accept them only while the operating system keeps the app running. Mutual TLS over a relayed stream uses the Go standard library. Prove HTTP/2 over that stream on every platform before step 2 fixes the wire format.

## Verification

- Fill and stall an event subscriber, restart the daemon and drop the connection between two events. The reader converges without losing an unsaved edit.
- Pair three daemons, remove one and confirm that only it is refused. Reject an expired, reused or altered invitation, an unknown certificate and a peer that presents the shared token on a control route.
- Change the host address, sleep and resume both ends, and switch from relay to LAN during an upload. Edits arrive once. Measure time to reconnect and time from save to visible against a recorded baseline before setting targets.
- Clone a data directory and start both copies. Neither enters a reconnect loop.
- Cut the link before and after acceptance of a remote request. The operation runs at most once and the requester reads the true outcome.
- Capture relay traffic in a test and confirm that names, paths, titles and content are absent.
- Exercise pairing, camera permission, background suspension and local-network permission on real Android and iPadOS devices.

## Evidence

Transport for step 2: [a test](../../daemon/internal/cloudsync/relay_test.go) runs HTTP/2 with a certificate on each side through a relay that both devices dialed. An unknown certificate is refused, and the relayed bytes contain no path, content or certificate. TLS does show the relay the server name, so a link must use the same fixed name for every device. The test runs on Linux in every change, and on Windows, macOS and an Android emulator when the transport changes. iPadOS is not covered.

Identity, invitations, enrolment and removal: [node tests](../../daemon/internal/devicelink/node_test.go) pair three devices and remove one, refuse a used, expired or altered invitation, an unknown certificate and a token client on a link route, and find a device again after a restart at another address. No route or page uses them yet. The shared-token host now listens on the same port. Paired by hand on Linux, a daemon built before this change and one built after it sync in both roles.

Replication over the link: [a test](../../daemon/internal/datasync/link_test.go) moves a client from the shared token to its certificate without a second first sync, refuses a device without the `sync` grant, and names a removed and an unreachable device.

Devices page: [app tests](../../app/test/devices_page_test.dart) cover the code, the request, joining a library, replacing another connection, one state per device and removal. Two real daemons on Linux were paired through the owner routes: both directions, an edit made while the computer was off, a restart and removal. While the host has not yet published its library, a paired client waits, because it would otherwise publish its own as the shared one.

Shared token: [a test](../../daemon/internal/datasync/link_test.go) lists the devices that still use it, drops one from the list once it syncs with its certificate, and replaces the token. The paired device keeps syncing. The other one is told to pair again, also after a restart. The Devices page shows the list and names those devices before it turns the token off. A computer that never handed the token out shows nothing.

Copied data: [a test](../../daemon/internal/devicelink/node_test.go) starts two copies of one device. The peer serves the newer one. The earlier one stops calling, says so on the Devices page and works again once its owner chooses it. Restarts are not mistaken for copies. A copy cannot become a device of its own yet, and two copies of the computer that shares the library are not told apart.

Known gaps: without a relay, a device that is away while the computer's only address changes cannot learn the new one and has to scan again. A device learns of a new or changed relay only while it is connected, so one paired earlier has to meet the computer once first. The number of changed items waiting for an offline device appears only on the device that syncs with it, not yet on the computer that shares the library. An app from before this change does not name itself, so the shared-token list shows its address, and devices on a USB cable appear as one. The camera, USB and background behaviour have not been tried on real devices.

The rest is pending.

Presence and handoff: [node tests](../../daemon/internal/devicelink/presence_test.go) trade places only with the grant, take them back when it ends, expire them and refuse malformed ones. [A server test](../../daemon/internal/server/places_test.go) follows a canvas between two libraries: offered as not arrived after an edit, as arrived after the sync, and not at all once the other device was used later. Between two daemons on one Linux machine, an edit counted as arrived 260 ms after its save. [Page tests](../../app/test/continue_elsewhere_test.dart) cover the card on Home and the wait. Two real devices were not tried. A place is lost when the daemon restarts.

Remote approval: a device with the `approve` grant keeps one request open and learns of a new card at once (55 ms between two daemons on one Linux machine). [Tests](../../daemon/internal/server/remote_cards_test.go) refuse an answer without the grant, with another digest, to an answered or expired card, and to cloud consent, which stays on the device that uploads. An answer never changes what the device trusts, and the audit names the device that gave it. Cards that the resident assistant left in a conversation in the last day appear the same way ([host tests](../../agent/src/card-routes.test.mjs)). A card whose effect is carried out by the app, such as a display setting, can only be declined from another device.

Remote work: a device with the `run` grant hands over downloads. [Tests](../../daemon/internal/server/remote_work_test.go) refuse a request without the grant, a capability that is not remote, other arguments under a used ID and an expired request; keep one job when an answer is lost, a request never arrived or an ID repeats; and report completion only after real replication brought the transcript. Between two daemons on one Linux machine a request reached the computer in 52 ms. One made while the computer was off waited visibly and ran once after its return, 38 seconds later because of the reconnect backoff. The app offers the device in the download sheet and lists each request in Downloads ([app tests](../../app/test/remote_work_test.dart)). A download that succeeds against a real course source, and two physical devices, have not been tried.

Relay: [the same tests](../../daemon/internal/relay/relay_test.go) pass against the server, its Docker image and the Worker on Cloudflare's local runtime. They cover both directions beyond the window, a slow reader, a wrong key or secret, a taken room and a relay that misbehaves. [Link tests](../../daemon/internal/devicelink/route_test.go) pair through a relay, keep a request that is under way while the link moves to a direct path, refuse the shared token, and keep the previous relay when a new one does not work. Two daemons on one Linux machine without a route between them paired and joined a library through the relay in 2 s, and an edit crossed in 0.4 s. After a route opened, the link moved to it at the next look, 20 s after the last one. It returned to the relay at once when the route closed. Looks for a direct path slow down to one in five minutes. The Worker has not run in a Cloudflare account, the deploy button has not been tried, and no two physical devices have used a relay.

Reconnecting: attempts slow down to one a minute, and start over when the app comes back, the learner syncs or hands over work, this device joins another network or a computer ends its sleep. With two daemons on one Linux machine and the computer back after an absence, an app that resumed had the link in 1.0 s and a changed network in 3.5 s. Without a signal it took more than 30 s. Sleep has not been tried on a real computer.
