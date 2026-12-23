# Side Effects

A native, local-first music library for macOS, built on [fooyin](https://github.com/fooyin/fooyin). The interface takes its library browsing cues from classic iTunes and its persistent playback/queue structure from Spotify.

## Library workspace

Choose **Layout → Side Effects Library** in an existing profile. New profiles open this layout automatically; existing layouts and custom column settings are preserved.

- Songs browses every registered track, independently of the current playlist. **Cmd+1/2/3/4** opens Songs, Recently Added, Favorites, or Music Inbox.
- Recently Added sorts the library by import date. Favorites uses the existing loved-track flag.
- Search stays visible. **Cmd+F** focuses it; **Escape** clears it. Choose Library or This Playlist explicitly.
- Genre, Artist, and Album support multiple selections (Command/Shift on macOS). Selections combine within each column and narrow across columns. Each All button clears just that column.
- The table supports resizable/reorderable columns, ratings and play counts. Use **Columns** for Date Added, Genre, Year, Codec, and other existing fields.
- Double-click plays. **Edit details…** opens the existing metadata editor; F2 is the explicit inline edit gesture when a field is editable. The metadata editor can write tags, so review its actions before saving.
- Playback stays at the bottom. **Queue** shows songs you queued, then what follows from the current library view or playlist. Double-click an upcoming song to jump to it.

## Music Inbox

Use **Import** for files, a recursive folder, or a single video URL. Dropping local files onto the workspace also goes through the Inbox.

1. Inspect the media and embedded tags.
2. Review missing/ambiguous metadata or a multi-audio video.
3. Preserve the compatible original audio stream, or explicitly choose AAC compatibility conversion.
4. Copy and verify media, then register it in the existing library database.
5. Retain it in the **Imported Music** playlist so standalone imports survive the core's startup cleanup.

The Inbox stores a separate job journal, not a second music database. Jobs expose progress, review, cancellation and retry. Folder discovery can be cancelled before jobs are added. Interrupted jobs resume at a safe stage on launch. A completed verified copy can be registered again after a scanner failure even if the original is no longer available. Exact source-byte matches are reused; similar titles and alternate encodings are never automatically merged.

### Storage and Downloads

The default managed folder is `~/Music/Side Effects/Media`. **Inbox settings** chooses copy or reference mode for local audio. Referenced files must remain at their original paths. Video extraction and URL downloads always produce managed audio. Originals are never moved, deleted, or retagged by intake; review corrections are saved in the library database and written to the managed copy, so they survive a tag reload. Referenced files are never written.

Downloads watching is **off by default**. Opt in to a specific folder, such as `~/Downloads/Side Effects`. Watching operates only while the app is open, reconciles existing files on startup, ignores partial downloads and symlinks, and requires three unchanged observations. By default discoveries wait for review; automatic intake of fully tagged files is a separate setting. Keep managed music outside the watched tree.

The Inbox journal and staging area live under the app's application-data directory (`intake/`). Failed or cancelled jobs preserve their staged files for retry. Staging can use additional disk space. Do not delete active staging or the job journal while the app is running.

### Video tools

```sh
brew install ffmpeg yt-dlp
```

The GUI detects `ffmpeg`, `ffprobe`, and `yt-dlp` on PATH, in common Homebrew locations, or at explicit executable paths in Inbox settings. FFmpeg libraries bundled with the player do **not** supply those command-line programs. Some supported sites also require a JavaScript runtime supported by the installed yt-dlp version; keep the downloader/runtime up to date.

URL intake previews title, duration and uploader before downloading one item. Uploader is not assumed to be the artist, and a video thumbnail is not automatically used as album artwork. Playlist/channel URLs, live streams, login/cookie flows and protected-media bypass are outside this workflow. Site support depends on yt-dlp. Use media you are allowed to download. AAC conversion changes the encoding and is not a quality upgrade.

## Development and verification

See [MACOS_BUILD.md](MACOS_BUILD.md) for the native Apple Silicon build, test, packaging and local signing commands. The current local package targets this development machine's macOS/Homebrew dependencies; it is ad-hoc signed and not notarized. Do not treat it as a tested distribution for older macOS versions.

The Side Effects tests use generated tones, temporary profiles, and a local HTTP fixture server. They cover library facets/search, copying, duplicate detection, review, recovery, Downloads intake, and the full video URL pipeline. The repository's existing core/player tests remain enabled.

The personal fork has its own read-only macOS build/test workflow. Upstream publishing, translation and cross-platform build automation is restricted to the upstream repository. No binary release is published by ordinary pushes.

## Attribution and license

Side Effects is a personal derivative of fooyin 0.14.1, by Luke Taylor and contributors. Original copyright notices, [GPL-3.0-or-later licensing](COPYING), and third-party licenses remain in place. The player, scanner, database, playlist system and extensible layout engine are fooyin's. This fork's library workspace and Music Inbox are maintained here; upstream's contribution policy still applies to upstream contributions.

Album/artist visual pages, a richer smart-playlist builder, advanced spreadsheet editing/recovery, and iTunes XML migration remain follow-up work. Existing fooyin functionality is still available through its menus and alternate layouts.
