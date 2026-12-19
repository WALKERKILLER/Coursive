# DataSync v5 publication and concurrent editing

Artifact-Version: 1
Status: Approved
Approved-By: maintainer & co-founder explicit architecture approval (2026-12-18)

## Intent

Replicate an upgraded library without turning offline edits into deletions or waiting on the network to save.

## Contract

Allow only portable Space graph records, portable profile and agent data. Exclude staging, backups, journals, caches, secrets and both databases. Validate ownership and references before apply. Keep library.json, devices/<hex>.json and objects/<hash>. Version 5 carries migrationEpoch, mappingDigest and bootstrapManifest. Upload and read back immutable objects, mapping and bootstrap manifest by hash before conditionally publishing library.json last. A losing publisher validates the winner and joins the same lineage.

Probe read-only before upgrade. Reject lineage or mapping mismatches. Translate baseline paths and clocks, compute the offline delta against the old baseline and merge with the verified bootstrap in a shadow. Switch locally before publishing the joining device manifest. Never infer deletion from a path rename.

Singleflight rounds capture generation, baseline, revisions and stable content handles. Hash, transfer and verify without business locks. Compare-and-swap each entity against its captured revision in a short commit. A changed entity stays dirty for the next merge. Fence configure, disconnect and restore against transport. Ordinary writes during sync must succeed.

## Plan

Separate migration coordination from ordinary sync. Share graph validation and revision checks across transports.

## Verification

Race two publishers and an offline editor against a v5 remote. Interrupt before marker publication. Stall transport for ten seconds and require all canvas, conversation, material, profile, task and session writes to complete under 200 ms without loss or busy responses.

## Evidence

[WebDAV fault tests](../../daemon/internal/datasync/webdav_chaos_test.go) exercise failed uploads, object read-back during concurrent writes, cancellation and unknown-length readers. [Bootstrap publication tests](../../daemon/internal/datasync/bootstrap_publication_test.go) cover competing publishers, marker rewrites and restart after interruption.

[Canvas response tests](../../daemon/internal/canvasfiles/responses_test.go) check offline answer edits and deletion, including a concurrent move by a client that omits the answer field.
