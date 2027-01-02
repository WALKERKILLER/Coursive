# A learning platform read through an institution's sign-in session

## Status
Deprecated
Class: architecture

## Context and Problem Statement
Institutional sign-in varies by platform.

## Decision Drivers
Keep the core independent of institutions.

## Considered Options
Core adapter or source plugin.

## Decision Outcome
The source plugin owns sign-in.

## Pros and Cons of the Options
A core adapter would tie the core to institution-specific sign-in rules. The plugin keeps those rules with the platform code.

## Links
[Source-provider contract](../specs/0024-source-provider-plugins.md)
