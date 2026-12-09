# Embed the daemon and assistant runtime in the iPad application

## Status

Proposed

Class: architecture

## Context and Problem Statement

The desktop launcher supervises executable children. An iPad installation must provide the same local workspace, including offline access to learning materials, within the application sandbox.

## Decision Drivers

Preserve the library and synchronization protocol, keep credentials local, share assistant behavior, and allow the system to suspend the application.

## Considered Options

1. Connect to a daemon on a paired computer.
2. Maintain a separate Swift study backend and assistant.
3. Link the Go backend into Runner and load the shared assistant bundle into a private WebKit view.

## Decision Outcome

Choose the embedded backend. A c-archive exposes the daemon lifecycle and publishes an authenticated ephemeral loopback endpoint. Platform providers supply PDFKit and AVFoundation operations. A security-scoped bookmark grants access to the external sync folder while the shared engine retains responsibility for content and conflict resolution. WebKit runs the packaged JavaScript and WebAssembly with a bounded host storage interface. The runner owns the view lifecycle and can recreate it after process termination.

The native settings controller authorizes model destinations and credentials together. The daemon seals that record outside WebKit storage and substitutes the credential only for a matching provider reference and origin. On upgrading an earlier iPad build, re-enter the provider key and confirm its endpoint in Settings. The app excludes its private data directory from device backups at every startup.

## Pros and Cons of the Options

Pairing reuses the desktop runtime but requires another machine. A Swift backend can use native services directly but duplicates the data model and assistant rules. Embedding preserves those rules and requires explicit adapters for file access, transport, media processing and WebKit recovery. Providers that require child processes remain unavailable on iPad.

## Links

- [Standalone iPadOS workspace](../specs/draft-ipados-standalone.md)
- [Full-library synchronization](0104-full-library-sync.md)
