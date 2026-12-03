# Core materials and device sync

Artifact-Version: 1
Status: Approved
Approved-By: local deployment owner, explicit product decision on 2026-12-03

## Intent

Use the canvas and course folder for local study. Retire the built-in Notion connection and Obsidian exporter. A future external integration can be delivered as a plugin.

## Contract

The app exposes its library location, folder templates, local folder sync, WebDAV, source plugins, assignments, bulk downloads, and local course creation. The daemon keeps publishing changes for device sync. Existing external vault contents, remote pages, local originals, source credentials and plugin settings remain owned by the user. Removing an integration sends no network or cleanup requests.

## Plan

Remove the dedicated settings screens, service routes, background exporters and dead localization entries. Keep the rooted regular-file checks for the course image reader. Replace duplicate materials screens with the current folder and canvas routes.

## Verification

Exercise original course files and device-sync notifications in temporary libraries. Check that retired routes and settings are absent, supported routes still work and the protected modules pass their test suites.

## Evidence

Implementation tracked in the [convergence log](../architecture-convergence-log.md).
