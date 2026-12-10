# 0108. Scope the built-in assistant to the open canvas

## Status

Accepted
Class: architecture

## Context and Problem Statement

A student reading a scanned worksheet can point to a page without selecting its text. A follow-up may refer to a different page of the same original. The page can sit next to personal handwriting.

## Decision Drivers

Resolve references across turns, isolate hidden layers and other canvases, keep visual disclosure under learner control, and preserve student work during undo.

## Considered Options

1. Require a selection for every read.
2. Resolve bounded reads against the open canvas and its materials.
3. Attach a screenshot of the viewport to every question.

## Decision Outcome

Choose option 2. A removable ambient focus names the active page. Persist its coordinates for follow-ups and read fresh evidence for each answer. Render originals independently from the ink layer. Read handwritten regions only on request with vision enabled. The built-in drawer stages explicit canvas edits for review by default. A learner can enable automatic application in a device preference shared across drawers. Each request still binds one canvas, session and turn. Both modes keep receipts for undo and preserve later learner work. The [paired-assistant grant](0106-reversible-local-assistant-actions.md) authorizes its own local target independently of this preference.

## Pros and Cons of the Options

Selections give precise focus but require repeated actions when moving between pages. Scoped reads need server-side visibility checks and evidence resolution, while supporting remote pages and unplaced files. Viewport screenshots include unrelated content and miss pages outside the viewport.

## Links

- [Canvas drawer and layered memory](../specs/0040-canvas-ai-drawer-and-layered-memory.md)
- [Reversible local assistant actions](0106-reversible-local-assistant-actions.md)
