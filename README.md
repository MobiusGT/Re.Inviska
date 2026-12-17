<p align="center"><img src="docs/app-icon.png" width="256" height="256" alt="Re:Inviska app icon"></p>
<h1 align="center">Re:Inviska</h1>

<p align="center">
  <a href="https://github.com/MobiusGT/Re.Inviska/releases/latest"><img src="https://img.shields.io/github/v/release/MobiusGT/Re.Inviska?style=for-the-badge" alt="Re:Inviska latest GitHub release"></a>
  <a href="#requirements"><img src="https://img.shields.io/badge/macOS-26.0%2B_Apple_Silicon-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 26.0 or later on Apple Silicon required"></a>
  <a href="https://swift.org"><img src="https://img.shields.io/badge/Swift-6.2-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6.2"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-5E9A8E?style=for-the-badge" alt="MIT License"></a>
</p>

<p align="center">
  Free, open-source <strong>native macOS 26 SwiftUI GUI for MKVToolNix's <code>mkvextract</code> and <code>mkvmerge</code></strong> on Apple Silicon, and a modern successor to <strong>Inviska MKV Extract v11</strong>. Batch-extract video, audio, subtitle, chapter, tag, and font attachment tracks from MKV, MKA, MKS, MK3D, and WebM files. <strong>v1.1</strong> adds Batch Extract by language and default/forced flags, <code>.forced</code> and Media Server filenames, per-file subfolders, a GitHub update checker, Copy <code>mkvextract</code> Command, and an appearance and accent picker.
</p>

---

## Screenshots

| Main Window | Preferences | Command-Line Tools |
| :---: | :---: | :---: |
| <img src="docs/screenshots/main-dark.png" width="380" alt="Re:Inviska main window in dark mode with the Files List and Batch Extract by track number, language, and flag"><br><sub>Files List and Batch Extract by track, language, and flag.</sub> | <img src="docs/screenshots/preferences-dark.png" width="190" alt="Re:Inviska Preferences in dark mode with filename style, live filename preview, accent picker, and app updates"><br><sub>Filename styles, live preview, accent picker, updates.</sub> | <img src="docs/screenshots/tools-dark.png" width="190" alt="Re:Inviska Command-Line Tools settings in dark mode with app-managed MKVToolNix and the built-in installer"><br><sub>Tool status and the built-in MKVToolNix Installer.</sub> |

---

## Features

- **Batch Extract by Track Number:** Load files or folders, then tick a track position (Audio Track 1, Subtitle Track 2, Chapters, Tags, Attachments, …) once to select it in every file, with tri-state checkboxes that stay in sync with the `Files List`.
- **Batch Extract by Language & Flag (v1.1):** Select every `Audio: jpn` or `Subtitles: eng` track, or every **Default Audio**, **Default Subtitles**, or **Forced Subtitles** track, across the whole batch.
- **Filename Styles (v1.1):** **Inviska Classic** keeps v11 naming (`<base>_track<id>[_<name>][.<lang>].<ext>`); **Media Server** writes sidecar-ready names (`<base>[_<name>][.<lang>].<ext>`). Forced tracks get `.forced` right before the extension (on by default), language codes are ISO 639-2 or BCP 47, and Settings shows a live filename preview.
- **Folders & Collisions:** Optional per-file subfolders (v1.1), attachments and fonts in a `Fonts/` subfolder, and **Auto-rename**, **Skip**, or **Overwrite** for existing files. Every output name is sanitized and kept inside the output folder.
- **Single-Pass Extraction:** One `mkvextract` call per file with per-file and overall progress, a live log, cancellation, and a Dock bounce when a background batch finishes.
- **Copy `mkvextract` Command (v1.1):** Right-click a file, or use the extraction log, to copy the exact shell-escaped command for scripting.
- **Built-in MKVToolNix Installer:** Downloads the official Apple Silicon DMG from `mkvtoolnix.download`, verifies its SHA-256 checksum and Developer ID signature, and installs it into Application Support, with no Homebrew or admin password. It also auto-detects a custom folder, Homebrew, `/Applications`, and MacPorts installs.
- **App Update Checker (v1.1):** Checks GitHub Releases at most once a day on launch (or on demand) and links to the release page. Nothing else leaves your Mac.
- **Appearance & Accent (v1.1):** System, Light, or Dark appearance with System, Teal, Blue, Indigo, Orange, or Graphite accents.
- **Inspection Extras:** View any file's `mkvmerge -J` JSON, and extract timestamps, cues, XML or OGM chapters, tags, and cuesheets.

### Supported Containers & Codecs

| Category | Formats & Output Extensions |
| :--- | :--- |
| **Containers** | `.mkv`, `.mka`, `.mks`, `.mk3d`, `.webm` |
| **Video** | H.264/AVC (`.h264`), HEVC/H.265 (`.h265`), AV1 (`.ivf`), VP8/VP9 (`.ivf`), MPEG-1/2 (`.mpg`), Theora (`.ogg`), VFW/AVI (`.avi`), RealVideo (`.rm`) |
| **Audio** | Dolby TrueHD (`.thd`), E-AC-3 (`.eac3`), AC-3 (`.ac3`), DTS (`.dts`), Opus (`.opus`), FLAC (`.flac`), AAC (`.aac`), ALAC (`.caf`), Vorbis (`.ogg`), MP3/MP2 (`.mp3`/`.mp2`), PCM (`.wav`), TTA (`.tta`), WavPack (`.wv`) |
| **Subtitles** | SRT (`.srt`), ASS/SSA (`.ass`/`.ssa`), PGS (`.sup`), WebVTT (`.vtt`), VobSub (`.sub`), DVB (`.dvbsub`), USF (`.usf`), Kate (`.ogg`) |
| **Metadata & Attachments** | Chapters (`.xml`/`.txt`), Tags (`.xml`), Cuesheets (`.cue`), Timestamps (`.txt`), Cues (`.cue`), Fonts & Attachments (original filename; unknown track codecs fall back to `.bin`) |

### Keyboard Shortcuts

| Action | Shortcut |
| :--- | :---: |
| Add Files… / Add Directory… | `⌘O` / `⌥⌘O` |
| Set Output Directory… | `⇧⌘O` |
| Begin Extract | `⇧⌘B` |
| Show / Hide Extraction Log | `⌘L` |
| Remove Selected File(s) / Clear List | `⌫` / `⇧⌘C` |
| Dismiss Log or JSON Sheet | `Esc` |
| Settings… | `⌘,` |

---

## Installation

### Requirements

- **macOS 26.0 or later** on **Apple Silicon (`arm64`)** only.
- **MKVToolNix** (`mkvmerge` + `mkvextract`): detected automatically, or installed from **Settings → Command-Line Tools → MKVToolNix Installer**.

### Install via DMG

1. Download `Re.Inviska-arm64.dmg` and `Re.Inviska-arm64.dmg.sha256` from [GitHub Releases](https://github.com/MobiusGT/Re.Inviska/releases/latest).
2. Verify the download in the folder that holds both files (it should print `Re.Inviska-arm64.dmg: OK`):
   ```zsh
   cd ~/Downloads
   shasum -a 256 -c Re.Inviska-arm64.dmg.sha256
   ```
3. Open the DMG and drag **Re.Inviska.app** into **Applications**.

> **First launch (ad-hoc signed, FOSS):** Releases are ad-hoc signed, not notarized, so Gatekeeper blocks the first launch:
>
> - **System Settings (recommended):** Open Re:Inviska once and dismiss the warning, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
> - **Terminal fallback:**
>   ```zsh
>   xattr -dr com.apple.quarantine /Applications/Re.Inviska.app
>   ```

---

## Build from Source

Pure Swift Package Manager (Swift 6.2, macOS 26 SDK, Apple Silicon) with zero third-party Swift packages and no `.xcodeproj`.

```zsh
git clone https://github.com/MobiusGT/Re.Inviska.git
cd Re.Inviska
swift test                      # Swift Testing unit + integration suites
swift run ReInviska             # Run during development
./scripts/package-dmg.sh        # dist/Re.Inviska.app + dist/Re.Inviska-arm64.dmg + .sha256
```

`package-dmg.sh` takes its version from `Info.plist.in` (override with `VERSION=1.2.0 ./scripts/package-dmg.sh`) and installs [`dmgbuild`](https://github.com/dmgbuild/dmgbuild) into a cached venv under `.build/` on first use. The screenshots above come from `--demo-mode`, an offline mock fixture with no real files or paths.

---

## Credits

- **Inviska MKV Extract v11:** Re:Inviska's two-column layout, filename conventions, and batch workflow follow the archived Inviska MKV Extract.
- **[MKVToolNix](https://mkvtoolnix.download/):** All inspection (`mkvmerge`) and extraction (`mkvextract`) is done by MKVToolNix, created and maintained by Moritz Bunkus and contributors.

---

## License

Released under the [MIT License](LICENSE).

---

## AI Disclosure

Re:Inviska was built with AI assistance from Gemini 4 Neon Extra High and Claude Opus 5.5 xhigh.
