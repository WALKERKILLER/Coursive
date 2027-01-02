# Project space ownership over stable asset IDs

## Status
Superseded by [0126](0126-native-spaces.md)
Class: architecture

## Context and Problem Statement
Assets needed owners without breaking links.

## Decision Drivers
Stable identity and rollback.

## Considered Options
Move files or infer ownership from existing identities.

## Decision Outcome
An overlay recorded exceptions to inferred ownership.

## Pros and Cons of the Options
Moving files broke relative paths on partially synced devices. Projection preserved paths but required resolving ownership on each listing.

## Links
[Ownership contract](../specs/0043-space-ownership.md)
