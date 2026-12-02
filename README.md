<p align="center">
  <img src="docs/icon.png" alt="Re:Inviska App Icon" width="256" height="256">
</p>

<h1 align="center">Re:Inviska</h1>

<p align="center">
  <a href="https://github.com/MobiusGT/Re.Inviska/releases/latest"><img src="https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white" alt="macOS 26+"></a>
  <a href="https://github.com/MobiusGT/Re.Inviska/releases/latest"><img src="https://img.shields.io/badge/Arch-Apple%20Silicon%20(arm64)-5E9A8E" alt="Apple Silicon"></a>
  <a href="https://swift.org"><img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT"></a>
  <a href="https://github.com/MobiusGT/Re.Inviska/releases/latest"><img src="https://img.shields.io/github/v/release/MobiusGT/Re.Inviska?label=Release" alt="Latest Release"></a>
</p>

**Re:Inviska** is a free, open-source native macOS 26 (Apple Silicon) SwiftUI GUI for `mkvextract` and `mkvmerge`, modeled after Inviska MKV Extract v11. It is a native Apple Silicon replacement for Inviska MKV Extract for batch extracting video, audio, subtitle, chapter, tag, cuesheet, timecode, cue, and embedded font attachment files from Matroska and WebM containers.

## Screenshots

| Main Window | Settings & MKVToolNix Installer |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/main-dark.png"><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/main-light.png"><img alt="Re:Inviska main window showing Files List and Batch Extract columns" src="docs/screenshots/main-light.png" width="540"></picture><br><sub>Two-column Files List and live-synced Batch Extract workflow.</sub> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-dark.png"><source media="(prefers-color-scheme: light)" srcset="docs/screenshots/settings-light.png"><img alt="Re:Inviska Settings showing MKVToolNix Installer and tool status" src="docs/screenshots/settings-light.png" width="320"></picture><br><sub>Built-in MKVToolNix Installer and automatic tool detection.</sub> |

## Requirements

- **macOS 26.0 or later**
- **Apple Silicon Mac (`arm64` only)** — M1, M2, M3, M4, or newer

## Download & Install

Download the latest Apple Silicon disk image (`Re.Inviska-arm64.dmg`) and checksum (`Re.Inviska-arm64.dmg.sha256`) from [GitHub Releases](https://github.com/MobiusGT/Re.Inviska/releases/latest).

Prebuilt releases are ad-hoc signed (not notarized with a paid Apple Developer account), so macOS Gatekeeper will block the first launch until you allow it:

1. Open `Re.Inviska-arm64.dmg` and drag **Re.Inviska.app** to **Applications**.
2. Open **Re:Inviska** once and dismiss the Gatekeeper dialog.
3. Open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** next to **Re:Inviska**.
4. Confirm **Open** in the prompt. Subsequent launches will open normally.

To verify the DMG checksum before opening:

```bash
shasum -a 256 -c Re.Inviska-arm64.dmg.sha256
```

## MKVToolNix Installer

Re:Inviska wraps `mkvmerge` and `mkvextract` and automatically searches for them in this order:

1. Custom directory override (configured in Settings)
2. App-managed install (`~/Library/Application Support/ReInviska/MKVToolNix.app`)
3. Apple Silicon Homebrew (`/opt/homebrew/bin`)
4. `/Applications/MKVToolNix*.app` (newest version first)
5. MacPorts (`/opt/local/bin`)

If MKVToolNix is not installed yet, open **Settings → Command-Line Tools** and click **Install MKVToolNix** under **MKVToolNix Installer**. It downloads the Apple Silicon DMG over HTTPS directly from `mkvtoolnix.download`, verifies its SHA-256 checksum and Apple Developer ID code signature before staging, and installs `MKVToolNix.app` into Application Support without Homebrew or `sudo`. A Homebrew CLI button is also available if `/opt/homebrew/bin/brew` is present.

## Features

- **Batch MKV Extraction:** Drag and drop files or folders (`.mkv`, `.mka`, `.mks`, `.mk3d`, `.webm`) onto the `Files List`. Select individual tracks or toggle matching tracks, chapters, tags, cuesheets, and attachments across all loaded files at once in `Batch Extract`.
- **Single-Pass `mkvextract` Execution:** Extracts all selected items for each file in a single multi-mode `mkvextract --gui-mode` call with per-file and overall batch progress bars, live log output, and `SIGTERM`/`SIGKILL` cancellation.
- **Inviska v11 Naming & Sensible Defaults:**
  - Track filenames follow `<baseName>_track<id>[_<trackName>][.<lang>].<ext>` with the language code right before the extension (`ISO 639-2` or `BCP 47 IETF`, omitting `und`).
  - Attachments and subtitle fonts extract into a `Fonts/` subfolder by default (configurable in **Settings → Preferences**).
  - Existing output files default to **Auto-rename** (`(1)`, `(2)`, …) so nothing is overwritten accidentally; **Skip** and **Overwrite** are also available.
  - Dropping or adding a new batch after a completed extraction automatically clears the previous batch and loads the new files.
- **Extra Track & Inspection Tools:** Extract `timestamps_v2` timecodes, `cues`, XML or OGM Simple chapters, tags, and cuesheets, or right-click any loaded file to inspect its `mkvmerge -J` JSON output on demand.

### Supported Containers & Codecs

| Category | Formats & Mapped Extensions |
| --- | --- |
| **Containers** | `.mkv`, `.mka`, `.mks`, `.mk3d`, `.webm` |
| **Video** | H.264/AVC (`.h264`), HEVC/H.265 (`.h265`), AV1 (`.ivf`), VP8/VP9 (`.ivf`), MPEG-1/2 (`.mpg`), Theora (`.ogg`), VFW/AVI (`.avi`), RealVideo (`.rm`) |
| **Audio** | Dolby TrueHD (`.thd`), E-AC-3 (`.eac3`), AC-3 (`.ac3`), DTS (`.dts`), Opus (`.opus`), FLAC (`.flac`), AAC (`.aac`), ALAC (`.caf`), Vorbis (`.ogg`), MP3/MP2 (`.mp3`/`.mp2`), PCM (`.wav`), TTA (`.tta`), WavPack (`.wv`) |
| **Subtitles** | SRT (`.srt`), ASS/SSA (`.ass`/`.ssa`), PGS (`.sup`), WebVTT (`.vtt`), VobSub (`.sub`), DVB (`.dvbsub`), USF (`.usf`), Kate (`.ogg`) |
| **Metadata & Attachments** | Chapters (`.xml` / `.txt`), Tags (`.xml`), Cuesheets (`.cue`), Timestamps (`.txt`), Cues (`.cue`), Fonts & Attachments (original filename, fallback `.bin` for unknown track codecs) |

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Add Files… | `⌘O` |
| Add Directory… | `⌥⌘O` |
| Remove Selected File(s) | `⌫` (`Delete`) |
| Clear List | `⇧⌘C` |
| Set Output Directory… | `⇧⌘O` |
| Begin Extract | `⇧⌘B` |
| Show / Hide Extraction Log | `⌘L` |
| Dismiss Log or JSON Sheet | `Esc` |
| Settings… | `⌘,` |
| Quit Re:Inviska | `⌘Q` |

## Build from Source

Re:Inviska is a pure Swift Package Manager project (`Swift 6.2`, `macOS 26.0+`) with zero third-party dependencies and no `.xcodeproj`.

```bash
git clone https://github.com/MobiusGT/Re.Inviska.git
cd Re.Inviska

# Run unit and integration tests
swift test

# Run during development
swift run ReInviska

# Build release arm64 binary, sign dist/Re.Inviska.app, and create dist/Re.Inviska-arm64.dmg + .sha256
VERSION=1.0.0 ./scripts/package-dmg.sh
```

## License

Released under the [MIT License](LICENSE).

## Credits

- **Inviska MKV Extract:** Re:Inviska's two-column interface, filename conventions, and batch-extraction workflow are modeled directly on the archived Inviska MKV Extract v11 project.
- **MKVToolNix:** All container inspection (`mkvmerge`) and track/attachment extraction (`mkvextract`) is performed by [MKVToolNix](https://mkvtoolnix.download/), created and maintained by Moritz Bunkus and the MKVToolNix macOS maintainers.

## AI Disclosure

This app was made with **Gemini 4 Neon Extra High**.
