# 0109. Collapse the resident assistant into a launcher at the content's corner

## Status

Accepted
Class: feature

## Context and Problem Statement

On wide windows the collapsed assistant was a pill pinned to the content's top-right corner. Pages keep their own actions there: on a course page the pill covered 刷新 and 更多 and sat beside the page's 课程助手 button, which opened the same panel in a course conversation. Two neighbouring controls with overlapping meaning, one hiding page actions, made the resident bot look bolted on rather than part of the window.

## Decision Drivers

Never cover page actions, give the bot one entry per window, keep the course agent one click away on course pages, show what the bot is doing while its panel is closed, and keep the phone layout unchanged.

## Considered Options

1. Keep the top-right pill and reserve room for it in every page's app bar.
2. Put the mascot on the navigation rail.
3. A launcher at the content's lower-right corner that carries the bot's status and, on a page about a course, a segment for that course's agent.

## Decision Outcome

Choose option 3. While the panel is collapsed, `AssistantLauncher` floats at the content's lower right on the shared glass surface and rises above a page's own floating button, which the page wraps in `PageFab`. It shows the mascot at rest, unfolds to 问 on hover, and stays unfolded with the bot's mood while it thinks, works, finishes or waits for a card. When the screen context names a course, a second segment opens that course's agent. The screen context follows the visible page: each tab's root reports the tab, and a page withdraws its report once it is popped, covered or in a hidden tab, so leaving a course drops the segment; the course page drops its 课程助手 button on wide windows, and the docked panel's scope switch pairs the bot with one course, so neither surface names two courses at once. An aurora edge in hues fanned from the theme's primary rings the launcher and the docked panel, turning while the bot works; reduced motion keeps it still. The canvas assistant drawer uses the same language: its collapsed capsule is the glass capsule with the aurora ring and the live status, and its header shows the mascot with a canvas badge and 仅此画布 under the name instead of a scope chip. Compact layouts keep the dock's assistant button and the course page's 课程助手.

## Pros and Cons of the Options

Reserving app-bar room fixes the overlap but asks every page, present and future, to leave a gap, and still puts two assistant controls side by side on a course page. The rail has room for a mascot but not for a status line or a course segment, and it sits far from the content the bot talks about. The corner launcher can overlap the last row of a long page until it scrolls, like any floating button, and the course agent moves from the course header to the corner, so its entry differs between wide and compact layouts.

## Links

- [Spec 0007: resident bot and course agents](../specs/0007-resident-bot-and-course-agents.md)
- [0006. Resident bot with file memory](0006-resident-bot-with-file-memory.md)
