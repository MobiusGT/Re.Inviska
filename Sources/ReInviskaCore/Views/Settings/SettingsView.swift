import SwiftUI

public struct SettingsView: View {
    @Bindable var model: AppViewModel

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        // Keep TabView at the root of the Settings scene so macOS renders native toolbar tabs.
        TabView(selection: $model.selectedSettingsTab) {
            tabContainer(height: 630) {
                CommandLineToolsSettingsView(model: model)
            }
            .tabItem {
                Label(SettingsTab.commandLineTools.title, systemImage: SettingsTab.commandLineTools.systemImage)
            }
            .tag(SettingsTab.commandLineTools)

            tabContainer(height: 555) {
                PreferencesSettingsView(model: model)
            }
            .tabItem {
                Label(SettingsTab.preferences.title, systemImage: SettingsTab.preferences.systemImage)
            }
            .tag(SettingsTab.preferences)
        }
        .noInitialFocus()
        .onAppear {
            Task {
                await model.refreshToolStatus(checkLatestOnline: true)
            }
        }
    }

    private func tabContainer<Content: View>(height: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                Text(AppConstants.appDisplayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Link(destination: AppConstants.githubRepositoryURL) {
                    Label("github.com/MobiusGT/Re.Inviska", systemImage: "link")
                        .font(.caption)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        .frame(width: 600, height: height)
    }
}
