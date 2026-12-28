# Re:Inviska File Map

- **Architecture:** `ReInviska` (app entry, scenes, menu commands) → `ReInviskaCore` (`ViewModels`, `Views`, `Support` on `@MainActor`) → pure `Sendable` `Models` & `Services` (direct `ProcessRunner` calls, no shell, no SwiftData, zero third-party packages).
- **Skip paths:** Ignore `.build/`, `dist/`, `.swiftpm/`, and local git-ignored `/.llm-work-log.md`.
- **Navigation:** Read this map first when locating unfamiliar files/symbols; prefer `swift-lsp` over broad greps. For files >500 lines (`AppViewModel.swift`, `MKVExtractRunner.swift`, `AppViewModelTests.swift`, `MKVExtractRunnerTests.swift`, `FilenameFormatterTests.swift`), jump to symbol definitions or `MARK:` sections instead of reading end to end. Split per-subsystem `FILE-MAP.md` sub-maps once this root map approaches 100 lines rather than dropping entries.

## Subsystem maps

- [Services](Services/FILE-MAP.md) covers inspection, extraction, header editing, tools, conversion, `StreamContainerWrapper.swift` passthrough and system services.
- [Views](Views/FILE-MAP.md) covers the main window, sheets, Settings, lists and reusable controls.

## Core, tests and distribution

`Layer → File Path → Key Symbols / Responsibilities` (repo-relative paths).

| Layer | File Path | Key Symbols / Responsibilities |
|-------|-----------|--------------------------------|
| App | `Sources/ReInviska/ReInviskaApp.swift` | `ReInviskaApp` scenes (main window, Settings) + `.reInviskaTheme`, `LaunchDefaults` (`NSTreatUnknownArgumentsAsOpen` off), `--demo-mode` / offline Settings, progress, editor and log previews, `ReInviskaAppDelegate` (open-file events, quit → `terminateAllActiveProcesses`), `AboutWindowController` |
| App | `Sources/ReInviska/ReInviskaCommands.swift` | `ReInviskaCommands`: menu bar commands driven by `MenuState` |
| Model | `Sources/ReInviskaCore/Models/Preferences.swift` | `AppConstants`, `ExtractionPreferences` (lenient `Codable`, `load(from:)` / `persist(to:)`, master-switch helpers), `UserDefaultsKey` (+ `persistedFileListPaths`), `FilenameStyle`, `LanguageCodeFormat`, `MediaServerSDHTagStyle`, `ChapterExportFormat`, `SubtitleConversionFormat`, `TrackDisplayDensity`, `ProgressBarStyle`, `AppAppearance`, `AppAccentColor`, `ChapterFormat`, `ExistingFileBehavior` / `FileCollisionPolicy`, `SettingsTab` |
| Model | `Sources/ReInviskaCore/Models/MKVModels.swift` | `MKVFile`, `MKVTrack` (`trackNumber` / legacy `number`, all 7 Matroska flags + `isEnabled`, rich `-J` metadata, `codecPrivateData`, `vfwFourCC`), `MKVAttachment`, `MKVTrackType`, `TriStateSelection` |
| Model | `Sources/ReInviskaCore/Models/MKVPropEditModels.swift` | `TrackPropertyEditPatch`, `TrackNameChange`, `TrackPropertyFieldDiff`, `TrackPropertyEditDiff`, `FilePropertyEditPlan`, `MKVPropEditFileResult`, `MKVPropEditBatchResult` |
| Model | `Sources/ReInviskaCore/Models/ExtractionModels.swift` | `ExtractionPlan` (+ `allAttachments`), `ExtractionPreFlightSummary` (bytes, collisions, free-space check, `formattedSummary`), `MKVExtractGUIMessage`, `ExtractionFileOutcome`, `ExtractionPostProcessingSummary`, `ExtractionFileResult`, `LogEntry` / `LogLevel`, `BatchRunState` |
| Model | `Sources/ReInviskaCore/Models/BatchExtractModels.swift` | `BatchExtractKey`/`BatchExtractItem` (positional); `BatchLanguageFlagKey`/`BatchLanguageFlagItem` (language, default, forced, SDH, commentary, original); `BatchCodecKey`/`BatchCodecItem`; `MKVTrack.normalizedLanguageCode` & `normalizedCodecLabel` |
| Model | `Sources/ReInviskaCore/Models/SelectionPreset.swift` | `SelectionTrackFlag`, `SelectionRule` (type, normalized ISO 639-1/2/BCP 47 language, flags, codec, substring/safe-regex name matching), `SelectionPreset` (`matches(_:)`, `applied(to:)`) |
| Model | `Sources/ReInviskaCore/Models/FilesListRow.swift` | `FilesListRow` / `FilesListRowID`: flattened Files List rows |
| Model | `Sources/ReInviskaCore/Models/ToolStatusModels.swift` | `ToolSource`, `ToolInstallState`, `MKVToolNixVersion`, `ToolDiscoveryResult` (optional `mkvpropeditURL`, `parsedVersion`, `isVersionSupported`, `versionWarning`), `InstallerProgress` |
| Intents | `Sources/ReInviskaCore/Intents/ReInviskaShortcuts.swift` | `ExtractWithPresetIntent` (`AppIntent`: preset resolution + headless extraction), `ExtractPresetResolution`, `ExtractWithPresetSummary`, `ReInviskaShortcutsProvider` (`AppShortcutsProvider`) |
| ViewModel | `Sources/ReInviskaCore/ViewModels/AppViewModel.swift` | `AppViewModel` (`@MainActor @Observable`): files, selection, `canEditTrackProperties`, `previewTrackPropertyEdits`, `applyTrackPropertyEdits` (re-inspection preserves selections), `loadAppPreferences(from:)` (Teal for an unset accent), `ExtractionPreferences.load`/`persist`, Batch Extract, Selection Presets, `preFlightSummary`, byte-weighted `overallBatchProgress` + smoothed `estimatedTimeRemaining`, 2-file SSD concurrent `TaskGroup` with pre-reserved batch paths, `failedFileIDs`/`retryFailedExtractions`, `saveExtractionLog(to:)`, relaunch file-list persistence, Modern Progress state machine (snapshot style, hover-pausable delay, click-outside, add-files, pinning, master-switch helpers), notifications/drag/font facades, `enterDemoSnapshotMode()`; `ExtractionMessageCoalescer` |
| ViewModel | `Sources/ReInviskaCore/ViewModels/MenuState.swift` | `MenuState`: menu enablement snapshot |
| Support | `Sources/ReInviskaCore/Support/ThemeStyling.swift` | `AppAppearance.colorScheme`, `AppAccentColor.tintColor` (teal `#5E9A8E`), `AppThemeController`, `.reInviskaTheme(_:)`, `ThemeMotion`, `ChromeTint` |
| Support | `Sources/ReInviskaCore/Support/DemoSnapshotData.swift` | `DemoLaunchOptions`, `DemoSnapshotData.makeDemoViewModel()`: offline dark-mode fixture with `--demo-modern-progress`, `--demo-header-editor`, `--demo-log` and `--demo-settings[=tab]` (in-memory defaults, stub update transport, `~/` paths only) |
| Resources | `Package.swift`, `Sources/ReInviskaCore/Resources/Localizable.xcstrings` | English source catalog processed for `Bundle.module` in ReInviskaCore |
| Test | `Tests/ReInviskaCoreTests/LocalizationTests.swift` | Bundled English keys, compiled strings or raw catalog and interpolated file counts |
| Test | `Tests/ReInviskaCoreTests/FilenameFormatterTests.swift` | Naming, ISO 639-1, Media Server SDH/commentary/default + `.hi` guard, custom filename templates, sanitization/containment, Unicode/RLO/NFD-NFC checks, v1.1/v1.2 preferences & subfolder suites |
| Test | `Tests/ReInviskaCoreTests/MKVExtractRunnerTests.swift` | `MKVExtractRunnerTests` (`.serialized`: process, e2e including synthetic in-place header smoke test, staged conversion, batch dedup, ASS missing-font checks, single-pass AAC/video wrapping), `ParallelMKVExtractRunnerTests` (pure `resolvePlan` / `resolveBatchPlans` cross-file VobSub & conversion collision safety, `--raw`, link guards, APFS folding, `shellEscapedCommand`) |
| Test | `Tests/ReInviskaCoreTests/VolumeStorageServiceTests.swift` | SSD (`local && internal`) → 2, external/network/mixed/disabled → 1, non-file URLs, prospective directory ancestor resolution |
| Test | `Tests/ReInviskaCoreTests/ModernProgressStateTests.swift` | Style snapshotting mid-run, millisecond hover-pause/resume delay seam, click-outside & add-files first-trigger-wins, error/cancel pinning, manual-dismiss master-switch invariant |
| Test | `Tests/ReInviskaCoreTests/FontInstallerServiceTests.swift` | Temp-dir copy/sanitization + registrar invocation, non-font rejection, symlink/hard-link/containment guards, skip/autoRename/overwrite & identical collisions |
| Test | `Tests/ReInviskaCoreTests/CompletionNotificationServiceTests.swift` | Opted-out no-op, active/cancelled suppression, background delivery payloads, unbundled `swift test` safety, `AppViewModel` integration |
| Test | `Tests/ReInviskaCoreTests/ASSFontAnalyzerTests.swift` | `[V4+ Styles]`/`[V4 Styles]`, `@` prefix, `\fn`/`\r`/`\p` walking, `Comment:` exclusion, UTF-8/UTF-16 BOM, real CoreText read-only descriptors & fallback stems, missing-font sorting |
| Test | `Tests/ReInviskaCoreTests/FontDeduplicatorTests.swift` | Font extension/MIME classification, multi-chunk streaming SHA-256, identical-byte dedup, distinct-byte collision policies, pre-existing identical reuse, symlink/hard-link/containment guards |
| Test | `Tests/ReInviskaCoreTests/ChapterConverterTests.swift` | Nested `<ChapterAtom>` XML parsing, `.ffmetadata` escaping/END fallback, YouTube `<1h`/`>=1h`, Podcast 2.0 JSON v1.2.0, CUE 75fps/escaping, malformed/empty XML, chapter filenames |
| Test | `Tests/ReInviskaCoreTests/StreamContainerWrapperTests.swift` | Opt-in mappings, ADTS / Annex B, timestamps and B-frame ordering, decoded AAC/ALAC and AVC/HEVC round trips, failure and cancellation cleanup |
| Test | `Tests/ReInviskaCoreTests/SubtitleConverterTests.swift` | `targetExtension` bitmap/same-format guards, SRT ↔ WebVTT (`NOTE`/`STYLE`/`REGION`/cue-settings/`MM:SS.mmm`), ASS/SSA → SRT/WebVTT (tag/drawing strip, `\N`/`\h`, BOM, stable sort) |
| Test | `Tests/ReInviskaCoreTests/AppViewModelTests.swift` | `TrackPropertyViewModelTests` (edit guards, re-inspection, selection, batch rows and pre-flight), view-model flows with isolated `UserDefaults(suiteName:)`; Wave 1–3 preferences, Batch Extract rows, SelectionPreset CRUD/auto-apply, pre-flight & byte-weighted progress/ETA, 2-file concurrent SSD extraction, retry failed, log export, relaunch persistence, drag export, `ExtractWithPresetIntent`, update throttle, copyable command |
| Test | `Tests/ReInviskaCoreTests/SelectionPresetTests.swift` | `SelectionRule` language/codec/flag/substring/invalid-regex safety, `SelectionPreset` matching/application/Codable, `MKVTrack.normalizedCodecLabel` & `BatchCodecKey` / `BatchLanguageFlagKey` agreement |
| Test | `Tests/ReInviskaCoreTests/AppUpdateServiceTests.swift` | Offline stub transport: tag parsing, version compare, 512 KB cap, host/redirect pinning, `html_url` validation |
| Test | `Tests/ReInviskaCoreTests/SettingsTests.swift` | Track Info persistence and fallback, unset and saved accent, opt-in stream wrapping persistence, chapter output mapping, Unicode template edits, Classic, Media Server and Custom Template previews |
| Test | `Tests/ReInviskaCoreTests/DemoSnapshotDataTests.swift` | Demo fixture richness, no absolute home-directory paths, offline guards, mutually exclusive launch flags and weighted demo progress, theme mapping |
| Test | `Tests/ReInviskaCoreTests/MKVMergeInspectorTests.swift` | `mkvmerge -J` decoding: track number, all 7 Matroska flags, `enabled_track`, rich string/int metadata, VFW `WVC1` FourCC |
| Test | `Tests/ReInviskaCoreTests/MKVPropEditRunnerTests.swift` | Four-field allowlist, selector and diff accuracy, language validation, command quoting, file guards, cancellation and error isolation |
| Test | `Tests/ReInviskaCoreTests/CodecExtensionMapperTests.swift` | Parameterized full codec table, VFW FourCC (`WVC1` vs. non-VC-1), companion extensions, unknown `.bin` / `--raw` |
| Test | `Tests/ReInviskaCoreTests/TrackDisplayTests.swift` | Localized languages, codec and resolution labels, channel layouts, badge density and missing values, filter disclosure and selection, Finder names and companions |
| Test | `Tests/ReInviskaCoreTests/TriStateCheckboxTests.swift` | Tri-state source mapping (single `onToggle` per click) |
| Test | `Tests/ReInviskaCoreTests/MKVToolNixInstallerServiceTests.swift` | Installer checksum, signature, and DMG mount verification |
| Test | `Tests/ReInviskaCoreTests/ToolDiscoveryServiceTests.swift` | 5-tier tool discovery priority, optional header editor & MKVToolNix minimum-version parser/check |
| Packaging | `Info.plist.in` | Complete app `Info.plist` (bundle ID, `ReInviska` executable, `Re:Inviska` names, arm64, macOS 26, Matroska/WebM document types) + default version |
| Script | `scripts/package-dmg.sh` | Version (`Info.plist.in` or validated `VERSION`) → arm64 release build → stage SwiftPM bundles and English strings → ad-hoc sign → `dmgbuild` → `hdiutil verify` and read-only resource check → `dist/` + `.sha256` |
| Script | `scripts/dmgbuild-settings.py` | `dmgbuild` settings (`-D app/background/badge_icon`): UDZO HFS+, 600×400 window, icon positions, badged volume icon |
| Script | `scripts/generate-dmg-background.swift` | DMG background renderer (1x + 2x PNG): arrow, instructions, label plates, Gatekeeper hint |
| Script | `scripts/generate-icon.swift` | App icon renderer (teal `#5E9A8E` on dark) |
| CI | `.github/workflows/release.yml` | Only workflow, manual `workflow_dispatch`: validate version, refuse existing tag/release, test, package, verify, attest DMG provenance, `gh release create` |
| Reference | `docs/reference/codec-extensions.md` | Clean-room Matroska `codec_id` → extension table, VFW FourCC rule, VobSub companion atomicity, and `--raw` per-track scoping |
| Reference | `docs/reference/ass-font-usage.md` | Clean-room ASS/SSA style/override/drawing-mode font usage spec and read-only CoreText attachment inspection rules |
| Docs | `AGENTS.md`, `CLAUDE.md`, `README.md` | Agent contract, Claude entry point, user docs (centered icon, dark screenshots, install, AI disclosure) |
| Assets | `docs/Banner.png`, `docs/app-icon.png`, `docs/screenshots/{main,preferences,tools}-dark.png` | Legacy banner, README app icon (512×512), and `--demo-mode` dark-mode 2x window captures |
