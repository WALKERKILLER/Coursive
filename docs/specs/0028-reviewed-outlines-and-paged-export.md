# Reviewed outlines and paged study-note export

Artifact-Version: 1
Status: Superseded by 0027
Approved-By: maintainer (WALKERKILLER) through the settled decisions of [epic 18](https://github.com/WALKERKILLER/Coursive/issues/18) and sub-issues 23–25, with the explicit request to implement them on 2026-11-07; the pull request review confirms this record.

## Intent
Review a cited outline before saving it as a note.

## Contract
[Grounded answers](0027-grounded-canvas-answers.md) and the [tool registry](0052-tool-registry.md) govern new requests. Saved proposals remain readable in their original conversation.

## Plan
Convert archived proposals into conversation turns during upgrade.

## Verification
Open a saved proposal and its lecture note after upgrade. Check citations and unresolved marks.

## Evidence
[Archived proposal upgrade test](../../daemon/internal/upgrade/stage_test.go)
