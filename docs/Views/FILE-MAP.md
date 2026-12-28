# Re:Inviska Views

[Root file map](../FILE-MAP.md) · All paths are relative to the repository root.

| Layer | File Path | Key Symbols / Responsibilities |
|-------|-----------|--------------------------------|
| Support | `Sources/ReInviskaCore/Views/Localization.swift` | `localized` resolves view strings in the core SwiftPM resource bundle |
| View | `Sources/ReInviskaCore/Views/MainWindowView.swift` | `MainWindowView`: grouped toolbar with Edit Track Headers…, tool version/install and app update banners, pre-flight bar, Classic sheet / integrated Modern tray, `TrayClickRegion` window-scoped dismissal |
| View | `Sources/ReInviskaCore/Views/TrackPropertyEditorSheet.swift` | `TrackPropertyEditorSheet`, `HeaderDiffPreview` and `FlagPicker` for Language, Default, Track Name and Forced, explicit confirmation, progress and log handoff |
| View | `Sources/ReInviskaCore/Views/FilesListView.swift` | `FilesListView`: searchable files, `TrackRowView` with density-aware one-line badges and a smaller second line when needed, drag exports, Install Font, glass drop pill, `CopyCommandMenuItem`, `validatedDroppedFileURL` |
| View | `Sources/ReInviskaCore/Views/TrackDisplay.swift` | `TrackDisplay`: `Badge`, `badges`, `language`, `codec` and `resolution` for Compact and Detailed rows, selection-preserving `filteredFiles` projection |
| View | `Sources/ReInviskaCore/Views/FinderExport.swift` | `FinderExport`: lazy `Transferable` file or VobSub folder via `AppViewModel.exportItemForDrag` |
| View | `Sources/ReInviskaCore/Views/BatchExtractColumnView.swift` | `BatchExtractColumnView`: positional, language, flag and codec rows, `TrackNameMatchView` and `TrackTypePicker` |
| View | `Sources/ReInviskaCore/Views/SelectionPresetsMenu.swift` | `SelectionPresetsMenu`, `NewSelectionPresetView`: create, apply, auto-apply and delete selection presets |
| View | `Sources/ReInviskaCore/Views/ExtractionProgressContentView.swift` | `ExtractionProgressContentView`, `ProgressStatusSymbol`: Classic and two-row Modern layouts with shared meters, ETA, summary and primary action |
| View | `Sources/ReInviskaCore/Views/ExtractionProgressSheet.swift` | `ExtractionProgressSheet`: Classic host with nested log presentation |
| View | `Sources/ReInviskaCore/Views/ModernProgressTrayView.swift` | `ModernProgressTrayView`: compact glass surface, outcome transition and hover pause/resume |
| View | `Sources/ReInviskaCore/Views/ExtractionLogView.swift` | `ExtractionLogView`, `ExtractionLogSheet`: top-aligned opaque live log, missing ASS fonts, retry after dismissal, `SaveLogButton`, `CopyCommandButton`, `Pasteboard` |
| View | `Sources/ReInviskaCore/Views/JSONInspectorSheet.swift` | On-demand `mkvmerge -J` pretty JSON viewer sheet |
| View | `Sources/ReInviskaCore/Views/AboutView.swift` | About panel (version, GitHub link, app update controls) |
| View | `Sources/ReInviskaCore/Views/Settings/SettingsView.swift` | `SettingsView` native tabs, opaque `settingsFormStyle()`, shared `AppUpdateStatusLabel` and `AppUpdateActionButtons` |
| View | `Sources/ReInviskaCore/Views/Settings/CommandLineToolsSettingsView.swift` | `CommandLineToolsSettingsView`: discovered paths including optional `mkvpropedit`, parsed version and warning, installer and custom directory |
| View | `Sources/ReInviskaCore/Views/Settings/PreferencesSettingsView.swift` | `PreferencesSettingsView`: grouped sections, app updates and demo scroll anchor |
| View | `Sources/ReInviskaCore/Views/Settings/WorkflowSettingsSections.swift` | `WorkflowSettingsSections`, `SelectionPresetsSection`: inspection, relaunch, SSD concurrency, notifications, preset auto-apply and deletion |
| View | `Sources/ReInviskaCore/Views/Settings/ExtractionSettingsSections.swift` | `ExtractionSettingsSections`, `ExtractionPreferences.chapterOutput`: output layout, chapter exports including legacy OGM, subtitle conversion and fonts |
| View | `Sources/ReInviskaCore/Views/Settings/FilenameSettingsSection.swift` | `FilenameSettingsSection`, `MediaServerTags`, `TemplateEditor`, `FilenameTemplateEditing` and `FilenamePreviewRow`: naming styles, tokens and live sample paths |
| View | `Sources/ReInviskaCore/Views/Settings/AppearanceSettingsSection.swift` | `AppearanceSettingsSection`, `AccentColorSwatchPicker`, `ModernDismissOptions`: theme, Track Info density, accent, progress style and dismissal triggers |
| View | `Sources/ReInviskaCore/Views/Components/*.swift` | `TriStateCheckbox` (SwiftUI multi-source `Toggle`, `Equatable`), `NoInitialFocusModifier` |
