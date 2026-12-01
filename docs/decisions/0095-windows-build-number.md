# Preserve the full build identifier in Windows version strings

## Status
Accepted

Class: bug-fix

## Context and Problem Statement
Coursive uses the same build identifier for coordinated device updates. Windows reserves 16 bits for each component of the fixed file and product versions. A date-based build such as `2026120210` exceeds the fourth component.

## Decision Drivers
Keep existing release numbers comparable and let users identify the exact build on every platform. Preserve the application identifier used for in-place upgrades.

## Considered Options
Keep the full build in the version strings and cap the fourth numeric component. Alternatives were to keep its low 16 bits or to assign separate identifiers on Windows.

## Decision Outcome
Use the full Flutter version for the file and product version strings. Use the lesser of the build number and 65535 for the fourth fixed component. Preserve the first three components. Windows packaging verifies both representations in the compiled executable.

## Pros and Cons of the Options
Saturation keeps representable builds exact and avoids a numeric decrease at the boundary. Larger builds of the same semantic version share a fixed version, so exact comparisons use the strings. Keeping the low bits would reverse ordering at each wrap. A separate Windows sequence would require a mapping for each multi-device delivery.

## Links
- [Microsoft VERSIONINFO resource format](https://learn.microsoft.com/en-us/windows/win32/menurc/versioninfo-resource)
- [Windows runner version resource](../../app/windows/runner/Runner.rc)
- [Release packaging and verification](../../.github/workflows/build.yml)
