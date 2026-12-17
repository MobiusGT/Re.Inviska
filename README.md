<p align="center">
  <img src="docs/Banner.png" alt="Re:Inviska Banner">
</p>

<p align="center">
  <a href="https://github.com/MobiusGT/Re.Inviska/releases/latest"><img src="https://img.shields.io/github/v/release/MobiusGT/Re.Inviska?style=for-the-badge" alt="Re:Inviska latest GitHub release"></a>
  <a href="#requirements"><img src="https://img.shields.io/badge/macOS-26.0%2B_Apple_Silicon-000000?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 26.0 or later on Apple Silicon required"></a>
  <a href="https://swift.org"><img src="https://img.shields.io/badge/Swift-6.2-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6.2"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-5E9A8E?style=for-the-badge" alt="MIT License"></a>
</p>

<p align="center">
  A free, open-source <strong>native macOS 26 SwiftUI GUI for MKVToolNix's <code>mkvextract</code> and <code>mkvmerge</code></strong> on Apple Silicon, built as a spiritual successor to <strong>Inviska MKV Extract</strong>. Batch-extract video, audio, subtitle, chapter, tag, and font attachment tracks from MKV, MKA, MKS, MK3D, and WebM files.
</p>

---

## Screenshots

| Main Window | Preferences | Command-Line Tools |
| :---: | :---: | :---: |
| <img src="docs/screenshots/main-dark.png" width="380" alt="Re:Inviska main window in dark mode with the Files List and Batch Extract by track number, language, and flag"><br><sub>Files List and Batch Extract by track, language, and flag.</sub> | <img src="docs/screenshots/preferences-dark.png" width="190" alt="Re:Inviska Preferences in dark mode with filename style, live filename preview, accent picker, and app updates"><br><sub>Filename styles, live preview, accent picker, and updates.</sub> | <img src="docs/screenshots/tools-dark.png" width="190" alt="Re:Inviska Command-Line Tools settings in dark mode with app-managed MKVToolNix and the built-in installer"><br><sub>Tool status and built-in MKVToolNix Installer.</sub> |

---

## Features

### From Inviska MKV Extract

- **Batch Extract by Track Number:** Select a track position (Audio Track 1, Subtitle Track 2, Chapters, Tags, Attachments, etc.) once to toggle it across every loaded file.
- **Per-File Track Tree:** Pick individual tracks and attachments per file in the `Files List`, synced live with Batch Extract.
- **Inviska Classic Naming:** Standard `<base>_track<id>[_<name>][.<lang>].<ext>` output filenames with optional track names and ISO 639-2 or BCP 47 language codes.
- **Fonts & Extraction Options:** Extract attachments into a `Fonts/` subfolder, choose XML or OGM chapters, and extract timestamps, cues, tags, and cuesheets.
- **Single-Pass Extraction:** Runs one `mkvextract` call per file with per-file progress, overall progress, live logs, and cancellation.

### New in Re:Inviska

- **Native macOS 26 App:** Rebuilt in Swift and SwiftUI for Apple Silicon with zero third-party Swift packages.
- **Batch Extract by Language & Flags:** Select tracks across all files by language (`Audio: jpn`, `Subtitles: eng`) or flag (`Default Audio`, `Default Subtitles`, `Forced Subtitles`).
- **Media Server Naming & `.forced` Tagging:** Write sidecar-ready names (`<base>[_<name>][.<lang>].<ext>`), append `.forced` to forced tracks, and check output names in a live preview.
- **Per-File Subfolders & Collision Handling:** Optionally save each source file into its own subfolder, and choose **Auto-rename**, **Skip**, or **Overwrite** for existing files.
- **Built-In MKVToolNix Installer:** Downloads, verifies (SHA-256 and Developer ID signature), and installs official Apple Silicon MKVToolNix into Application Support with no Homebrew or admin password—while also auto-detecting existing installs.
- **Copy `mkvextract` Command:** Copy the shell-escaped command from a file's right-click menu or the extraction log.
- **Appearance & Accent Picker:** Choose System, Light, or Dark mode with six accent colors.
- **App Update Checker:** Checks GitHub Releases at most once a day on launch (or on demand) and links to the release page.
- **JSON Inspector & Dock Bounce:** Inspect any file's `mkvmerge -J` JSON in-app and get a Dock bounce when a background batch finishes.

### Supported Containers & Codecs

| Category | Formats & Output Extensions |
| :--- | :--- |
| **Containers** | `.mkv`, `.mka`, `.mks`, `.mk3d`, `.webm` |
| **Video** | H.264/AVC (`.h264`), HEVC/H.265 (`.h265`), AV1 (`.ivf`), VP8/VP9 (`.ivf`), MPEG-1/2 (`.mpg`), Theora (`.ogg`), VFW/AVI (`.avi`), RealVideo (`.rm`) |
| **Audio** | Dolby TrueHD (`.thd`), E-AC-3 (`.eac3`), AC-3 (`.ac3`), DTS (`.dts`), Opus (`.opus`), FLAC (`.flac`), AAC (`.aac`), ALAC (`.caf`), Vorbis (`.ogg`), MP3/MP2 (`.mp3`/`.mp2`), PCM (`.wav`), TTA (`.tta`), WavPack (`.wv`) |
| **Subtitles** | SRT (`.srt`), ASS/SSA (`.ass`/`.ssa`), PGS (`.sup`), WebVTT (`.vtt`), VobSub (`.sub`), DVB (`.dvbsub`), USF (`.usf`), Kate (`.ogg`) |
| **Metadata & Attachments** | Chapters (`.xml`/`.txt`), Tags (`.xml`), Cuesheets (`.cue`), Timestamps (`.txt`), Cues (`.cue`), Fonts & Attachments (original filename; unknown codecs fall back to `.bin`) |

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
- **MKVToolNix** (`mkvmerge` + `mkvextract`): auto-detected, or installed from **Settings → Command-Line Tools → MKVToolNix Installer**.

### Install via DMG

1. Download `Re.Inviska-arm64.dmg` and `Re.Inviska-arm64.dmg.sha256` from [GitHub Releases](https://github.com/MobiusGT/Re.Inviska/releases/latest).
2. Verify the checksum in the folder containing both files (`Re.Inviska-arm64.dmg: OK`):
   ```zsh
   cd ~/Downloads
   shasum -a 256 -c Re.Inviska-arm64.dmg.sha256
   ```
3. Open the DMG and drag **Re.Inviska.app** into **Applications**.

> **First launch (ad-hoc signed, FOSS):** Releases are ad-hoc signed, not notarized, so Gatekeeper blocks the first launch:
>
> - **System Settings (recommended):** Open Re:Inviska once and dismiss the warning, then open **System Settings → Privacy & Security** and click **Open Anyway**.
> - **Terminal fallback:**
>   ```zsh
>   xattr -dr com.apple.quarantine /Applications/Re.Inviska.app
>   ```

---

## Build from Source

Pure Swift Package Manager (Swift 6.2, macOS 26 SDK, Apple Silicon) with zero third-party Swift packages and no `.xcodeproj`.

```zsh
git clone [https://github.com/MobiusGT/Re.Inviska.git](https://github.com/MobiusGT/Re.Inviska.git)
cd Re.Inviska
swift test                      # Unit and integration tests
swift run ReInviska             # Run during development
./scripts/package-dmg.sh        # Build dist/Re.Inviska.app, DMG, and .sha256
```

`package-dmg.sh` reads its version from `Info.plist.in` (override with `VERSION=1.2.0 ./scripts/package-dmg.sh`) and installs [`dmgbuild`](https://github.com/dmgbuild/dmgbuild) into a cached venv under `.build/` on first use. Screenshots are captured using `--demo-mode`, an offline mock fixture with no real files or paths.

---

## Credits

- **Inviska MKV Extract:** Re:Inviska's two-column layout, filename conventions, and batch workflow are inspired by the archived Inviska MKV Extract.
- **[MKVToolNix](https://mkvtoolnix.download/):** All inspection (`mkvmerge`) and extraction (`mkvextract`) is powered by MKVToolNix, created and maintained by Moritz Bunkus and contributors.

---

## License

Released under the [MIT License](LICENSE).

---

## AI Disclosure

Re:Inviska was built with AI assistance from OpenAI GPT-6.3 Astra, Google Gemini 4 Neon, and Anthropic Claude Opus 5.5 for architecture, implementation, and cross-review.
