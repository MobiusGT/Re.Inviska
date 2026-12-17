# Re:Inviska File Map

`Layer → File Path → Key Symbols / Responsibilities`. Paths are repo-relative. Keep this file at about 50 lines.

| Layer | File Path | Key Symbols / Responsibilities |
|-------|-----------|--------------------------------|
| App | `Sources/ReInviska/ReInviskaApp.swift` | `ReInviskaApp` scenes (main window, Settings) + `.reInviskaTheme`, `LaunchDefaults` (stray argv tokens never open as files, so the main window always presents), `--demo-mode` / `--demo-settings[=tab]` (`DemoSettingsLauncher`), `ReInviskaAppDelegate` (open-file events, quit → `terminateAllActiveProcesses`), `AboutWindowController` |
| App | `Sources/ReInviska/ReInviskaCommands.swift` | `ReInviskaCommands`: menu bar commands driven by `MenuState` |
| Model | `Sources/ReInviskaCore/Models/Preferences.swift` | `AppConstants`, `ExtractionPreferences` (lenient `Codable`, `load(from:)` / `persist(to:)`), `UserDefaultsKey`, `FilenameStyle`, `AppAppearance`, `AppAccentColor`, `ChapterFormat`, `LanguageCodeFormat`, `ExistingFileBehavior`, `SettingsTab` |
| Model | `Sources/ReInviskaCore/Models/MKVModels.swift` | `MKVFile`, `MKVTrack` (`isForced`, `language`, `languageIETF`), `MKVAttachment`, `MKVTrackType`, `TriStateSelection` |
| Model | `Sources/ReInviskaCore/Models/ExtractionModels.swift` | `ExtractionPlan`, `MKVExtractGUIMessage`, `ExtractionFileOutcome`, `LogEntry` / `LogLevel`, `BatchRunState` |
| Model | `Sources/ReInviskaCore/Models/BatchExtractModels.swift` | `BatchExtractKey`, `BatchExtractItem` (positional rows); `BatchLanguageFlagKey`, `BatchLanguageFlagItem`, `MKVTrack.normalizedLanguageCode` (language/flag rows) |
| Model | `Sources/ReInviskaCore/Models/FilesListRow.swift` | `FilesListRow` / `FilesListRowID`: flattened Files List rows |
| Model | `Sources/ReInviskaCore/Models/ToolStatusModels.swift` | `ToolSource`, `ToolInstallState`, `ToolDiscoveryResult`, `InstallerProgress` |
| Service | `Sources/ReInviskaCore/Services/FilenameFormatter.swift` | `trackFilename(…disambiguator:)`, `previewTrackFilename(preferences:)`, `perFileOutputDirectory`, `sanitize`, `safeBaseName`, `hasLeadingDot`, `containedOutputURL`, `attachmentOutputURL`, `uniqueOutputURL` |
| Service | `Sources/ReInviskaCore/Services/MKVExtractRunner.swift` | `resolvePlan` → `ResolvedExtractionCommand` (`requiredDirectories`), in-file track disambiguation, `extract` (contained dir creation), `parseGUILine`, `evaluateOutcome`, `shellEscapedCommand`, `displayCommandString`, `MKVExtractRunnerError` |
| Service | `Sources/ReInviskaCore/Services/MKVMergeInspector.swift` | `MKVMergeInspector`: `mkvmerge -J` parsing, `normalizedLocalPath` (`-`/`@` rejection), `fetchPrettyJSON` |
| Service | `Sources/ReInviskaCore/Services/ProcessRunner.swift` | `ProcessRunner.runStreaming` / `runAndCapture` (argument arrays, SIGTERM → SIGKILL, byte/line caps), `terminateAllActiveProcesses` |
| Service | `Sources/ReInviskaCore/Services/ToolDiscoveryService.swift` | `ToolDiscoveryService`, `ToolDiscoveryConfiguration`: managed / custom / Homebrew `mkvmerge` + `mkvextract` lookup |
| Service | `Sources/ReInviskaCore/Services/MKVToolNixInstallerService.swift` | Official DMG download, SHA-256 + Developer ID / `spctl` verification, `hdiutil` mount, managed install |
| Service | `Sources/ReInviskaCore/Services/CodecExtensionMapper.swift` | `CodecExtensionMapper.fileExtension(for:)`: codec ID → output extension |
| Service | `Sources/ReInviskaCore/Services/GzipDecompressor.swift` | `GzipDecompressor` (`Compression`): `latest-release.xml.gz` |
| Service | `Sources/ReInviskaCore/Services/SemanticVersion.swift` | `SemanticVersion`: version parsing and comparison |
| Service | `Sources/ReInviskaCore/Services/AppUpdateService.swift` | `AppUpdateService` (GitHub `releases/latest`, `api.github.com` pin, 512 KB cap, `html_url` validation), `AppUpdateTransport` seam, `AppUpdateRedirectDelegate`, `AppRelease`, `AppUpdateCheckStatus` |
| ViewModel | `Sources/ReInviskaCore/ViewModels/AppViewModel.swift` | `AppViewModel` (`@MainActor @Observable`): files, selection, `ExtractionPreferences.load`/`persist`, Batch Extract (positional + language/flag), `beginExtraction` (Dock bounce), `copyableCommand(for:)`, app update checks/banner, `enterDemoSnapshotMode()` (offline guards); `ExtractionMessageCoalescer` |
| ViewModel | `Sources/ReInviskaCore/ViewModels/MenuState.swift` | `MenuState`: menu enablement snapshot |
| View | `Sources/ReInviskaCore/Views/MainWindowView.swift` | `MainWindowView`: split layout, Liquid Glass status banners (missing tools, app update), output folder, themed sheets |
| View | `Sources/ReInviskaCore/Views/FilesListView.swift` | `FilesListView` + Equatable row views, glass drop pill, `CopyCommandMenuItem`, `validatedDroppedFileURL` (drop validation) |
| View | `Sources/ReInviskaCore/Views/BatchExtractColumnView.swift` | `BatchExtractColumnView`: By Track Number + By Language & Flag tri-state rows |
| View | `Sources/ReInviskaCore/Views/ExtractionProgressSheet.swift`, `ExtractionLogView.swift` | Batch progress sheet; bounded extraction log; `CopyCommandButton`, `Pasteboard` |
| View | `Sources/ReInviskaCore/Views/JSONInspectorSheet.swift`, `AboutView.swift` | On-demand `mkvmerge -J` viewer; About panel (version, app update controls) |
| View | `Sources/ReInviskaCore/Views/Settings/*.swift` | `SettingsView` (+ `AppUpdateStatusLabel`, `AppUpdateActionButtons`), `PreferencesSettingsView` (filename preview, accent swatches), `CommandLineToolsSettingsView` |
| Support | `Sources/ReInviskaCore/Support/ThemeStyling.swift` | `AppAppearance.colorScheme`, `AppAccentColor.tintColor` (teal `#5E9A8E`), `AppThemeController` (`NSApp.appearance`), `.reInviskaTheme(_:)`, `ThemeMotion` (reduce-motion-aware springs) |
| Support | `Sources/ReInviskaCore/Support/DemoSnapshotData.swift` | `DemoLaunchOptions`, `DemoSnapshotData.makeDemoViewModel()`: offline dark-mode fixture (in-memory defaults, stub update transport, `~/` paths only) |
| View | `Sources/ReInviskaCore/Views/Components/*.swift` | `TriStateCheckbox` (SwiftUI multi-source `Toggle`: follows `.tint`, `Equatable`), `NoInitialFocusModifier` |
| Test | `Tests/ReInviskaCoreTests/FilenameFormatterTests.swift` | Naming, sanitization, containment; nested v1.1.0 suites: preferences compatibility, `.forced` × styles, per-file subfolder |
| Test | `Tests/ReInviskaCoreTests/MKVExtractRunnerTests.swift` | `MKVExtractRunnerTests` (`.serialized`: process + e2e), `ParallelMKVExtractRunnerTests` (pure `resolvePlan`, disambiguation, `shellEscapedCommand`, symlink containment) |
| Test | `Tests/ReInviskaCoreTests/AppViewModelTests.swift` | View-model flows with isolated `UserDefaults(suiteName:)`; nested v1.1.0 suites: preferences, language/flag batch, update throttle/banner, copyable command |
| Test | `Tests/ReInviskaCoreTests/AppUpdateServiceTests.swift` | Offline stub transport: tag parsing, version compare, 512 KB cap, host/redirect pinning, `html_url` validation |
| Test | `Tests/ReInviskaCoreTests/DemoSnapshotDataTests.swift` | Demo fixture richness, no `/Users/` paths, offline guards, launch flags, theme mapping |
| Test | `Tests/ReInviskaCoreTests/MKVMergeInspectorTests.swift`, `CodecExtensionMapperTests.swift`, `TriStateCheckboxTests.swift` | `mkvmerge -J` parsing; codec → extension table; tri-state source mapping (one `onToggle` per click) |
| Test | `Tests/ReInviskaCoreTests/MKVToolNixInstallerServiceTests.swift`, `ToolDiscoveryServiceTests.swift` | Installer checksum/signature/mount; tool discovery |
| Packaging | `Info.plist.in` | Complete app `Info.plist` (bundle ID, `ReInviska` executable, `Re:Inviska` names, arm64, macOS 26, Matroska/WebM document types) + default version |
| Script | `scripts/package-dmg.sh` | Version (`Info.plist.in` or validated `VERSION`) → arm64 release build → staged `.app` (ad-hoc sign) → `dmgbuild` → `hdiutil verify` + read-only content check → `dist/` + `.sha256` (bare DMG name) |
| Script | `scripts/dmgbuild-settings.py` | `dmgbuild` settings (`-D app/background/badge_icon`): UDZO HFS+, 600×400 window, icon positions, badged volume icon |
| Script | `scripts/generate-dmg-background.swift` | DMG background renderer (1x + 2x PNG): arrow, instructions, label plates, Gatekeeper hint |
| Script | `scripts/generate-icon.swift` | App icon renderer (teal `#5E9A8E` on dark) |
| CI | `.github/workflows/release.yml` | Only workflow, manual `workflow_dispatch`: validate version, refuse existing tag/release, test, package, verify, `gh release create` |
| Docs | `AGENTS.md`, `CLAUDE.md`, `README.md` | Agent contract, Claude entry point, user docs (banner, dark screenshots, install, AI disclosure) |
| Assets | `docs/Banner.png`, `docs/app-icon.png`, `docs/screenshots/{main,preferences,tools}-dark.png` | README banner, app icon (512×512) and `--demo-mode` dark-mode 2x window captures |
