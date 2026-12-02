# Side Effects implementation status

## Implemented in the library/Inbox worksession

- Preserve the original Side Effects macOS changes as a separate baseline commit.
- Add a named default library workspace with independent Songs, Recently Added and Favorites, visible search, three independently resettable multi-select facets, playlist navigation, configurable columns, a persistent transport and queue drawer.
- Reuse the existing music database, playback engine, editable playlist table, ratings, favorites, tag editor and queue APIs.
- Add a durable intake journal for audio/folders, opt-in Downloads monitoring, local video extraction and single-video URL preview/download.
- Preserve source files; expose copy/reference modes; verify copies by SHA-256; reuse exact source duplicates; retain imported tracks in a normal persistent playlist.
- Support review, cancellation, retry, interrupted-job recovery, source information and explicit AAC compatibility conversion.
- Exercise the intake pipeline on synthetic fixtures and an isolated HTTP server; preserve upstream regression tests.
- Package and audit the native app, review the UI with an isolated profile, document limitations, and commit/push to the user's repository.

## Deliberate follow-ups

Album grids and artist pages; richer smart-playlist creation; advanced spreadsheet-style tag editing with verified backup/undo; iTunes XML migration; audio fingerprinting for alternate encodings; signed/notarized public distribution; and a broader macOS/platform compatibility matrix.

The current implementation offers a table browser, not a streaming catalog. URL site support comes from the installed downloader. Background watching runs only while the app is open. The managed media folder and job journal remain outside the source repository in normal operation.

## Historical planning notes

The following original plan records earlier scope and gates. The user's subsequent instruction to implement the library/intake worksession superseded those old stop/approval gates; it did not authorize migration or edits to personal media.

# Classic Library development plan

## Scope and baseline

Personal GPL-3.0-or-later modification of fooyin, not a rewrite. Preserve license notices. No pushes or upstream submissions. Upstream CONTRIBUTING.md does not accept AI-assisted contributions; this work stays in the personal checkout.

Inspected 2026-10-31: clean `macos-personal` at `d03527070`, project version 0.14.1. Created `feature/classic-library-macos`. No pre-existing changes were overwritten. No AGENTS.md found in the project-tree search. Only Phase 1 is authorized for execution before reporting back.

Never test on the user's music. Use synthetic fixtures or disposable copies of repository fixtures. Default operation must preserve paths, audio, embedded artwork and tags. No accounts, analytics, automatic online metadata lookups, destructive duplicate merging, or claimed file undo without verified recovery.

## Existing capabilities (source inspection, not runtime verification)

- Qt6/C++23 application with FFmpeg decoding, TagLib readers/writers and SQLite-backed library architecture.
- macOS CI (`ci/macos-build.sh`), `.app` target, icon/Info.plist, ICU handling and macdeployqt bundle fixup already exist.
- SDL2 output plugin supports the macOS build; Linux-only backends are unnecessary here.
- Layout/preset system, playlist columns, library tree, filters, search, playlist organiser and autoplaylists already exist.
- `playlistview.cpp`, `playlistmodel.cpp`, `editableplaylistsession.cpp` and `playlistwidget.cpp` contain inline editing and bulk-edit infrastructure. Editing is gated by settings/read-only state. Exact keyboard, TSV and recovery semantics still need auditing.
- Existing ratings, play counts, tag editor, artwork tools and optional MusicBrainz lookup can be reused. File operations and online plugins are excluded from the initial minimal plugin selection.
- Existing tests cover tag readers/writers, artwork, scanners, unified library, playlists, filters, database transactions and audio engine components. This does not establish coverage for every requested interaction.

## Phases and acceptance gates

### 1. Native macOS baseline — build/tests/playback verified; final shutdown/manual checks pending

Reuse upstream macOS CMake support. Configure an arm64 Debug build, enable tests, use SDL and tag editor plugins, and stage bundles inside the checkout. Audit prerequisites before any installation. Document commands and results in ../MACOS_BUILD.md.

Acceptance: configuration, compilation and linking pass; tests run with actual counts; Cocoa UI/fonts inspected; copied/synthetic files import and display metadata; physical audio output works; library/settings survive restart; staged app starts without development environment variables. Stop and report before Phase 2.

Risks: missing Qt/TagLib/GoogleTest; Apple libc++ C++23 support versus upstream Homebrew LLVM; FFmpeg 9 compatibility; SDL2 compatibility layer; initial dependency fetches; macOS 27 differs from upstream macOS 15 CI; bundle runtime paths and unsigned app behavior.

### 2. Classic Library interface — pending Phase 1 approval gate

Build a default named preset using existing layout and playlist widgets. Compact native light/dark UI; playback/search toolbar; requested library/playlist sidebar; independently resettable Genre/Artist/Album filters; persistent resizable panels. Supply the requested default and optional columns, configurable order/visibility, multi-column sorting, presets, TSV copy, keyboard selection and playback.

Acceptance: each requested navigation/table interaction demonstrated, layout/selection restored after restart, and large-library scrolling measured. Resolve the double-click-to-play versus double-click-cell-edit conflict explicitly (e.g. dedicated playback affordance versus editable cells).

Risks: playlist identity versus library identity; filter dependency/reset semantics; conflicting double-click behavior; accessibility and density.

### 3. Spreadsheet editing — planned

Extend existing delegates/model/writers. Audit Enter/F2, commit/cancel, Tab/Shift+Tab, arrows, single-cell paste, rectangular TSV paste and multi-track field edits. Classify file tags, database-only fields and technical read-only fields. Validate multivalue tags; make file changes explicit; reread results; report partial failures; implement verified backup/recovery before advertising reversibility.

Acceptance: all interactions tested on disposable fixtures; unrelated tags/artwork and decoded audio hashes preserved; permission failures handled; cancellation writes nothing; no unverified undo claims.

Risks: partial multi-file success, tag format differences, backup space, metadata loss, incorrect navigation commits.

### 4. Safe local import — planned

Reuse scanner/indexing. Recursive multi-folder import with progress/cancel/report; embedded metadata first; original paths retained. Distinguish missing/disconnected files and damaged/unsupported media. Add incremental rescans and relocation review. Filename guesses require confirmation; MusicBrainz remains opt-in. Distinguish identical bytes, alternate encodings and similar titles without destructive merging.

Acceptance: format/Unicode/compilation/multivalue/artwork matrix passes; repeat import is idempotent; cancellation/restart recover; baseline source hashes unchanged; no automatic network access or move/rename/delete/tag replacement.

Risks: unreliable mount availability, symlinks, path case/normalization, interrupted transactions and false duplicate matches.

### 5. iTunes XML migration — planned

Parse compatible exported XML with local-root selection and preview. Preserve playlist order/relationships and available rating, count, dates, compilation, sorting and grouping fields. Separate XML database values from embedded tags. Review relocated/URL-encoded/Unicode paths, missing/ambiguous matches and metadata conflicts. Produce totals and unsupported-field report.

Acceptance: deterministic matching and ordered playlists on synthetic XML; malformed input safe; conflicts never silently overwrite tags; unsupported/protected data explicitly unavailable; no DRM circumvention.

Risks: XML dialect differences, ambiguous identities, timezone conversion, unavailable Apple fields and malicious/oversized input.

### 6. Persistence and performance — planned

Reuse database IDs/storage, Qt macOS application-support paths and asynchronous scanner. Persist playlists/statistics/table settings. Recover interrupted imports and disconnected drives.

Acceptance: measured import/filter/sort/UI latency and memory on at least 50,000 synthetic records; documented hardware/dataset; no UI scan stalls; restart and disconnection tests pass. Set latency budgets from measured baseline before optimization.

Risks: indexing cost, model resets, transaction sizes and stale file identities.

### 7. macOS packaging — planned (basic bundle verification starts in Phase 1)

Verify icon, native menu, Cmd shortcuts, dialogs, import actions/drop, Retina, themes/preferences and supported media keys. Package Qt plugins and runtime dependencies using upstream scripts.

Acceptance: staged app runs with development variables unset; dependency audit has no unintended Homebrew/build paths; native smoke checklist passes. Document unsigned/not-notarized limitations; never bypass security controls.

Risks: library relocation, plugin discovery, signing and media-key platform support.

### 8. Regression QA — incremental throughout, final coverage gate

Extend existing tests with synthetic/appropriately licensed files: MP3/M4A/FLAC, Unicode, missing tags, multivalue artists, compilations, cell/batch/cancel edits, restart persistence, import idempotency, source preservation, duplicate categories, XML/order/missing paths/malformed input/artwork. Hash baseline files and decoded audio streams separately, since legitimate tag edits change whole-file hashes.

Acceptance: repeatable offline test suite and manual macOS checklist; no original music access; measured results and unresolved limitations recorded. No feature marked complete from source inspection alone.

## Authorized interface increment — 2026-11-04

The user explicitly requested renaming the app to Side Effects, light iTunes-like grid lines, separate Artist and Album columns, and a play-count feature. This authorizes that focused interface increment before the remainder of Phase 2. Interpret artist/album separation as table columns; separate browser panels remain future work.

Implementation reuses fooyin's playlist delegate, column registry and database play-count engine. Default table: Playing, Track, Title, Artist, Album, Duration, Play Count. Only the exact old stock column sequence is upgraded; other custom column sets are retained. Play counts remain library-only by default and are not written to music files. Normal display shows zero rather than a blank count. The native bundle/display name becomes Side Effects; GPL/upstream attribution remains preserved. Side Effects has its own application name and bundle ID (`local.sideeffects.player`) so it does not forward launches to fooyin or share a normal-mode database with it. Existing fooyin data is preserved; portable test profiles remain compatible.

Acceptance: native build and relevant playback/library tests pass; packaged app has the new bundle/display name; stock layout restores with split columns and count column; light grid remains legible in light/dark mode; disposable fixture playback increments persisted count without changing its file hash. Runtime/visual checks are pending until recorded in MACOS_BUILD.md.

Verified for the focused interface increment: arm64 build; 171 targeted tests passing; native screenshot shows Side Effects, separate Artist/Album headers, Play Count and faint cell boundaries. Synthetic playback changed the displayed and persisted play count from 2 to 3. Normal menu Quit exited with code 0 under Qt plugin debug logging, confirming the shutdown fix. Saved column IDs are `8,0,1,2,5,7,6`; the synthetic WAV hash is unchanged. Independent app-identity packaging, dependency audit and signature verification passed. Final reopen inspection was blocked by the native automation connection; the requested UI changes, counter persistence and clean quit were verified in the preceding build.
