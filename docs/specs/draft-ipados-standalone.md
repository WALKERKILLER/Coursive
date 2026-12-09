# Standalone iPadOS workspace

Artifact-Version: 1
Status: Draft

## Intent

An iPad opens the same course library, study canvas and resident assistant as the other clients using only its installed application and local storage. A network connection is needed for the services a user chooses, including remote model inference and exchange.

## Contract

The native runner starts one Go daemon inside the application, listens on the IPv4 loopback interface at an ephemeral port, and passes its authenticated connection to Flutter. Documents/Coursive is visible in Files. Application Support/coursive owns device credentials, the seal key, local assistant state and sync baselines. A failed start returns an error to the UI. Repeated starts reuse the live instance. Stop waits for shutdown before another instance opens the database.

PDFKit imports and renders pages with the study canvas limits, normalized word rectangles and UTF-16 offsets. Docked reading uses the mobile working-copy and revision checks for search and ink. AVFoundation probes media, samples video frames and exports mono 16 kHz audio. Capabilities requiring an executable child report their availability at the platform boundary.

A user can select a Files folder, including an iCloud Drive folder. Store the bookmark on the device. Resolve and hold security-scoped access for folder operations and prompt for reauthorization when access expires. Both folder exchange and WebDAV use the [same device manifests](0023-course-folder-sync.md). Flush when leaving the canvas or entering the background. On resume verify daemon health, resume pending transfers and refresh open documents.

The assistant runs the bundled shared JavaScript host in an application-owned WebKit view. Keep host credentials out of plugin content. Private persistence is authenticated, rooted and atomic. Model streams, approval events and cancellations retain their existing protocol. A terminated content process must reconnect without losing persisted conversations or replaying unapproved writes.

## Plan

Deliver the daemon, native services, folder access and unsigned application package first. After its cloud build succeeds, package the shared assistant and its transport in the same application.

## Verification

Run the repository gates, daemon race suite, assistant suite and Flutter analysis and tests. On a macOS runner, build the device archive and Flutter runner, verify the bundle contents and publish the unsigned IPA. Exercise folder reauthorization, suspended transfers, split-screen Pencil input and assistant recovery on a signed iPad installation.

## Evidence

The local bootstrap restart and scoped-folder lease tests exercise the shared daemon lifecycle. Flutter channel coverage checks the embedded connection. On macOS, a PDFKit round trip retained the source digest, title and margin across two writes. AVFoundation decoded a generated stereo movie from an APFS clone of the checked descriptor, extracted a frame and wrote 16 kHz mono PCM. The first [device build](https://github.com/WALKERKILLER/Coursive/actions/runs/48259659618) produced an arm64 unsigned IPA with an iPad-only device family.

The assistant build lowers asynchronous continuations to preserve the shared host’s scheduled credential scope. At launch the app loads a private, nonpersistent WebKit document and passes its credentials to the bundled worker. The loopback tunnel carries existing host requests, SSE chunks and cancellation. File access uses daemon-owned roots, and approved library writes still use the shared daemon API. WebKit relays configured model requests through the daemon to support endpoints without browser CORS headers. The QuickJS worker uses the packaged WASM. Desktop CLI providers and separately installed executable JavaScript plugins are unavailable on iPadOS. The minimum system version is 17 so the app can keep its foreground assistant view scheduled.

A macOS WebKit fixture uses a fresh sandbox, streams four model wire formats from a loopback fixture, reads a complete chat over SSE, executes a QuickJS calculation and reopens the conversation after host termination. Signed iPad testing remains open for Pencil input, iCloud reauthorization, Split View and background transfer deadlines.
