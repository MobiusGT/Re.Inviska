# Re:Inviska

[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](https://github.com/MobiusGT/Re.Inviska/releases/latest)
[![Apple Silicon](https://img.shields.io/badge/Arch-Apple%20Silicon%20(arm64)-5E9A8E)](https://github.com/MobiusGT/Re.Inviska/releases/latest)
[![Swift 6](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Latest Release](https://img.shields.io/github/v/release/MobiusGT/Re.Inviska?label=Release)](https://github.com/MobiusGT/Re.Inviska/releases/latest)

**Re:Inviska** is a modern, native macOS 26+ (Apple Silicon) Swift 6 and SwiftUI spiritual successor to **Inviska MKV Extract v11**. It preserves the classic, fast two-column batch-extraction workflow while adding modern Matroska/WebM codec support (**TrueHD**, **E-AC-3**, **AV1**, **Opus**, **WebVTT**, and more), output collision safety, and a built-in **1-click official MKVToolNix installer & updater** with zero prerequisites.

## Screenshots

### Main Window

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/main-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/main-light.png">
  <img alt="Re:Inviska main window showing Files List and Batch Extract columns" src="docs/screenshots/main-light.png" width="880">
</picture>

### Settings — 1-Click Official MKVToolNix Installer

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/settings-light.png">
  <img alt="Re:Inviska Settings Command-Line Tools tab" src="docs/screenshots/settings-light.png" width="560">
</picture>

## Download

Download the latest Apple Silicon disk image (`Re.Inviska-arm64.dmg`) and checksum (`Re.Inviska-arm64.dmg.sha256`) from GitHub Releases:

- **Latest Release:** [https://github.com/MobiusGT/Re.Inviska/releases/latest](https://github.com/MobiusGT/Re.Inviska/releases/latest)
- **Repository & Issues:** [https://github.com/MobiusGT/Re.Inviska](https://github.com/MobiusGT/Re.Inviska) · [Report an Issue](https://github.com/MobiusGT/Re.Inviska/issues)

## Requirements

- **macOS 26.0 or later**
- **Apple Silicon Mac (`arm64` only)** — M1, M2, M3, M4, or newer

## Features

- **Familiar Inviska v11 Workflow:** Left-hand `Files List` tree with locale-aware sorting, automatic file deduplication, drag-and-drop for `.mkv`, `.mka`, `.mks`, `.mk3d`, `.webm` files and folders (recursively scanned), tri-state `Attachments (N)` toggle, multi-file selection with `Delete` removal, and right-hand `Batch Extract` live-synced across all loaded files.
- **Modern Codec Support:** Automatic extensions for H.264, HEVC/H.265, AV1, VP8/VP9, Dolby TrueHD (`.thd`), E-AC-3 (`.eac3`), AC-3, DTS, Opus, FLAC, AAC, ALAC, SRT, ASS/SSA, WebVTT (`.vtt`), PGS (`.sup`), VobSub, and safe `.bin` fallback.
- **Inviska Filename Parity & Collision Safety:** Extracts tracks using `<baseName>_track<id>[_<sanitizedName>][.<lang>].<ext>` with the language code immediately preceding the file extension, optional track names, ISO 639-2 or BCP 47 IETF codes, XML or OGM Simple chapters, optional `Fonts/` subfolder for attachments, `timestamps_v2` timecodes, `cues`, and configurable existing-file handling (`Overwrite`, `Skip`, or `Auto-rename`).
- **1-Click Official MKVToolNix Installer/Updater:** Automatically discovers existing installs (Custom Directory, App-Managed, Apple Silicon Homebrew, `/Applications/MKVToolNix*.app`, or MacPorts), checks `mkvtoolnix.download` for updates, and installs/updates the official Apple Silicon `MKVToolNix.app` into `~/Library/Application Support/ReInviska/MKVToolNix.app` without requiring Homebrew or `sudo`.
- **Single-Pass Extraction & Live Progress:** Executes one multi-mode `mkvextract --gui-mode` invocation per file with real-time per-file and overall batch progress bars, collapsible command/warning/error log, and clean `SIGTERM` cancellation.

## First Launch (Ad-Hoc Signed Build)

Prebuilt releases of **Re:Inviska** are free and ad-hoc signed (without a paid Apple Developer ID certificate). On first launch, macOS Gatekeeper will warn that the app cannot be verified:

1. Open `Re.Inviska-arm64.dmg` and drag **Re.Inviska.app** into **Applications**.
2. Try opening **Re:Inviska** once (dismiss the Gatekeeper warning dialog).
3. Open **System Settings → Privacy & Security**, scroll down to the **Security** section, and click **Open Anyway** next to **Re:Inviska**.
4. Confirm **Open** in the prompt — macOS will remember your choice for future launches.

## Building from Source

Re:Inviska uses pure Swift Package Manager (`Package.swift`) with zero third-party dependencies and no Xcode project files.

```bash
git clone https://github.com/MobiusGT/Re.Inviska.git
cd Re.Inviska

# Run the Swift Testing unit & integration test suite
swift test

# Build release arm64 binary, assemble dist/Re.Inviska.app, ad-hoc sign, and create dist/Re.Inviska-arm64.dmg + .sha256
VERSION=1.0.0 ./scripts/package-dmg.sh
```

To run the app directly during development:

```bash
swift run ReInviska
```

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Add Files… | `⌘O` |
| Add Directory… | `⌥⌘O` |
| Remove Selected File(s) | `⌫` (`Delete`) |
| Clear List | `⇧⌘C` |
| Set Output Directory… | `⇧⌘O` |
| Begin Extract | `⇧⌘B` |
| Show Extraction Log & mkvmerge Output | `⌘L` |
| Dismiss Log / JSON Sheet | `Esc` |
| Settings… | `⌘,` |
| Quit Re:Inviska | `⌘Q` |

## License & Acknowledgments

Released under the [MIT License](LICENSE). Inspired by [Inviska MKV Extract](https://www.inviska.com/mkvextract/) and powered by [MKVToolNix](https://mkvtoolnix.download/).
