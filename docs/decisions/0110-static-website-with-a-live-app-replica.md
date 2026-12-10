# 0110. A static website in the monorepo with a live replica of the app

## Status

Accepted
Class: feature

## Context and Problem Statement

Coursive needs a public website: what the app is, how it looks and where to download it. The app's look (its Material 3 scheme from one seed, organic shapes, glass rail and dock) is most of what a visitor needs to see, and downloads must work for visitors who reach GitHub slowly. The site should cost nothing to host now and move to another host later.

## Decision Drivers

Show the real interface rather than pictures of it, stay light enough for phones, keep the app's colours and shapes exact, let downloads pick a fast route, publish from this repository with the release, and use maintained libraries rather than a hand-made framework.

## Considered Options

1. Screenshots or recorded videos of the app on a page built with any static generator.
2. The app itself compiled for the web (Flutter web) and embedded in the page.
3. A static Astro site whose app preview is a web replica: Svelte islands drawing the app's layouts with the app's own scheme, shapes and demo content.

## Decision Outcome

Choose option 3. `site/` is an Astro project that renders English, Simplified Chinese and Traditional Chinese pages at build time and hydrates only the interactive parts. mdui supplies Material 3 web components and colour variables; Material Design Icons supply the glyphs; the colours come from `@material/material-color-utilities` with the tonal-spot scheme the app's `ColorScheme.fromSeed` uses, computed for every curated seed at build time so the browser only swaps classes. The replica (`site/src/replica/`) ports the app's shape library and course-cover painter and copies the recipes the app derives for its demo courses, so covers match. Appearance follows the system or a stored light or dark choice, applied before first paint, with a circular reveal through the View Transitions API. Webfonts load from npmmirror, the npm registry mirror inside mainland China: the build points the `@fontsource` faces at the installed versions there and keeps the bundled files as the next source, and Chinese pages link LXGW WenKai for handwritten notes (`site/src/fonts.mjs`). The band after the tour walks through how the assistants are put together, with scenarios taken from [decisions 0006](0006-resident-bot-with-file-memory.md), [0017](0017-scoped-canvas-tool-runs.md), [0100](0100-mcp-canvas-lifecycle-and-material-staging.md), [0102](0102-device-local-external-assistant-trust.md) and [0108](0108-canvas-workspace-agent.md); it changes when they do.

Downloads link to the `latest` release, which holds versionless copies of the current packages ([release policy](../release-policy.md#the-latest-channel)); the page reads its version and sizes at build time and again in the browser, and links the current release directly while the channel is missing or behind. It also reads the release-capable mirrors from coursive-plugins' `mirrors.json`, the list the app uses for plugins. In the browser the page times a small probe image (`coursive-download-probe.png`, attached by the release workflows) through each route, picks the fastest, remembers it for 30 minutes and lets the visitor choose another. The site has its own workflow, `.github/workflows/site.yml`: pull requests that touch `site/` get a type check and a build, pushes to `dev` publish to Pages, and CI leaves the site to it (a push that changes only the site also skips the Linux app build). The release workflows start it after publishing because a release made with the workflow token triggers nothing else. The build takes its origin and base path from the Pages settings, so a custom domain such as `co.ryusel.com` needs only a DNS `CNAME` record to `walkerkiller.github.io` and the domain entered in those settings; `SITE_URL` and `SITE_BASE` do the same for another host.

## Pros and Cons of the Options

Screenshots are simple but go stale with every interface change, weigh more than the markup they show and cannot be clicked. Flutter web runs the real widgets but downloads several megabytes of engine before the first frame, renders text in a canvas that search engines and screen readers handle poorly, and would need the daemon's API faked inside the app. The replica keeps the page small and accessible and lets each section show one interaction, but it is a second implementation of the layouts: it can drift from the app, and it shows demo data only. The ported shape and colour code and the dumped cover recipes keep the most visible parts exact; layout changes in the app need a matching change in `site/src/replica/`.

## Links

- [Spec 0025: plugin marketplace](../specs/0025-plugin-marketplace.md) — the mirror list the download routes reuse
- Meiro's website, design reference for the hero, the dark band and the screen tour (no code used) — https://meiro.elianiva.com/ (read 2026-12-10)
- YourTJ-HomePage, the mirror-probing download approach, reimplemented without its code — https://github.com/YourTongji/YourTJ-HomePage (read 2026-12-10)
- npmmirror, the registry mirror the webfonts load from — https://npmmirror.com/
- LXGW WenKai webfont — https://github.com/chawyehsu/lxgw-wenkai-webfont
- Material Color Utilities, tonal-spot scheme — https://github.com/material-foundation/material-color-utilities
- mdui, Material 3 web components — https://www.mdui.org/
- Astro islands — https://docs.astro.build/en/concepts/islands/
- View Transitions API — https://developer.mozilla.org/en-US/docs/Web/API/View_Transition_API
