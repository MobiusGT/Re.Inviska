# Re:Inviska File Map

- **Architecture:** `ReInviska` (app entry, scenes, menu commands) → `ReInviskaCore` (`ViewModels`, `Views`, `Support` on `@MainActor`) → pure `Sendable` `Models` & `Services` (direct `ProcessRunner` calls, no shell, no SwiftData, zero third-party packages).
- **Skip paths:** Ignore `.build/`, `dist/`, `.swiftpm/`, and local git-ignored `/.llm-work-log.md`.
- **Navigation:** Read this map first when locating unfamiliar files/symbols; prefer `swift-lsp` over broad greps. For files >500 lines (`AppViewModel.swift`, `MKVExtractRunner.swift`, `AppViewModelTests.swift`, `MKVExtractRunnerTests.swift`, `FilenameFormatterTests.swift`), jump to symbol definitions or `MARK:` sections instead of reading end to end. Split per-subsystem `FILE-MAP.md` sub-maps once this root map approaches 100 lines rather than dropping entries.

`Layer → File Path → Key Symbols / Responsibilities` (repo-relative paths).

| Layer | File Path | Key Symbols / Responsibilities |
|-------|-----------|--------------------------------|
| App | `Sources/ReInviska/ReInviskaApp.swift` | `ReInviskaApp` scenes (main window, Settings) + `.reInviskaTheme`, `LaunchDefaults` (`NSTreatUnknownArgumentsAsOpen` off), `--demo-mode` / `--demo-settings[=tab]`, `ReInviskaAppDelegate` (open-file events, quit → `terminateAllActiveProcesses`), `AboutWindowController` |
| App | `Sources/ReInviska/ReInviskaCommands.swift` | `ReInviskaCommands`: menu bar commands driven by `MenuState` |
| Model | `Sources/ReInviskaCore/Models/Preferences.swift` | `AppConstants`, `ExtractionPreferences` (lenient `Codable`, `load(from:)` / `persist(to:)`), `UserDefaultsKey`, `FilenameStyle` (`.inviskaClassic`, `.mediaServer`, `.customTemplate`), `LanguageCodeFormat` (`.iso639_2`, `.iso639_1`, `.bcp47`), `MediaServerSDHTagStyle`, `ChapterExportFormat`, `SubtitleConversionFormat`, `AppAppearance`, `AppAccentColor`, `ChapterFormat`, `ExistingFileBehavior`, `SettingsTab` |
| Model | `Sources/ReInviskaCore/Models/MKVModels.swift` | `MKVFile`, `MKVTrack` (all 7 Matroska flags + `isEnabled`, rich `-J` metadata, `codecPrivateData`, `vfwFourCC`), `MKVAttachment`, `MKVTrackType`, `TriStateSelection` |
| Model | `Sources/ReInviskaCore/Models/ExtractionModels.swift` | `ExtractionPlan`, `MKVExtractGUIMessage`, `ExtractionFileOutcome`, `LogEntry` / `LogLevel`, `BatchRunState` |
| Model | `Sources/ReInviskaCore/Models/BatchExtractModels.swift` | `BatchExtractKey`/`BatchExtractItem` (positional); `BatchLanguageFlagKey`/`BatchLanguageFlagItem` (language, default, forced, SDH, commentary, original); `BatchCodecKey`/`BatchCodecItem`; `MKVTrack.normalizedLanguageCode` & `normalizedCodecLabel` |
| Model | `Sources/ReInviskaCore/Models/SelectionPreset.swift` | `SelectionTrackFlag`, `SelectionRule` (type, normalized ISO 639-1/2/BCP 47 language, flags, codec, substring/safe-regex name matching), `SelectionPreset` (`matches(_:)`, `applied(to:)`) |
| Model | `Sources/ReInviskaCore/Models/FilesListRow.swift` | `FilesListRow` / `FilesListRowID`: flattened Files List rows |
| Model | `Sources/ReInviskaCore/Models/ToolStatusModels.swift` | `ToolSource`, `ToolInstallState`, `MKVToolNixVersion`, `ToolDiscoveryResult` (`parsedVersion`, `isVersionSupported`, `versionWarning`), `InstallerProgress` |
| Service | `Sources/ReInviskaCore/Services/FilenameFormatter.swift` | `iso639_1Code`, `resolvedLanguageCode`, `resolvedMediaServerSDHTag` (`.hi` guard), `trackFilename(…disambiguator:)`, `renderCustomTemplate`, `previewTrackFilename`/`previewRelativeOutputPath`, `perFileOutputDirectory`, `sanitize`, `safeBaseName`, `hasLeadingDot`, `containedOutputURL`, `attachmentOutputURL`, `uniqueOutputURL` |
| Service | `Sources/ReInviskaCore/Services/MKVExtractRunner.swift` | `resolvePlan` → `ResolvedExtractionCommand` (`outputFiles`, `companionOutputFiles`, `allOutputFiles`, `requiredDirectories`), atomic VobSub `.sub`+`.idx` collision/link safety, per-track `--raw` for unknown codecs, in-file disambiguation, `extract`, `parseGUILine`, `evaluateOutcome`, `shellEscapedCommand`, `displayCommandString`, `MKVExtractRunnerError` |
| Service | `Sources/ReInviskaCore/Services/MKVMergeInspector.swift` | `MKVMergeInspector`: `mkvmerge -J` parsing (all 7 flags, `enabled_track`, defensive string/int tag stats, VFW FourCC), `normalizedLocalPath` (`-`/`@` rejection), `fetchPrettyJSON` |
| Service | `Sources/ReInviskaCore/Services/ProcessRunner.swift` | `ProcessRunner.runStreaming` / `runAndCapture` (argument arrays, SIGTERM → SIGKILL, byte/line caps), `terminateAllActiveProcesses` |
| Service | `Sources/ReInviskaCore/Services/ToolDiscoveryService.swift` | `ToolDiscoveryService`, `ToolDiscoveryConfiguration`: 5-tier lookup, `minimumRecommendedVersion` (`v60.0.0`), `parseVersion(from:)`, `isVersionSupported`, `versionWarning(for:)` |
| Service | `Sources/ReInviskaCore/Services/MKVToolNixInstallerService.swift` | Official DMG download, SHA-256 + Developer ID / `spctl` verification, `hdiutil` mount, managed install |
| Service | `Sources/ReInviskaCore/Services/CodecExtensionMapper.swift` | `CodecMapping`, `CodecExtensionMapper`: `mapping(for:)`, `fileExtension(for:)`, `extractVFWFourCC`, `companionExtensions`, `requiresRawMode` |
| Service | `Sources/ReInviskaCore/Services/GzipDecompressor.swift` | `GzipDecompressor` (`Compression`): `latest-release.xml.gz` |
| Service | `Sources/ReInviskaCore/Services/SemanticVersion.swift` | `SemanticVersion`: version parsing and comparison |
| Service | `Sources/ReInviskaCore/Services/AppUpdateService.swift` | `AppUpdateService` (GitHub `releases/latest`, `api.github.com` pin, 512 KB cap, `html_url` validation), `AppUpdateTransport`, `AppUpdateRedirectDelegate`, `AppRelease`, `AppUpdateCheckStatus` |
| ViewModel | `Sources/ReInviskaCore/ViewModels/AppViewModel.swift` | `AppViewModel` (`@MainActor @Observable`): files, selection, `ExtractionPreferences.load`/`persist`, Batch Extract (positional, language/flag, codec, name/rule match), Selection Presets (CRUD, apply, inspection auto-apply), `beginExtraction`, `copyableCommand(for:)`, app update checks/banner, `enterDemoSnapshotMode()`; `ExtractionMessageCoalescer` |
| ViewModel | `Sources/ReInviskaCore/ViewModels/MenuState.swift` | `MenuState`: menu enablement snapshot |
| View | `Sources/ReInviskaCore/Views/MainWindowView.swift` | `MainWindowView`: split layout, Liquid Glass status banners (missing tools, app update), output folder, themed sheets |
| View | `Sources/ReInviskaCore/Views/FilesListView.swift` | `FilesListView` + Equatable row views, glass drop pill, `CopyCommandMenuItem`, `validatedDroppedFileURL` |
| View | `Sources/ReInviskaCore/Views/BatchExtractColumnView.swift` | `BatchExtractColumnView`: By Track Number + By Language & Flag tri-state rows |
| View | `Sources/ReInviskaCore/Views/ExtractionProgressSheet.swift` | Batch progress sheet with live progress, status, and cancel controls |
| View | `Sources/ReInviskaCore/Views/ExtractionLogView.swift` | Bounded extraction log view, `CopyCommandButton`, `Pasteboard` |
| View | `Sources/ReInviskaCore/Views/JSONInspectorSheet.swift` | On-demand `mkvmerge -J` pretty JSON viewer sheet |
| View | `Sources/ReInviskaCore/Views/AboutView.swift` | About panel (version, GitHub link, app update controls) |
| View | `Sources/ReInviskaCore/Views/Settings/*.swift` | `SettingsView` (+ `AppUpdateStatusLabel`, `AppUpdateActionButtons`), `PreferencesSettingsView`, `CommandLineToolsSettingsView` |
| View | `Sources/ReInviskaCore/Views/Components/*.swift` | `TriStateCheckbox` (SwiftUI multi-source `Toggle`, `Equatable`), `NoInitialFocusModifier` |
| Support | `Sources/ReInviskaCore/Support/ThemeStyling.swift` | `AppAppearance.colorScheme`, `AppAccentColor.tintColor` (teal `#5E9A8E`), `AppThemeController`, `.reInviskaTheme(_:)`, `ThemeMotion` |
| Support | `Sources/ReInviskaCore/Support/DemoSnapshotData.swift` | `DemoLaunchOptions`, `DemoSnapshotData.makeDemoViewModel()`: offline dark-mode fixture (in-memory defaults, stub update transport, `~/` paths only) |
| Test | `Tests/ReInviskaCoreTests/FilenameFormatterTests.swift` | Naming, ISO 639-1, Media Server SDH/commentary/default + `.hi` guard, custom filename templates, sanitization/containment, Unicode/RLO/NFD-NFC checks, v1.1/v1.2 preferences & subfolder suites |
| Test | `Tests/ReInviskaCoreTests/MKVExtractRunnerTests.swift` | `MKVExtractRunnerTests` (`.serialized`: process + e2e), `ParallelMKVExtractRunnerTests` (pure `resolvePlan`, VobSub `.sub`+`.idx` atomicity/link guard, `--raw` scoping, APFS folding/NFC-NFD, `shellEscapedCommand`) |
| Test | `Tests/ReInviskaCoreTests/AppViewModelTests.swift` | View-model flows with isolated `UserDefaults(suiteName:)`; preferences, language/flag/codec/name batch rows, SelectionPreset CRUD & inspection auto-apply, update throttle/banner, copyable command |
| Test | `Tests/ReInviskaCoreTests/SelectionPresetTests.swift` | `SelectionRule` language/codec/flag/substring/invalid-regex safety, `SelectionPreset` matching/application/Codable, `MKVTrack.normalizedCodecLabel` & `BatchCodecKey` / `BatchLanguageFlagKey` agreement |
| Test | `Tests/ReInviskaCoreTests/AppUpdateServiceTests.swift` | Offline stub transport: tag parsing, version compare, 512 KB cap, host/redirect pinning, `html_url` validation |
| Test | `Tests/ReInviskaCoreTests/DemoSnapshotDataTests.swift` | Demo fixture richness, no absolute home-directory paths, offline guards, launch flags, theme mapping |
| Test | `Tests/ReInviskaCoreTests/MKVMergeInspectorTests.swift` | `mkvmerge -J` decoding: all 7 Matroska flags, `enabled_track`, rich string/int metadata, VFW `WVC1` FourCC |
| Test | `Tests/ReInviskaCoreTests/CodecExtensionMapperTests.swift` | Parameterized full codec table, VFW FourCC (`WVC1` vs. non-VC-1), companion extensions, unknown `.bin` / `--raw` |
| Test | `Tests/ReInviskaCoreTests/TriStateCheckboxTests.swift` | Tri-state source mapping (single `onToggle` per click) |
| Test | `Tests/ReInviskaCoreTests/MKVToolNixInstallerServiceTests.swift` | Installer checksum, signature, and DMG mount verification |
| Test | `Tests/ReInviskaCoreTests/ToolDiscoveryServiceTests.swift` | 5-tier tool discovery priority & MKVToolNix minimum-version parser/check |
| Packaging | `Info.plist.in` | Complete app `Info.plist` (bundle ID, `ReInviska` executable, `Re:Inviska` names, arm64, macOS 26, Matroska/WebM document types) + default version |
| Script | `scripts/package-dmg.sh` | Version (`Info.plist.in` or validated `VERSION`) → arm64 release build → staged `.app` (ad-hoc sign) → `dmgbuild` → `hdiutil verify` → `dist/` + `.sha256` |
| Script | `scripts/dmgbuild-settings.py` | `dmgbuild` settings (`-D app/background/badge_icon`): UDZO HFS+, 600×400 window, icon positions, badged volume icon |
| Script | `scripts/generate-dmg-background.swift` | DMG background renderer (1x + 2x PNG): arrow, instructions, label plates, Gatekeeper hint |
| Script | `scripts/generate-icon.swift` | App icon renderer (teal `#5E9A8E` on dark) |
| CI | `.github/workflows/release.yml` | Only workflow, manual `workflow_dispatch`: validate version, refuse existing tag/release, test, package, verify, `gh release create` |
| Reference | `docs/reference/codec-extensions.md` | Clean-room Matroska `codec_id` → extension table, VFW FourCC rule, VobSub companion atomicity, and `--raw` per-track scoping |
| Docs | `AGENTS.md`, `CLAUDE.md`, `README.md` | Agent contract, Claude entry point, user docs (banner, dark screenshots, install, AI disclosure) |
| Assets | `docs/Banner.png`, `docs/app-icon.png`, `docs/screenshots/{main,preferences,tools}-dark.png` | README banner, app icon (512×512), and `--demo-mode` dark-mode 2x window captures |
