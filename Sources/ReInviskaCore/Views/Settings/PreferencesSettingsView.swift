import SwiftUI

public struct PreferencesSettingsView: View {
    @Bindable var model: AppViewModel

    public init(model: AppViewModel) {
        self.model = model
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

            Section("Filenames") {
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
            }
        }
        .formStyle(.grouped)
    }
}
