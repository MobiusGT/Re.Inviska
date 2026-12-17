import SwiftUI

public struct PreferencesSettingsView: View {
    @Bindable var model: AppViewModel
    private let scrollSettingsToBottom: Bool

    public init(model: AppViewModel, scrollSettingsToBottom: Bool = false) {
        self.model = model
        self.scrollSettingsToBottom = scrollSettingsToBottom
    }

    public var body: some View {
        Form {
            Section("Files & Inspection") {
                Toggle(
                    "Automatically expand file items to show tracks",
                    isOn: $model.preferences.autoExpandFiles
                )
                .controlSize(.mini)

                Toggle(
                    "Remember output directory across sessions",
                    isOn: $model.preferences.rememberOutputDirectory
                )
                .controlSize(.mini)

                Toggle(
                    "Detect tags and cuesheets when adding files",
                    isOn: $model.preferences.detectTagsAndCuesheets
                )
                .controlSize(.mini)
            }

            Section {
                Picker("Chapter format", selection: $model.preferences.chapterFormat) {
                    ForEach(ChapterFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .pickerStyle(.radioGroup)

                Toggle(
                    "Extract attachments/fonts into a Fonts subfolder",
                    isOn: $model.preferences.extractAttachmentsToFontsFolder
                )
                .controlSize(.mini)

                Picker(
                    "If output file already exists",
                    selection: $model.preferences.existingFileBehavior
                ) {
                    ForEach(ExistingFileBehavior.allCases) { behavior in
                        Text(behavior.displayName).tag(behavior)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Extraction Output")
            } footer: {
                Text("Choose Skip to avoid re-extracting duplicate fonts shared across episodes in a batch.")
            }

            Section("Filenames & Folders") {
                Picker(
                    "Language code format in filenames",
                    selection: $model.preferences.languageCodeFormat
                ) {
                    ForEach(LanguageCodeFormat.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .pickerStyle(.radioGroup)

                Toggle(
                    "Include track name in extracted filenames",
                    isOn: $model.preferences.includeTrackNameInFilenames
                )
                .controlSize(.mini)

                Picker("Filename style", selection: $model.preferences.filenameStyle) {
                    ForEach(FilenameStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.menu)

                Toggle(
                    "Append .forced to forced track filenames",
                    isOn: $model.preferences.appendForcedTag
                )
                .controlSize(.mini)

                Toggle(
                    "Create a subfolder for each source file",
                    isOn: $model.preferences.createSubfolderPerFile
                )
                .controlSize(.mini)

                FilenamePreviewRow(preferences: model.preferences)
            }

            Section("Appearance") {
                Picker("Appearance", selection: $model.preferences.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)

                LabeledContent("Accent color") {
                    AccentColorSwatchPicker(selection: $model.preferences.accentColor)
                }
            }

            Section {
                Toggle(
                    "Check for Re:Inviska updates on launch",
                    isOn: $model.preferences.checkForAppUpdatesOnLaunch
                )
                .controlSize(.mini)

                LabeledContent("Current version") {
                    Text(model.currentAppVersion)
                        .monospacedDigit()
                        .textSelection(.enabled)
                }

                LabeledContent("Status") {
                    AppUpdateStatusLabel(model: model)
                }

                AppUpdateActionButtons(model: model)
            } header: {
                Text("App Updates")
            } footer: {
                Text("Checks GitHub Releases at most once a day on launch. No other data leaves your Mac.")
            }
        }
        .formStyle(.grouped)
        // Anchor the grouped form's scroll view so the bottom margin below the footer is visible too.
        .defaultScrollAnchor(scrollSettingsToBottom ? .bottom : nil, for: .initialOffset)
    }
}

// MARK: - Filename Preview

/// Live, monospaced example of the output path for the current naming preferences.
private struct FilenamePreviewRow: View {
    let preferences: ExtractionPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let preview = FilenameFormatter.previewRelativeOutputPath(preferences: preferences)
        LabeledContent("Preview") {
            Text(preview)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
                .textSelection(.enabled)
                .contentTransition(.interpolate)
                .animation(ThemeMotion.valueChange(reduceMotion: reduceMotion), value: preview)
                .help(preview)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Filename preview")
        .accessibilityValue(preview)
    }
}

// MARK: - Accent Color Swatches

/// System Settings-style row of accent swatches; the selected one carries a ring and its name.
private struct AccentColorSwatchPicker: View {
    @Binding var selection: AppAccentColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppAccentColor.allCases) { accent in
                swatch(for: accent)
            }

            Text(selection.displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 56, alignment: .leading)
        }
        .animation(ThemeMotion.valueChange(reduceMotion: reduceMotion), value: selection)
    }

    private func swatch(for accent: AppAccentColor) -> some View {
        let isSelected = accent == selection
        return Button {
            selection = accent
        } label: {
            Circle()
                .fill(accent.swatchStyle)
                .frame(width: 16, height: 16)
                .overlay {
                    Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5)
                }
                .padding(3)
                .overlay {
                    Circle()
                        .strokeBorder(accent.swatchStyle, lineWidth: 2)
                        .opacity(isSelected ? 1 : 0)
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(accent.displayName)
        .accessibilityLabel(accent.displayName)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
