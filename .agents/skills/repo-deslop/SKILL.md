---
name: repo-deslop
description: Use for periodic behavior-preserving cleanup of redundant wrappers, defensive layers and comments identified through the repository entropy probe
---

# Subtractive cleanup

## Phase 1 — Read-only inventory

Run `node scripts/check-entropy.mjs`. Inspect the reported locations, callers, contracts and tests. Check dynamic entry points, platform variants and test-only uses before proposing removal. Treat each finding as a lead.

1. **Single-caller pass-throughs.** Trace helpers and classes that merely forward arguments. Propose inlining at the sole call site when no domain rule, lifecycle or boundary would be lost.
2. **Nested defensive code.** Trace redundant catches and nil or type fallbacks to the invariant that makes them unreachable. Preserve validation and error handling at real input, I/O and trust boundaries. Escalate any change to observable failure behavior separately.
3. **Restatement and apology comments.** Remove narration of the next line and defenses of a past diff. Keep the reasons behind non-obvious domain constraints, source attribution and required notices.

Present a numbered table with evidence for each recommendation.

| No. | File and line | Target construct | Evidence and verification | Estimated net lines removed |
| ---: | --- | --- | --- | ---: |

**Stop and wait for human confirmation** unless the user explicitly pre-authorized execution for a named scope. Stay within that scope.

## Phase 2 — One small pull request

- Touch at most 10 files, including tests and baseline changes. Add zero features and change no behavior. Keep existing regression guarantees.
- Rerun the probe. Lower the corresponding count in `scripts/architecture/entropy-baseline.json` when weak types decrease. Run `node scripts/check-entropy.mjs --check`.
- Verify a strictly negative net line diff with `git diff -M --shortstat`. Account for new files and isolate unrelated working-tree edits. Split or drop a proposal that misses the budget.
- Run `node scripts/run-gates.mjs` and the full module suites from [AGENTS.md](../../../AGENTS.md#commands). Report the accepted items, net reduction, behavioral evidence and test results.
