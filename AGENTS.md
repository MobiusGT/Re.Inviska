# AGENTS.md

Guidance for coding agents working on **Re:Inviska**.

## Naming & Branding Conventions

- **User-facing app name:** Always `Re:Inviska` (main window title, `CFBundleDisplayName`, `CFBundleName`, About panel, Settings footer, `README.md`).
- **GitHub URL:** `https://github.com/MobiusGT/Re.Inviska`
- **Filesystem & Swift identifiers (no colons):**
  - SwiftPM targets: `ReInviskaCore` (library), `ReInviska` (executable), `ReInviskaCoreTests` (tests)
  - Bundle identifier: `com.mobiusgt.reinviska`
  - Managed MKVToolNix path: `~/Library/Application Support/ReInviska/MKVToolNix.app`
  - Packaged artifacts: `dist/Re.Inviska.app` and `dist/Re.Inviska-arm64.dmg` (volume name `Re.Inviska`)

## Architecture Rules

- Pure Swift Package Manager (`// swift-tools-version: 6.2`), `platforms: [.macOS(.v26)]`, Apple Silicon (`arm64`) only.
- Zero third-party dependencies, no XcodeGen, no `.xcodeproj`.
- Apple frameworks only (`SwiftUI`, `Foundation`, `AppKit`, `UniformTypeIdentifiers`, `Compression`).
- Swift 6 strict concurrency (`@MainActor` + `@Observable` view models, `Sendable` models/services, zero warnings).
- Never invoke `/bin/sh -c` for `mkvmerge`, `mkvextract`, `hdiutil`, `xattr`, or `brew`; always pass direct `Process.arguments` arrays via `ProcessRunner`.
- Keep scrollable content (`Files List`, `Batch Extract`, Settings forms, log views) crisp with semantic backgrounds (`textBackgroundColor` / `controlBackgroundColor`) — never apply `.glassEffect()` to scrollable lists.

## Build, Test & Packaging Commands

```bash
# Run all Swift Testing unit tests
swift test

# Build release Apple Silicon binary
swift build -c release --arch arm64

# Run app during development
swift run ReInviska

# Package dist/Re.Inviska.app (ad-hoc signed, no sandbox) + dist/Re.Inviska-arm64.dmg + .sha256
VERSION=1.0.0 ./scripts/package-dmg.sh
```

## Verification Checks

After packaging, verify all four checks succeed cleanly:

```bash
file dist/Re.Inviska.app/Contents/MacOS/ReInviska             # Must report arm64 only
codesign --verify --deep --strict dist/Re.Inviska.app         # Must succeed cleanly
hdiutil verify dist/Re.Inviska-arm64.dmg                      # Must succeed cleanly
shasum -a 256 -c dist/Re.Inviska-arm64.dmg.sha256             # Must report OK
```
