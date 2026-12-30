---
name: coursive-canvas
description: Use for Coursive canvas navigation, cited study cards, terms and card connections. Works with the authorized local desk session.
---

Read `canvas_map` for visible cards, editable layers and the current base. If the app is closed, explain that Coursive must be opened for local reads. If a grant is missing, use `list_canvases` and `open_canvas` for the requested workspace. Wait for `get_action_status` to confirm the binding. When the user says "this page" or "this card", read `ui_snapshot` for the selected cards and the open document page. To open a page or control playback, look up the capability with `find_capabilities` and run it with `call_capability`. Say that it happened only when the state is `done` or `unchanged`.

Use `search_library` to find a page or millisecond range. Inspect the original with `read_material_page` for each one-based page or `read_transcript` for a bounded time interval. Cite only a source token from the current session.

In a single `propose` batch place the main note, then use `add` for a term definition or `add_quiz_card` with a real quiz ID. Use `connect` with a new ID and the two card IDs as `from` and `to`. Keep both cards in the authorized canvas.

When the user requests a preview, set `stage_only`. On a stale base, read the map again. Report the decision and receipt separately from draft creation.
