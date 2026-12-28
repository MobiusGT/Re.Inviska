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
            WorkflowSettingsSections(model: model)
            ExtractionSettingsSections(preferences: $model.preferences)
            FilenameSettingsSection(preferences: $model.preferences)
            AppearanceSettingsSection(model: model)

            Section {
                Toggle(
                    localized("Check for Re:Inviska updates on launch"),
                    isOn: $model.preferences.checkForAppUpdatesOnLaunch
                )
                .controlSize(.mini)

                LabeledContent(localized("Current version")) {
                    Text(model.currentAppVersion)
                        .monospacedDigit()
                        .textSelection(.enabled)
                }

                LabeledContent(localized("Status")) {
                    AppUpdateStatusLabel(model: model)
                }

                AppUpdateActionButtons(model: model)
            } header: {
                Text(localized("App Updates"))
            } footer: {
                Text("Checks GitHub Releases at most once a day on launch. No other data leaves your Mac.")
            }
        }
        .settingsFormStyle()
        // Anchor the grouped form's scroll view so the bottom margin below the footer is visible too.
        .defaultScrollAnchor(scrollSettingsToBottom ? .bottom : nil, for: .initialOffset)
    }
}
