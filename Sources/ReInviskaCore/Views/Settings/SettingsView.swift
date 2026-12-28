import SwiftUI

public struct SettingsView: View {
    @Bindable var model: AppViewModel
    private let scrollSettingsToBottom: Bool

    public init(model: AppViewModel, scrollSettingsToBottom: Bool = false) {
        self.model = model
        self.scrollSettingsToBottom = scrollSettingsToBottom
    }

    public var body: some View {
        // Keep TabView at the root of the Settings scene so macOS renders native toolbar tabs.
        TabView(selection: $model.selectedSettingsTab) {
            Tab(
                SettingsTab.commandLineTools.title,
                systemImage: SettingsTab.commandLineTools.systemImage,
                value: SettingsTab.commandLineTools
            ) {
                tabContainer(height: 710) {
                    CommandLineToolsSettingsView(model: model)
                }
            }
            Tab(
                SettingsTab.preferences.title,
                systemImage: SettingsTab.preferences.systemImage,
                value: SettingsTab.preferences
            ) {
                tabContainer(height: 742) {
                    PreferencesSettingsView(model: model, scrollSettingsToBottom: scrollSettingsToBottom)
                }
            }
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
                // `Link` draws in the fixed system link color; follow the Accent Color preference instead.
                .foregroundStyle(.tint)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))
        }
        // Leave room for the native tab toolbar on smaller displays.
        .frame(width: 600, height: min(height, (NSScreen.main?.visibleFrame.height ?? 900) - 100))
    }
}

extension View {
    func settingsFormStyle() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Color(nsColor: .controlBackgroundColor))
    }
}

// MARK: - App Updates (shared by Preferences and About)

/// Current Re:Inviska update-check state as an icon + one-line message.
struct AppUpdateStatusLabel: View {
    let model: AppViewModel

    var body: some View {
        Label {
            Text(message)
                .foregroundStyle(isFailure ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbolName)
                .foregroundStyle(symbolStyle)
                .contentTransition(.symbolEffect(.replace))
        }
        .font(.callout)
    }

    private var isFailure: Bool {
        if case .failed = model.appUpdateStatus { true } else { false }
    }

    private var message: String {
        switch model.appUpdateStatus {
        case .idle:
            if let update = model.availableAppUpdate {
                return "Version \(update.versionString) is available."
            }
            return "Not checked yet."
        case .checking:
            return "Checking GitHub Releases…"
        case .upToDate(let latestVersion):
            return "\(AppConstants.appDisplayName) is up to date (latest release \(latestVersion))."
        case .updateAvailable(let release):
            return "Version \(release.versionString) is available."
        case .failed(let errorMessage):
            return errorMessage
        }
    }

    private var symbolName: String {
        switch model.appUpdateStatus {
        case .idle:
            model.availableAppUpdate == nil ? "clock" : "arrow.down.circle.fill"
        case .checking:
            "arrow.triangle.2.circlepath"
        case .upToDate:
            "checkmark.circle.fill"
        case .updateAvailable:
            "arrow.down.circle.fill"
        case .failed:
            "exclamationmark.triangle.fill"
        }
    }

    private var symbolStyle: AnyShapeStyle {
        switch model.appUpdateStatus {
        case .idle:
            model.availableAppUpdate == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint)
        case .checking:
            AnyShapeStyle(.secondary)
        case .upToDate:
            AnyShapeStyle(.green)
        case .updateAvailable:
            AnyShapeStyle(.tint)
        case .failed:
            AnyShapeStyle(.orange)
        }
    }
}

/// "Check for App Updates" (spinner while checking) and, when a newer release is known, "Download Update…".
struct AppUpdateActionButtons: View {
    let model: AppViewModel

    var body: some View {
        HStack(spacing: 8) {
            Button("Check for App Updates") {
                Task { await model.checkForAppUpdates(manual: true) }
            }
            .disabled(model.isCheckingForAppUpdates)

            if model.isCheckingForAppUpdates {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Checking for updates")
            }

            if model.availableAppUpdate != nil {
                Button("Download Update…") {
                    model.openAppUpdateReleasePage()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
