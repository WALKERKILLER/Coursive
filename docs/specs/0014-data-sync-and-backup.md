# Data sync and backup

Artifact-Version: 1
Spec-Revision: 5
Status: Approved

## Intent

A learner connects a personal library to a shared directory or WebDAV collection once. Existing and newly created courses, notebooks, notes, quizzes, workspaces, recordings and portable assistant state follow that library. Backup archives remain portable snapshots.

## Contract

On iPad, the application excludes its private Application Support directory from operating-system backups before opening the daemon. The Files library and the user-selected synchronization exchange retain their own backup policies. Device authorization for model endpoints belongs to the local daemon and does not travel with portable assistant settings.

- Paths under `library/` and `data/` reflect their working locations. The assistant allowlist covers assistant.json, sessions-meta.json, tasks.json, tasks-runs.jsonl, usage.jsonl and the sessions and bot subtrees under agent/. Device credentials, hidden files, indexes, temporary downloads and device settings stay local. Sync always includes audio. Its sole media option is video, off by default. Opting out suspends video transfer and deletion tracking.
- Playback, bookmarks and their removals merge by record. Activity uses the maximum per device and time bucket. Received files trigger library reindex and refresh the assistant's session inventory.
- Explicit canvas opens travel as `canvas_visits` ordered by kind and ID. Each replica keeps the greatest valid millisecond time per lecture or notebook. Historical seconds are converted on read. Course preferences travel as `course_prefs` keyed by known course ID. A strictly newer `updated_at` replaces pinned, hidden, alias and color together, including clears. An unversioned custom preference exports at version 1. Import adopts course files before merging these records. State-only merges publish `canvas_changed` and `courses_changed`.
- The authenticated `GET /api/profile` and `PUT /api/profile` read and replace `data/profile/profile.json`. It holds nickname, avatar kind and value, tone, frame, quote visibility and categories, and millisecond `updated_at`. `PUT /api/profile/avatar` accepts at most 4 MiB of PNG, JPEG, WebP or GIF and installs an immutable hash-named image before its profile reference. `GET /api/profile/avatar` returns that image. Sync and backup carry this profile and its referenced image. Credential files, host paths and device viewports stay private to each device. Automatic cache adoption requires `adopt=1&expected_updated_at=0`. It seeds an empty exchange at version 1. A peer edit or deletion takes precedence regardless of startup order. User edits use millisecond versions. A stale expected version returns HTTP 412. Avatar uploads can include the full document as base64-encoded UTF-8 JSON in `X-Coursive-Profile` to commit the profile and photo together. Readers refresh on `profile_changed` and `sync_done`. The offline mirror stores metadata in preferences and verified image bytes in private app-support files. If a peer edit supersedes a pending local edit, the profile dialog can restore that edit and its photo against the current version.
- JPEG images use the canonical `.jpg` extension. Synced documents accept additive fields and preserve them across local edits. A damaged local profile or referenced photo suspends exchange of that pair while healthy paths and learning state continue. Backups omit the pair and flag `profile_omitted` in the estimate, archive manifest and restore preview.
- A single learning-data sync screen selects folder or WebDAV, controls automatic sync and video, and shows progress, last result, manual sync and disconnect. The connection is committed atomically. Active local writes and transfers share an operation gate.
- Save debounce is two seconds for folders and twelve for WebDAV. Pending saves survive restart. Canvas exit, hiding the window or losing focus flushes pending work. Resume and window focus pull immediately for folders and observe a twenty-second WebDAV cooldown. Downloads publish sync_done with the applied count. Open canvases refresh after active edits finish and preserve the view.
- POST /api/sync/flush and POST /api/sync/resume admit automatic work. POST /api/sync/run starts a manual round. A connection awaiting full-library consent reports `scope_confirmation_pending: true` and `auto: false`. Refreshing an existing Android directory grant with `restore_bridge: true` preserves consent and the saved automatic setting. Manual sync confirms the scope and resumes that setting. Disconnect retains working files, exchange data and device identity.
- **Saved passwords.** An omitted or null password in WebDAV settings or a NAS folder preview reuses the stored password only for the same normalized base URL and account name. The base includes the URL scheme, host, port and escaped path sent to the server. Literal dot segments are resolved and escaped dot segments are rejected. The separately configured collection and Coursive sync mode may change within that account. An explicit empty string makes the request without a password. If the stored password cannot be read, an action using it asks for a replacement and retains the saved connection.
- **Backup.** `GET /api/data/estimate` → `{files, bytes, media_files, media_bytes}`. `GET /api/data/export[?media=1]` streams a zip: `manifest.json` (`{format: "coursive-backup", version: 1, created, device, app, media, files{path: {size, mtime}}}`), `state/library.json`, then the files with their modification times (images and media stored, text deflated). `POST /api/data/import` takes the zip as the raw body, keeps it in `<data>/imports/` (removed after a day) and returns a preview `{id, created, device, app, media, files, bytes, new, newer, older, same, skipped, state}`; a file that is not a backup → 400. `POST /api/data/import/{id}/apply {mode}`: `merge` writes files that are missing or newer in the backup; `overwrite` writes every differing file and first copies newer local files to `.sync-conflicts/<time>-restore/` (assistant data under `data/`). After confirmation, apply waits up to two minutes for a running sync round to release the library. Canceling while queued preserves the preview and writes no files. Returns `{written, kept, bytes, library, data, conflict?}`. `DELETE /api/data/import/{id}` discards.
- **Storage.** `GET /api/storage` → `{library, total, categories[{key, label, bytes, files}], cleanable{cache, sync, index}, models, assistant, runtime}` with categories video, slides, courseware, text, index, cache, sync, other. `POST /api/storage/clean {cache?, sync?, compact?}` → `{freed}`: `cache` removes `.cache` entries of lectures without a queued, running or paused job (transcription chunk folders only when no transcription runs or after six hours); `sync` empties `.sync-conflicts` and `.sync-trash`; `compact` checkpoints the WAL and runs `VACUUM`.

The [exchange contract](0023-course-folder-sync.md) governs transport, convergence and migration. Missing or replaced working roots abort a round. An empty library root is valid for a new replica. When a known library disappears, publication waits until the library is available.

## Plan

Upgrade saved connections, enumerate portable files, verify peer objects, apply changes, then refresh open readers.

## Verification

Exercise backup preview and restore, connection admission and password reuse, full-library exchange and lifecycle integration with isolated libraries. A native device test must identify the operating system and transport it exercised.

## Evidence

An isolated three-replica test compares the profile, image bytes, course order and recent canvases through the HTTP API after exchange and after backup restore. Flutter tests exercise legacy migration, offline restart and live home updates.

On 2026-12-09, isolated regression tests verified full-library state and file exchange, retained video baselines, connection reconfiguration, and persistence of pending lifecycle flushes. Older entries below describe earlier contract revisions.

- Go and Flutter tests above.
- 2026-10-23 manual run (local `x/net/webdav` server, three temporary coursive-daemon instances, one real course of 187 files): first upload 188 files / 17 MB; the second instance showed the course with 2 local lectures, 1934 and 1590 transcript segments and 174 slides; playback position and a bookmark arrived; a note edited on both sides kept the newer edit and the older copy in `.sync-conflicts`; a backup exported from the first instance restored into a third with the same course, position and bookmark.
