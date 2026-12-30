# AGENTS.md — Flutter app

Rules for changes under `app/`. The root [AGENTS.md](../AGENTS.md) still applies. Run `dart format lib test benchmark tool` before a commit; CI checks it.

## Look

- Take spacing, corners and motion from [tokens.dart](lib/theme/tokens.dart), app colors from the color scheme and canvas colors from [StudyChrome](lib/features/study_canvas/model/study_theme.dart). Do not add literal values for them.
- Respect the reduce-motion setting in every animation.
- Edit interface text in `lib/l10n/app_zh.arb`, then run `flutter gen-l10n`.

## Feel

- A finger moves the canvas, a pen writes. Writing never waits for a network call, a save or an assistant.
- Keep cached card images during a pinch or a fling. Do not remount readers or rebuild the whole board for a change to one card. [Study canvas](../docs/study-canvas.md) and [drawing controls](../docs/drawing-controls.md) describe the behavior.
- Test a gesture with mouse, touch and pen. Say in the pull request which devices were not tried.

## Settled controls

The maintainer has settled how these look and work. Do not restyle, rearrange or resize them as part of another change. A pull request that touches one needs a line starting with `Settled controls:` that says what changes and who agreed. The pull request check reads this list.

- `app/lib/features/study_canvas/selection/study_pen_palette.dart` — pen case
- `app/lib/features/study_canvas/study_toolbar_ui.dart` — canvas toolbar
- `app/lib/features/study_canvas/model/study_theme.dart` — canvas, paper and ink colors
