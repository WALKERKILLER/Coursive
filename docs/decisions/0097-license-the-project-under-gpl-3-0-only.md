# License the project under GPL-3.0-only

## Status

Superseded by [0098](0098-dual-license-the-coursive-core.md)
Class: process

## Context and Problem Statement

Coursive has shipped under the MIT License since its first commit. It is now a desktop application that runs a local daemon, keeps a course library on the student's disk, embeds an assistant that writes to that library, and ships an Android build that carries PRoot and a Linux guest. A permissive license lets any derivative close its source, including a hosted variant of the same library and assistant. The project already bundles GPL-2.0 (PRoot) and LGPL-3.0 (talloc) programs as separate unmodified executables, and its own review rules forbid copying GPL/AGPL code — a rule written for a permissive project. The owner asked for the project to move to GPL-3.0-only.

## Decision Drivers

- Derivatives that ship the library and assistant stay open, including the parts a hosted fork would otherwise keep private.
- One license for the whole repository: app, daemon, assistant host and bundled plugins share a single inbound and outbound rule.
- The existing bundled programs must remain lawful to distribute inside one APK.
- The rule reviewers apply must match the license the project actually grants.

## Considered Options

- Keep MIT.
- GPL-3.0-only.
- AGPL-3.0-only.
- Apache-2.0.

## Decision Outcome

The repository, its bundled plugins and the packaging metadata are licensed under GPL-3.0-only. `LICENSE` carries the verbatim GNU GPL version 3 text, and every manifest that names a license (`agent/plugins/*/package.json`, `app/linux/packaging/nfpm.yaml`, `.repo-seed/manifest.json`) names `GPL-3.0-only`; the README badge and sentence in both languages follow.

The inbound rule changes with it: copied code must come from a project whose license is compatible with GPL-3.0, and AGPL-3.0 is excluded because combining it would make the whole work AGPL. This is recorded in `AGENTS.md`, `CONTRIBUTING.md`, the review skill and the pull request template.

Contributions made before this record were offered under MIT by their authors, and that grant stays valid for those commits; GPL-3.0-only governs the project from this change onward. PRoot (GPL-2.0) and talloc (LGPL-3.0) stay unmodified separate programs carried in the APK, which is aggregation rather than a combined work, and their notices in `app/android/workspace/NOTICE` are unchanged. Third-party assets keep their own MIT notices (`app/assets/brands/NOTICE`, `app/assets/providers/NOTICE`).

## Pros and Cons of the Options

**Keep MIT** keeps the project maximally reusable and matches the existing rule set, but it permits a closed fork of the library, the assistant and the write boundary, which is the outcome the owner wants to prevent.

**GPL-3.0-only** closes that gap for distributed derivatives and is compatible with everything the repository already bundles or depends on. It gives up permissive reuse: a downstream product that links the code must publish its source, and some commercial integrators avoid GPL. It also narrows inbound code to GPL-3.0-compatible sources.

**AGPL-3.0-only** would additionally cover a hosted service that never distributes binaries. It was not chosen: the project is a local-first desktop and Android application, the owner asked for GPL-3.0-only, and AGPL would narrow inbound compatibility further without changing what this product actually ships.

**Apache-2.0** adds an explicit patent grant and stays business-friendly, but it is still permissive, so it does not achieve the goal, and it is incompatible with GPL-2.0-only code such as the bundled PRoot if the two were ever combined more tightly than aggregation.

## Links

- [License file](../../LICENSE)
- [Project rules](../../AGENTS.md)
- [Contributing](../../CONTRIBUTING.md)
- [Review skill license hygiene](../../.agents/skills/repo-review/SKILL.md)
- [Bundled Android programs notice](../../app/android/workspace/NOTICE)
