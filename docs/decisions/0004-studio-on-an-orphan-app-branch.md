# Coursive lives on an orphan `app` branch

## Status
Deprecated
Class: process

## Context and Problem Statement
Coursive shared a repository with a separate project.

## Decision Drivers
Independent checks and releases.

## Considered Options
An orphan branch, a subdirectory or a separate repository.

## Decision Outcome
The orphan branch isolated the application at the repository root.

## Pros and Cons of the Options
A subdirectory required shared CI path filters. A separate repository conflicted with the owner's request for an upstream branch. The orphan branch isolated CI but complicated merging.

## Links
[Repository migration](../migration.md) · [Current branch policy](0037-dev-branch-pre-releases-and-promoted-stable-releases.md)
