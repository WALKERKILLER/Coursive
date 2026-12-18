# Use a Markdown-native three-tier UI Fabric instead of JSONL, standalone DSL or WebView HTML

## Status

Proposed
Class: architecture

## Context and Problem Statement

Coursive's assistant sidebar and study canvas currently render model responses primarily as static Markdown prose, LaTeX and tables via [coursive_markdown.dart](../../app/lib/widgets/coursive_markdown.dart). Existing structured view mechanisms are split across two narrow paths: closed JSON `coursive-view` blocks in [plugin_views.dart](../../app/lib/features/plugins/plugin_views.dart) (wired only in [assistant_panel.dart](../../app/lib/features/assistant/assistant_panel.dart) for plugin-declared kinds) and the Plugin Fabric `DeclarativeRenderer` in [declarative_renderer.dart](../../app/lib/features/plugins/declarative_renderer.dart) ([spec 0032](../specs/0032-ui-extension-protocol.md), [decision 0033](0033-plugin-fabric-and-ui-extension-protocol.md)), whose `chart`, `math`, `mediaRef`, `sourceRef` and `canvasGraph` nodes remain placeholders and whose nested JSON format is verbose for streaming LLM output.

Learners need ChatGPT-style interactive learning widgets (step-by-step derivations, parameter-driven formula and function plots, inline quick checks, flashcards, comparison matrices and flow diagrams) inside both the sidebar chat and persistent canvas cards, while preserving Coursive's core invariants: minimal LLM token usage, valid local-first Markdown storage, deterministic export to Obsidian and Notion, grounded citation verification ([decision 0029](0029-host-issued-evidence-markers.md)), stylus-first canvas interaction and zero arbitrary script execution.

## Decision Drivers

- Keep `StudyTurn.answer`, `StudyCard.text` and library notes valid UTF-8 CommonMark/GFM that stay readable in external Markdown tools.
- Minimize both prompt overhead and output token consumption during streaming generation.
- Support progressive rendering before a block finishes streaming, without resetting user interaction state during rebuilds.
- Separate conversational exploration in the narrow sidebar from durable, ink-annotated, zoomable study cards on the canvas without breaking UTF-16 passage anchors (`_rebaseMarkdownNotes`).
- Guarantee deterministic plain-Markdown fallback on export with zero extra LLM calls.
- Preserve host security boundaries: no model-generated HTML/JS execution, no default WebView dependency across Linux/Windows/macOS/Android/iPadOS, and unbroken literal quotation checks for `[[e:ID]]` citations.

## Considered Options

- A. Adopt Google A2UI JSONL / Vercel `json-render` JSON specifications directly as the assistant output format.
- B. Adopt a standalone compact generative UI language (such as Thesys OpenUI Lang) in place of Markdown responses.
- C. Allow the model to emit HTML/CSS/JavaScript widgets rendered in isolated WebViews (or MCP-UI / MCP Apps iframes).
- D. Introduce a Markdown-native three-tier Intelligent UI Fabric: Tier 0 zero-token standard Markdown upgrades, Tier 1 line-oriented `ui:<kind>` micro-DSL fenced blocks with a pure-Dart safe math evaluator, and Tier 2 `ui:ref` bindings reusing tool outputs and `DeclarativeRenderer`.

## Decision Outcome

Chosen option: D. Coursive keeps standard Markdown as the single durable text representation and layers a host-owned Intelligent UI Fabric on top of `CoursiveMarkdown`.

Standard Markdown constructs (callouts, `<details>`, GFM tables, checklists) upgrade automatically at zero token cost (Tier 0). High-value interactive learning widgets use compact line-oriented `ui:<kind>` fenced blocks that avoid JSON syntax noise and LaTeX double-escaping, reducing structured output tokens by roughly 60%–72% compared to equivalent JSON payloads while streaming line-by-line (Tier 1). Heavy tool-backed artifacts (`quiz`, `timeline`, plugin views) bind through single-line `ui:ref` blocks (Tier 2) and share native widgets with Spec 0032's `DeclarativeRenderer`. Surface behavior diverges explicitly by host policy (`sidebar`, `assistant`, `canvas`, `aside`, `reader`): canvas widget state persists in existing `StudyCard.responses` under `_ui.<blockHash>.<key>` so `card.text` and passage anchors never shift, stylus and pan tools retain hit-test priority, and `daemon/internal/portable` deterministically lowers `ui:*` blocks to plain Markdown on export.

This decision complements [decision 0005](0005-plugins-as-pi-extensions-with-declarative-views.md), [decision 0029](0029-host-issued-evidence-markers.md), [decision 0033](0033-plugin-fabric-and-ui-extension-protocol.md) and [decision 0106](0106-reversible-local-assistant-actions.md) without superseding them. Normative contracts are drafted in [draft-intelligent-ui-fabric-protocol.md](../specs/draft-intelligent-ui-fabric-protocol.md) and [draft-intelligent-ui-fabric-surfaces.md](../specs/draft-intelligent-ui-fabric-surfaces.md).

### Consequences

- Good: stored conversations, canvas cards and notes stay readable Markdown everywhere, and external exports degrade deterministically at zero token cost.
- Good: line-oriented micro-DSL syntax cuts structural token overhead sharply versus JSON and removes LaTeX backslash escaping failures in smaller models.
- Good: native Flutter rendering plus a pure-Dart math evaluator deliver 60 fps canvas zoom/pan and stylus compatibility across all five target platforms with zero script execution risk.
- Good: unifies the fragmented `coursive-view` and `DeclarativeRenderer` placeholder paths onto one host-owned widget catalog.
- Bad: Coursive must maintain a small cross-platform parser specification (Dart and Go) synchronized via shared fixtures.
- Bad: interactive freedom is bounded to the host component catalog and safe math expressions rather than arbitrary web apps.
- Mitigation: share a single golden fixture suite (`docs/specs/fixtures/ui-fabric/cases.json`) across Flutter and Go tests, enforce strict size/line/depth caps with graceful fallback, and keep Spec 0032 L3 isolated Web UI available for opt-in heavy plugin labs.

## Pros and Cons of the Options

### A. A2UI JSONL / `json-render` JSON as primary assistant output

- Good: mature open specifications, clear client-catalog and reactive `DataModel` separation, and existing Flutter `genui` ecosystem patterns.
- Bad: verbose JSON keys, quotes, brackets and escaped LaTeX (`\\frac`) inflate LLM token costs and latency; persisted turns and notes cease to be readable Markdown and require a separate fallback generator.

### B. Standalone OpenUI Lang replacing Markdown

- Good: OpenUI benchmarks report 50%–67% token savings over JSON with line-oriented streaming.
- Bad: replacing Markdown breaks local-first Markdown portability, Obsidian/Notion export fidelity, inline LaTeX/timestamp tooling (`prepareMarkdown`) and UTF-16 passage anchoring on canvas cards.

### C. Model-generated HTML/JS in WebView or MCP-UI iframes

- Good: unrestricted layout and scripting freedom.
- Bad: directly conflicts with Coursive's no-model-JS security rule (`canvas-agent.mjs`) and Spec 0032's WebView platform release gate; degrades startup, offline reliability, stylus latency and multi-card canvas frame rates.

### D. Markdown-native three-tier UI Fabric

- Good: combines A2UI's host catalog and decoupled state, OpenUI Lang's low-token line-oriented streaming, and ChatGPT Intelligent UI's prose-plus-widget learning flow while keeping Markdown as the single source of truth.
- Bad: requires disciplined prompt restraint and dual-language parser tests in Dart and Go.

## Links

- Design reference (PRD): [intelligent-ui-fabric.md](../intelligent-ui-fabric.md)
- Draft contracts: [draft-intelligent-ui-fabric-protocol.md](../specs/draft-intelligent-ui-fabric-protocol.md), [draft-intelligent-ui-fabric-surfaces.md](../specs/draft-intelligent-ui-fabric-surfaces.md)
- Related repository decisions: [0005](0005-plugins-as-pi-extensions-with-declarative-views.md), [0029](0029-host-issued-evidence-markers.md), [0033](0033-plugin-fabric-and-ui-extension-protocol.md), [0106](0106-reversible-local-assistant-actions.md)
- Tracking epic: https://github.com/WALKERKILLER/Coursive/issues/173
- Google A2UI specification and repository: https://github.com/a2ui-project/a2ui and https://a2ui.org/
- Flutter GenUI SDK: https://pub.dev/packages/genui
- Thesys OpenUI and OpenUI Lang token benchmarks: https://github.com/thesysdev/openui
- Vercel Labs json-render: https://github.com/vercel-labs/json-render
- AG-UI protocol: https://ag-ui.com/
- MCP-UI / MCP Apps specification: https://mcpui.dev/
