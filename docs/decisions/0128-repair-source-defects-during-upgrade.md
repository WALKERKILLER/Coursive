# Repair source defects during the library upgrade

## Status
Accepted
Class: architecture

## Context and Problem Statement

The v5 upgrade refused a whole library for defects that the old app tolerated: a course re-added or re-synced into a second folder under the same ID, and notes citing slides that were never downloaded or lectures and files deleted since. Each refusal left the learner on a failure screen with a retry that could never succeed.

## Decision Drivers

The source stays read-only and the staged library must still pass the independent verifier. Any fix must be deterministic so verification can replay it. The learner must be able to see what changed.

## Considered Options

- Refuse the library and ask the learner to edit the old folders by hand.
- Repair a defect during inventory and planning when one result is clearly correct, record it in the ledger and status, and keep refusing anything else.

## Decision Outcome

Inventory merges course folders that share an ID into one Space and keeps every folder's source record. Planning points a link to a missing slide, lecture or courseware file at its lecture, a missing file at the Space that owned its folder, and a missing course at the personal Space. Each such link becomes a read-only alias. Verification recomputes the same repairs and rejects a ledger whose repairs differ. The repair list stays in the ledger. While the old library backup exists, the daemon reports the list, the app shows a toast once, and Settings › Data shows the list.

Conversion discrepancies, unsettled sync journals, broken anchors and unreadable records still block activation.

## Pros and Cons of the Options

Repairs change where a few old links lead and join content the learner kept apart by accident. Both are listed, and the untouched source stays in the backup. Refusing preserved every byte but left real libraries unable to upgrade at all.

## Links

- [Library switch](../specs/0050-library-switch.md)
