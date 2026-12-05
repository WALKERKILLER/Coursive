# Dual-license the Coursive core

## Status

Accepted
Class: process

## Context and Problem Statement

A service operator can run a modified Coursive for remote users without distributing a copy. The maintainers also need a way to license the core for proprietary distribution, including through the App Store.

## Decision Drivers

- Give remote users access to the corresponding source of a modified service.
- Secure the rights needed to offer separate commercial terms.

## Considered Options

- Retain the public license in [decision 0097](0097-license-the-project-under-gpl-3-0-only.md).
- Adopt AGPL-3.0-only as the sole license.
- Offer AGPL-3.0-only and a separate commercial license.

## Decision Outcome

Offer the Coursive core and bundled Socratic plugin under AGPL-3.0-only or a separate commercial license. The [README](../../README.md#license) gives the commercial contact and grant for new contributions. The [plugin template and examples](../../agent/plugins/README.md) use MIT.

Existing grants remain in effect. Before offering an existing contribution under different terms, verify permission from its rightsholders or an existing license that permits the use. Third-party components retain their own licenses and notices.

## Pros and Cons of the Options

The earlier license covers distribution. AGPL section 13 also requires operators of modified versions to offer corresponding source to users interacting with those versions over a network. A separate commercial license permits additional distribution terms and requires the maintainers to verify that they hold the necessary rights.

## Links

- [GNU Affero General Public License, section 13](https://www.gnu.org/licenses/agpl-3.0.html#section13)
- [GNU guidance on dual licensing](https://savannah.gnu.org/maintenance/DualLicensing/)
