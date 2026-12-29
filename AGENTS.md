<!-- PROJECT_ID: re-inviska | REPO: Re.Inviska -->
Guardrail: Every coding/implementation prompt (any prompt that edits files, writes code, or runs builds/tests) must begin with a matching `PROJECT_ID: re-inviska` on Line 1. If `PROJECT_ID` is missing or does not match `re-inviska` on such a prompt, STOP IMMEDIATELY without reading files, editing code, or running commands, and reply ONLY with: `WRONG PROJECT: Prompt targets <X>, but this workspace is re-inviska.` Do NOT trigger this guardrail on pure planning, brainstorming, or Q&A prompts.

# AGENTS.md

Guidance for coding agents working on **Re:Inviska**, a native macOS front end for MKVToolNix's
`mkvextract`. Code map (link only, never inline): [`docs/FILE-MAP.md`](docs/FILE-MAP.md). Local work log: `/.llm-work-log.md`.

## Naming & Branding Conventions

- **User-facing app name:** Always `Re:Inviska` (main window title, `CFBundleDisplayName`, `CFBundleName`, About panel, Settings footer, `README.md`).
- **GitHub URL:** `https://github.com/MobiusGT/Re.Inviska`
- **Filesystem & Swift identifiers (no colons):**
  - SwiftPM targets: `ReInviskaCore` (library), `ReInviska` (executable), `ReInviskaCoreTests` (tests)
  - Bundle identifier: `com.mobiusgt.reinviska`
  - Managed MKVToolNix path: `~/Library/Application Support/ReInviska/MKVToolNix.app`
  - Packaged artifacts: `dist/Re.Inviska.app` and `dist/Re.Inviska-arm64.dmg` (volume name `Re.Inviska`)

## Permanent Project Constraints

- **Platform:** macOS 26.0+ (`platforms: [.macOS(.v26)]`), Apple Silicon `arm64` only. Never add x86_64 or universal slices.
- **Language:** Swift 6 language mode with strict concurrency. `@MainActor` + `@Observable` view models,
  `Sendable` models/services, **zero compiler warnings** in every target, tests included.
- **Package:** Pure Swift Package Manager (`// swift-tools-version: 6.2`). Zero third-party Swift packages,
  no XcodeGen, no `.xcodeproj` / `.xcworkspace`.
- **Frameworks (Apple SDK allowlist):** `SwiftUI`, `AppKit`, `Foundation`, `Observation`, `Combine`,
  `UniformTypeIdentifiers`, `Compression`, `CryptoKit`, `CoreText`, `UserNotifications`, `AppIntents`,
  `AVFoundation`, `os`, `Darwin`; `Testing` in tests.
- **Persistence:** No SwiftData or Core Data. Preferences live in `UserDefaults` under `UserDefaultsKey`
  (`Sources/ReInviskaCore/Models/Preferences.swift`). v1.0.0 key raw values are **frozen**: renaming
  one silently resets that setting for every existing install. New `ExtractionPreferences` fields need a
  default value, a `decodeIfPresent` fallback in `init(from:)`, and `load(from:)` / `persist(to:)` entries.
- **FOSS Reference & MIT License Hygiene:** License is MIT (`LICENSE`); vendor no code under other licenses.
  Never clone or browse raw external GPL repositories during coding runs; use only distilled
  `docs/reference/<feature>.md` specs (behavior/UX references only for GPL tools such as MKVToolNix,
  Inviska, or Subtitle Edit; MIT projects and public specs like RFC 9559 may be ported/referenced directly).
- **UI material:** Keep scrollable content (`Files List`, `Batch Extract`, Settings forms, log views) crisp with
  semantic backgrounds (`textBackgroundColor` / `controlBackgroundColor`). Never apply `.glassEffect()` to scrollable lists.
- **Filename compatibility:** `FilenameStyle.inviskaClassic` must keep Inviska v11 / Re:Inviska v1.0.0 naming
  (`<base>_track<id>[_<name>][.<lang>].<ext>`) when `appendForcedTag` is off. `.forced` always sits after the
  language code and right before the extension.

## Distribution & Release

- **FOSS, unsigned/ad-hoc:** release builds are ad-hoc signed (`codesign --sign -`), not notarized, not sandboxed.
  No Developer ID, provisioning profiles, or paid-account steps.
- **Gatekeeper note:** `README.md` must always keep the first-launch install note (drag to Applications,
  then System Settings → Privacy & Security → **Open Anyway**) and the `shasum -a 256 -c` checksum step.
- **App manifest & version:** repo-root `Info.plist.in` is the complete `Info.plist` and the default release version
  (`CFBundleShortVersionString` = `CFBundleVersion`). `package-dmg.sh` copies it verbatim; an explicit `VERSION`
  override (`^[0-9]+(\.[0-9]+){1,3}$`) is stamped into the staged copy with `PlistBuddy`, never into the template.
- **App Intents:** SwiftPM emits no `Metadata.appintents`, so `package-dmg.sh` extracts it from `ReInviskaShortcuts.swift`
  (Xcode required). Keep every `AppIntent` in that file, or Shortcuts cannot find it.
- **Release workflow:** `.github/workflows/release.yml` is the only workflow: `workflow_dispatch` only (optional
  `version`, blank → `Info.plist.in`), input reaches the shell via `env:` only, refuses an existing tag/release, runs
  `swift test` + `package-dmg.sh` + the four checks, then `gh release create --target "$GITHUB_SHA"`. No push/PR CI.
- **DMG:** built with `dmgbuild` (`>=1.6.7`, `scripts/dmgbuild-settings.py`): UDZO HFS+, 600×400 window, 128 pt icons,
  badged volume icon, plus a `.sha256` sidecar naming the bare DMG file (check it from `dist/`). The background
  (`scripts/generate-dmg-background.swift`, 1x + 2x) draws the arrow and light label plates (Finder draws labels black
  on pictures); keep its constants in sync with the settings.
- **Screenshots:** `docs/screenshots/` holds only dark-mode 2x window captures (`main-dark.png`, `preferences-dark.png`,
  `tools-dark.png`) of `dist/Re.Inviska.app` launched with `--demo-mode [--demo-settings=<tab>]
  -ApplePersistenceIgnoreState YES` (add `--demo-scroll-bottom` for `--demo-settings=preferences`) using fixed mock files/tracks, no real user paths or media, taken by window ID
  (`screencapture -o -l`), never hand-edited. `docs/app-icon.png` is `icon_256x256@2x.png` from `generate-icon.swift`.

## Security Invariants

- **No shell:** Never invoke `/bin/sh -c` (or any shell) for `mkvmerge`, `mkvextract`, `mkvpropedit`, `hdiutil`,
  `xattr`, `codesign`, or `brew`. Always pass direct `Process.arguments` arrays via `ProcessRunner`.
- **Approved `mkvpropedit` scope (v1.2.0):** Strictly limited to in-place editing of Language, Default, Track Name,
  and Forced behind a dry-run diff + explicit confirmation.
- **Copyable commands are display-only:** `MKVExtractRunner.shellEscapedCommand(executablePath:arguments:)` (POSIX
  single quotes, `'` → `'\''`) and `displayCommandString` feed logs/clipboard; their output is never executed.
- **Source paths:** file URLs only, normalized to absolute `/` paths; reject anything that would start with `-` or `@`
  (argument/response-file injection). Track and attachment IDs must be non-negative.
- **Output containment:** every output name passes `FilenameFormatter.sanitize` (Unicode scalar level: `/` `:` `\` → `_`,
  control/format characters dropped) plus `safeBaseName` / `attachmentFilename` dotfile neutralization, and every path
  goes through `containedOutputURL`, so it is a direct child of its expected directory (root, per-file subfolder, or `Fonts/`).
- **Scalar-level dot checks:** use `FilenameFormatter.hasLeadingDot`, never `String.hasPrefix(".")`: a dot fused with a
  combining mark (`".\u{034F}zshrc"`) is one `Character` and slips past grapheme-level checks.
- **Symlinks & companions:** `MKVExtractRunner.extract` creates the per-file subfolder and `Fonts/` one level at a time
  and throws `MKVExtractRunnerError.outputDirectoryEscapesContainment` if any level resolves outside the output directory.
  Pre-launch link/special-file checks run on every primary output AND companion output (e.g., VobSub `.idx`).
- **Collisions:** `resolvePlan` honors `existingFileBehavior` (Overwrite / Skip / Auto-rename), treats companion files
  (`.sub` + `.idx`) as an atomic unit, and disambiguates same-name tracks inside one `mkvextract` invocation.
- **MKVToolNix installer:** downloads only from `https://mkvtoolnix.download`, verifies SHA-256, requires an official
  Developer ID signature (TeamIdentifier / `spctl`), and rejects ad-hoc signed bundles.
- **Process lifecycle:** cancellation is SIGTERM → SIGKILL; `ProcessRunner.terminateAllActiveProcesses` runs on quit.
  Captured output, diagnostics, and logs stay bounded (byte, line, and entry caps).
- **Network:** only `mkvtoolnix.download`, `api.github.com/repos/MobiusGT/Re.Inviska` (app update check: `releases/latest`),
  and `github.com/MobiusGT/Re.Inviska` (release pages opened in the browser). `--demo-mode` makes no network calls. No telemetry,
  analytics, or user data leaves the machine.

## Build, Test & Packaging Commands

```bash
swift test                                    # All Swift Testing unit + integration tests
swift test --filter "FilenameFormatterTests|MKVExtractRunnerTests"   # Focused suites
swift build                                   # Debug build of every target (must be warning-free)
swift build -c release --arch arm64           # Release Apple Silicon binary
swift run ReInviska                           # Run the app during development
./scripts/package-dmg.sh                      # dist/Re.Inviska.app + dist/Re.Inviska-arm64.dmg + .sha256 (Info.plist.in version)
VERSION=1.2.0 ./scripts/package-dmg.sh        # Same, stamping an explicit version override
```

- **dmgbuild lookup:** `$DMGBUILD_BIN`, else `dmgbuild` on `PATH`, else a cached venv at `$DMGBUILD_VENV`
  (default `.build/dmgbuild-venv`, git-ignored) created on first use with `dmgbuild[badge_icons]>=1.6.7`.
- **Two-speed verification:** per milestone, run focused `swift test --filter …` plus `swift build`. Build `.app` / `.dmg`
  artifacts or run screenshot scripts only when the milestone is about packaging, release, or screenshots.
- **Tests:** Swift Testing only (`@Test(arguments:)`, `#expect`, `try #require`). New suites must be parallel-safe:
  isolated temp directories and `UserDefaults(suiteName:)`, no `.serialized`, no spawned processes in pure suites.
  `MKVExtractRunnerTests` stays `.serialized`. Call `ProcessRunner.terminateAllActiveProcesses` only inside an exit test
  (`#expect(processExitsWith:)`): it kills the tools of every suite in the process.
- **Code map & navigation:** Read [`docs/FILE-MAP.md`](docs/FILE-MAP.md) first when locating unfamiliar files/symbols
  (skip only when exact target paths or a stack trace are given). Keep the root map at ~60–100 lines (or a ~50–70 line
  root index linking to per-subsystem `FILE-MAP.md` files), splitting out sub-maps rather than dropping entries as files
  grow. Prefer `swift-lsp` (definition, references, symbols, diagnostics) over broad text greps; if the LSP index is
  stale, `swift build --build-tests` is the authoritative diagnostic.
- **Git workflow:** Commit directly on `main` (no feature branches). Never push, tag, or create releases unless explicitly instructed.

## Verification Checks (after packaging)

```bash
file dist/Re.Inviska.app/Contents/MacOS/ReInviska             # Must report arm64 only
codesign --verify --deep --strict dist/Re.Inviska.app         # Must succeed cleanly
hdiutil verify dist/Re.Inviska-arm64.dmg                      # Must succeed cleanly
(cd dist && shasum -a 256 -c Re.Inviska-arm64.dmg.sha256)     # Must report Re.Inviska-arm64.dmg: OK
```

## Stop & Escalation Triggers

Stop and ask the user before continuing when a task would:

- run a coding/implementation prompt with a missing or mismatched `PROJECT_ID` (see the guardrail on Line 2: reply with the `WRONG PROJECT` line only);
- add a third-party package, SwiftData/Core Data, an Xcode project, a sandbox entitlement, or notarization;
- clone or browse raw external GPL repositories, or vendor non-MIT code;
- rename or delete a frozen v1.0.0 `UserDefaultsKey` raw value, or change `.inviskaClassic` output names;
- invoke a shell for external tools, expand `mkvpropedit` beyond Language/Default/Track Name/Forced with dry-run diff + confirmation, or weaken any security invariant above;
- edit files outside the prompt's stated scope (including to make a failing test pass);
- leave a compiler warning or failing test that cannot be fixed in scope;
- push, tag, create a GitHub Release, force-push, rewrite history, or delete branches (local commits on `main` only, unless told).

## Work Log (`/.llm-work-log.md`)

Local only and git-ignored; never commit it. Append one row per milestone (never rewrite earlier rows):

```markdown
| Date | Milestone | Provider | Tier | Files Changed | Verification Run | Audited By | Open Risks |
|------|-----------|----------|------|---------------|------------------|------------|------------|
| YYYY-MM-DD | 1A | <model/provider> | <tier> | <paths> | <exact commands + result> | <reviewer or "self"> | <risks or "none"> |
```
