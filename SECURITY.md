# Security policy

## Reporting a vulnerability

Report vulnerabilities privately through GitHub: open the repository's **Security** tab and choose **Report a vulnerability**. Do not open a public issue, pull request or discussion for a suspected vulnerability.

Include what an attacker can do, the affected component and version, and the steps or proof of concept that show it. You will receive an acknowledgement within 7 days and an assessment within 30 days. Please allow a fix to ship before any public disclosure.

Vulnerabilities in a third-party plugin go to that plugin's author; vulnerabilities in the plugin index, the mirror list or an official plugin go to [coursive-plugins](https://github.com/WALKERKILLER/coursive-plugins/security).

## Supported versions

Coursive is pre-release software. Only the latest release or pre-release receives fixes.

## Scope

In scope:

- The local daemon's API: authentication of local clients, path handling, and anything that exposes library files or sealed credentials.
- The credential vault and every place a secret could be logged, persisted unsealed, or returned.
- Plugin installation: index signature checks, artifact hashes, consent and permission enforcement, and mirror handling.
- The assistant's write guards and approval mode.

Out of scope: vulnerabilities that require an attacker who already controls the user's account on the device, and issues in external course platforms or model providers themselves.

## Automated checks

[audit.yml](.github/workflows/audit.yml) checks reachable Go vulnerabilities, published advisories for the npm, pub and PyPI lockfiles, and the workflows themselves on pull requests that touch them and every week. The weekly run also analyzes the Go, JavaScript, Python and workflow code with CodeQL. Dart, Kotlin and Swift code is not analyzed.

An advisory that cannot be fixed yet is recorded in [osv-scanner.toml](osv-scanner.toml) with a reason and an expiry date. Workflows pin actions to a commit and downloaded build tools to a checksum; Dependabot proposes updates.
