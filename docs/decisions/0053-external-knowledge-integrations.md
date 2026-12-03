# Retire the built-in external knowledge integrations

## Status

Accepted

Class: simplification

## Context and Problem Statement

The owner uses the local course folder, source plugins and WebDAV. The bundled Notion client and Obsidian exporter add remote-page reconciliation, filesystem export code, settings screens and background timers to the core app.

## Decision Drivers

Retain the device-sync path for local edits and preserve files already exported by the user.

## Considered Options

- Keep both services in core.
- Retire the built-in services and consider plugins if users request them.

## Decision Outcome

The owner chose retirement. Installing this build makes no changes to existing external pages, external folders or credentials. The course folder remains accessible through the app and ordinary filesystem tools.

## Pros and Cons of the Options

Bundling the integrations supplies automatic refresh of external workspaces, at the cost of maintaining their authorization, export and conflict handling. Retirement removes that maintenance and the automatic refresh. WebDAV and local folder synchronization retain their existing contracts.

## Links

- [Materials and sync contract](../specs/0037-core-materials-and-device-sync.md)
