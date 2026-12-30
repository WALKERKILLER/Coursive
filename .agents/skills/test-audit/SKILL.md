---
name: test-audit
description: Use when auditing bloated or AI-generated tests for redundant evidence, implementation coupling and safe consolidation
---

# Audit test value

Preserve every behavioral, security, concurrency and regression guarantee. Judge a test by the real fault it detects, regardless of who wrote it. Follow [the evidence rules](../../../docs/testing.md#evidence-rules).

## Inventory first

Start read-only. Read the owning contract, the production path and the tests that exercise it. Report one row per candidate before editing.

| File | Test name | Lines | Fault-discrimination score | Subsuming test and shared fault | Keep, fold or delete |
| --- | --- | ---: | --- | --- | --- |

Score 2 for a unique observable failure, 1 for a failure demonstrated elsewhere and 0 for no demonstrated behavioral fault. Mark uncertainty as unknown and keep the test until resolved.

- **Keep** unique boundaries, recovery paths and reproductions of escaped failures. Never delete security tests for zip-slip, SSRF, path containment or vault sealing, race and concurrency invariants, cross-stack contract parity, or guards against canvas, ink or sync data loss.
- **Fold** identical equivalence classes into the existing table or integration test. Preserve distinct inputs, fault checks and useful failure messages.
- **Delete** a test only after verification. Candidates mirror private helpers or literal constants, mock the unit itself and assert mock order alone, duplicate existing evidence, or fail on behavior-preserving refactors without detecting a real fault.

## Verify sensitivity and consolidate

1. Establish a green baseline. For each candidate, name a plausible fault and the observable consequence. Use a known failing revision's reproduction or introduce a small reversible fault locally. Run the candidate and its proposed replacement against the same fault. Confirm the retained test fails for the right reason. Undo only your temporary fault and confirm green.
2. Keep any test whose guarantee you cannot account for. When authorized, consolidate one small group at a time and rerun its focused tests. Check the diff for lost assertions and leftover fault injections.
3. Run `(cd daemon && go test -count=1 -race ./...)`, `(cd agent && npm test)`, `(cd app && flutter test)` and `node scripts/run-gates.mjs`. Report the preserved fault evidence, removed duplication and any unverified risk.
