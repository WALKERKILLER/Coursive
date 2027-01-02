# Personal NAS services through a local bridge

## Status
Deprecated
Class: architecture

## Context and Problem Statement
A private deployment needed a bridge to local services.

## Decision Drivers
Keep deployment details outside the core.

## Considered Options
Core bridge or source plugin.

## Decision Outcome
The integration moved to a source plugin.

## Pros and Cons of the Options
A core bridge would embed private deployment details in the application. The plugin can adapt to local services independently.

## Links
[Source-provider contract](../specs/0024-source-provider-plugins.md)
