# Use the signed-in CLI for optional subscription inference

## Status

Proposed

Class: architecture

## Context and Problem Statement

A learner with a Google subscription can use its model through an existing CLI login. The model runs in the cloud. The CLI normally has tools that can act on the learner's computer.

## Decision Drivers

Keep the destination visible, keep login material under CLI management, and constrain a model turn to the context the learner sends.

## Considered Options

- Run a restricted CLI text session.
- Require a provider API key.
- Offer only on-device inference.

## Decision Outcome

Use a restricted CLI session when the learner chooses the subscription provider. The runtime contract defines the process and prompt boundaries. Existing API-key and on-device providers retain their separate configuration.

## Pros and Cons of the Options

A restricted CLI session reuses the subscription and keeps authentication inside the vendor's executable. The application depends on that executable enforcing its documented deny rules. API keys support direct requests but require separate provisioning and billing. On-device inference keeps content on the machine but cannot serve a cloud subscription model.

## Links

- [Assistant runtime contract](../specs/0008-assistant-runtime-setup.md)
- [Antigravity CLI permission rules](https://antigravity.google/docs/permissions/)
- [Antigravity session settings schema](https://antigravity.google/schemas/v1/settings.json)
