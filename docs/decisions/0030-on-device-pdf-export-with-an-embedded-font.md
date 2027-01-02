# On-device PDF export with an embedded font

## Status

Deprecated
Class: feature

## Context and Problem Statement
Reviewed outlines needed a printable preview.

## Decision Drivers
Selectable text and consistent pagination.

## Considered Options
Platform printing, daemon rendering or a Dart PDF builder.

## Decision Outcome
The app embedded a font subset in the PDF it previewed.

## Pros and Cons of the Options
- Platform printing varied by device, so previews could differ from saved PDFs. Android lacked headless printing.
- The daemon would need a headless browser or both Pandoc and TeX, even in Android's PRoot workspace.
- Dart produced consistent offline output, but the embedded fonts added about 4.8 MB to the app.

## Links
[Reviewed outlines](../specs/0028-reviewed-outlines-and-paged-export.md) · [Evidence markers](0029-host-issued-evidence-markers.md)

- [dart_pdf source](https://github.com/DavBfr/dart_pdf) (`MultiPage`, `TableOfContent`), [Noto Sans SC](https://github.com/google/fonts/tree/main/ofl/notosanssc)
- Pagination and review references (2026-11-07) — [page-break patterns](https://vocab.design/page-break), [CSS printing](https://flaviocopes.com/css-printing/), [human-in-the-loop AI editing patterns](https://ckeditor.com/blog/human-in-the-loop-ai-editing-patterns/), [partial acceptance in HITL review](https://www.orbital.co.nz/post/human-in-the-loop-ux-patterns), [HITL UX patterns](https://www.tcules.com/insights/human-in-the-loop-ux-patterns)
