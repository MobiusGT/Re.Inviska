<p align="center">
  <img src="docs/app-icon.png" width="256" height="256" alt="Re:Inviska app icon">
</p>
<h1 align="center">Re:Inviska</h1>
<p align="center">Batch extraction for Matroska and WebM on Apple Silicon · macOS 26 or later · <a href="LICENSE">MIT</a></p>

Re:Inviska is a native SwiftUI front end for [MKVToolNix](https://mkvtoolnix.download/), inspired by Inviska MKV Extract. Drop in MKV, MKA, MKS, MK3D or WebM files, choose tracks by name, language, codec or flag, then extract video, audio, subtitles, chapters, tags and attachments.

## What’s new in v1.2.0

- **Scan tracks at a glance.** In Settings → Preferences → Appearance → Track Info, choose **Detailed** for technical badges or **Compact** for language, codec and essential flags. Badges move below the title when space runs out.
- **Follow a batch.** The Modern Liquid Glass tray shows overall and current-file progress, estimated time remaining and log controls. Hover to pause automatic dismissal. Retry failed files or use the Classic sheet.
- **Edit track headers.** Review the proposed changes and confirm before `mkvpropedit` writes Language, Default, Track Name or Forced in place. Make a backup first. Re:Inviska edits the originals without creating copies.
- **Wrap streams without re-encoding.** Opt in to `.m4a` for AAC or ALAC and `.mp4` for H.264 or H.265. Raw extraction remains the default.
- **Reuse selections.** Save a preset, apply it across files or run it from Shortcuts. Preview output names, convert text subtitles and check for missing ASS fonts.

<p align="center">
  <img src="docs/screenshots/main-dark.png" width="960" alt="Detailed track badges, Batch Extract and the two-meter Modern tray">
  <br><sub>Pick tracks on the left, select across files on the right and follow both progress meters below.</sub>
</p>

| Preferences | Command-Line Tools |
| :---: | :---: |
| <img src="docs/screenshots/preferences-dark.png" width="420" alt="Track Info and Modern dismissal settings"><br><sub>Choose badge detail and when the tray closes.</sub> | <img src="docs/screenshots/tools-dark.png" width="420" alt="Detected MKVToolNix executables and installer"><br><sub>Check tool versions or install MKVToolNix.</sub> |

## Install

1. Download `Re.Inviska-arm64.dmg` and `Re.Inviska-arm64.dmg.sha256` from [GitHub Releases](https://github.com/MobiusGT/Re.Inviska/releases/latest).
2. In the download folder, check the checksum. For builds published with provenance, verify the attestation with GitHub CLI too.

   ```zsh
   shasum -a 256 -c Re.Inviska-arm64.dmg.sha256
   gh attestation verify Re.Inviska-arm64.dmg -R MobiusGT/Re.Inviska
   ```

3. Once the checksum reports `OK`, open the DMG and drag **Re.Inviska.app** to **Applications**.
4. **First launch** may be blocked by Gatekeeper because the app is ad-hoc signed and unnotarized. Open it once, dismiss the warning, then go to **System Settings → Privacy & Security → Open Anyway**.
5. Re:Inviska detects existing MKVToolNix installations. If needed, use **Settings → Command-Line Tools → MKVToolNix Installer**.

## Build from source

Use Swift 6.2 or later and the macOS 26 SDK or later on Apple Silicon. The Swift package has no third-party dependencies. Install MKVToolNix to run integration tests.

```zsh
git clone https://github.com/MobiusGT/Re.Inviska.git
cd Re.Inviska
swift build
swift test
swift run ReInviska
./scripts/package-dmg.sh
```

The packaging script needs Xcode for the Shortcuts metadata. It reads `Info.plist.in`, uses a cached `dmgbuild` environment when needed and writes the app, DMG and checksum to `dist/`. Screenshots use the offline `--demo-mode` fixture.

## Credits and AI disclosure

Thanks to Moritz Bunkus and the MKVToolNix contributors. Development and review used Claude Opus 5.5, GPT-6.3 Astra High and Gemini 4 Neon.
