# Encore

A native macOS video player, written in Swift and SwiftUI around libmpv. It browses and
plays from any [Stremio](https://www.stremio.com)-compatible addon you connect, and keeps
your library, progress and languages in one place.

Encore doesn't host or supply any content, and comes with no addon.

## Highlights

- **Playback engine**: libmpv embedded in SwiftUI, with VideoToolbox hardware decoding,
  HDR on displays that support it, and multichannel audio. Frames are drawn on their own
  thread, so the interface stays responsive while a 4K file opens.
- **Fast starts**: streams are checked ahead of time, and one that is broken or slow to
  answer is passed over for the next.
- **Resilient**: a dropped connection resumes from the same spot, waiting up to 5 minutes if
  you're offline.
- **Thumbnail scrubbing**: frame previews on the timeline, decoded directly with FFmpeg.
- **Safe updates**: new versions install from GitHub releases after a SHA-256 and signature
  check, and the old copy is put back if the new one won't open.
- **No dependencies beyond mpv and FFmpeg**, and no Xcode project: one script builds it.

## Features

- **Home**: a featured carousel, Continue Watching, and each of your addon's catalogs as a
  row. Reorder or hide rows in Settings.
- **Title pages**: artwork, seasons and episodes with watched progress, trailers, related
  titles, and clickable cast and crew (from Wikidata and AniList).
- **Search**: movies, shows and anime, as you type.
- **Player**: audio and subtitle tracks, offsets, speed, source switching, resume, Up Next,
  skip intro/recap/credits, and an info panel showing what is really being decoded.
- **Languages**: audio starts in the title's original language, and a language you pick is
  remembered for that movie or show.
- **Library**: My List, history, ratings, watch-time stats, a calendar of upcoming episodes,
  and recommendations based on what you've watched.
- **Sync** (optional): watch progress with Simkl, or with an addon's Jellyfin-compatible
  profile.

Keyboard shortcuts in the player: Space/K play-pause · ←/→ skip (Shift = 1 min) · ↑/↓ volume ·
F full screen · M mute · I info · N next episode · Esc exit full screen / close.

## Install

Download `Encore.zip` from [Releases](https://github.com/pgwn/encore/releases). It needs an
Apple Silicon Mac on macOS 27 or later.

The app is signed ad hoc, so macOS blocks the first launch: open it once, then go to System
Settings → Privacy & Security → "Open Anyway". On first launch, paste your addon's manifest
URL (`https://…/manifest.json`).

## Build

Requirements: Apple Silicon Mac, Command Line Tools, and `brew install mpv`.

```sh
./scripts/build.sh          # release build → build/Encore.app
./scripts/build.sh debug    # unoptimized, with symbols
./scripts/package.sh        # self-contained build/Encore.zip, with libmpv and its libraries
open build/Encore.app
```

The scripts call `swiftc` directly and target the macOS 26 SDK, so Xcode isn't needed.
Build output lives in `build.nosync/`, with `build` as a link to it.

## Testing

```sh
./scripts/test.sh
```

Covers stream ranking, reading season and episode numbers out of file names, language
selection, the on-disk stores (write order, damaged files), and the updater's version and
checksum logic. It uses no network, and the stores are pointed at a temporary folder.

`scripts/test-addon.py <media dir>` runs a local addon that answers every request with
`test.mkv` from that folder. The app also has test hooks that only activate through
environment variables (see `Sources/Encore/DebugHooks.swift`).

## Your data

Your library and history are stored on your Mac, in `~/Library/Application Support/Encore/`,
and only shared if you turn on sync. (Details about titles are looked up online, from your
addon, IMDb, Wikidata and AniList among others.)

- `library.json`: progress, My List, remembered streams and languages.
- `stats.json`: history, ratings, dropped shows, watch time.
- `credentials.json`: sync sign-ins, readable only by your account.

A library or stats file that can't be read is copied aside before anything is saved, and
whatever is intact is loaded.
