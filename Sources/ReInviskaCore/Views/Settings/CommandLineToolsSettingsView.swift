import SwiftUI

public struct CommandLineToolsSettingsView: View {
    @Bindable var model: AppViewModel

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section(localized("Tool Status")) {
                LabeledContent(localized("Status")) {
                    statusBadge
                }

                LabeledContent(localized("Active Source")) {
                    Text(model.toolDiscovery.source.rawValue)
                        .foregroundStyle(model.isToolsReady ? .primary : .secondary)
                }

                LabeledContent(localized("Installed Version")) {
                    if let version = model.toolDiscovery.parsedVersion {
                        Text(verbatim: "v\(version)")
                            .monospacedDigit()
                    } else if let installed = model.toolDiscovery.installedVersion {
                        Text("v\(installed)")
                            .monospacedDigit()
                    } else {
                        Text(model.isToolsReady ? "Unknown" : localized("Not Found"))
                            .foregroundStyle(.secondary)
                    }
                }

                if let warning = model.toolDiscovery.versionWarning {
                    Label {
                        Text(warning)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    .font(.callout)
                }

                LabeledContent(localized("Latest Version")) {
                    HStack(spacing: 6) {
                        if model.isCheckingUpdates {
                            ProgressView()
                                .controlSize(.small)
                            Text("Checking…")
                                .foregroundStyle(.secondary)
                        } else if let latest = model.latestOfficialVersion {
                            Text("v\(latest)")
                                .monospacedDigit()
                        } else if model.lastUpdateCheckError != nil {
                            Text("Unavailable")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Unknown")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                LabeledContent("mkvmerge") {
                    binaryPathLabel(model.toolDiscovery.mkvmergeURL)
                }

                LabeledContent("mkvextract") {
                    binaryPathLabel(model.toolDiscovery.mkvextractURL)
                }

                LabeledContent("mkvpropedit") {
                    if let url = model.toolDiscovery.mkvpropeditURL {
                        binaryPathLabel(url)
                    } else {
                        Text(localized("Not found · Optional for header editing"))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { installerActions }
                        VStack(alignment: .leading, spacing: 8) { installerActions }
                    }

                    installerProgressView
                }
                .padding(.vertical, 2)
            } header: {
                Text(localized("MKVToolNix Installer"))
            } footer: {
                Text("Installs the verified Apple Silicon build from mkvtoolnix.download in Application Support. No admin password required.")
            }

            Section(localized("Custom Directory Override")) {
                LabeledContent(localized("Directory")) {
                    if model.customToolsDirectoryPath.isEmpty {
                        Text(localized("Auto-Detect"))
                            .foregroundStyle(.secondary)
                    } else {
                        Text((model.customToolsDirectoryPath as NSString).abbreviatingWithTildeInPath)
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }

                HStack(spacing: 8) {
                    Button(localized("Choose Custom Directory…")) {
                        model.presentCustomToolsDirectoryPanel()
                    }
                    .disabled(model.installerProgress.isActive)

                    Button(localized("Reset to Auto-Detect")) {
                        model.resetCustomToolsDirectory()
                    }
                    .disabled(model.customToolsDirectoryPath.isEmpty || model.installerProgress.isActive)
                }
            }
        }
        .settingsFormStyle()
    }

    @ViewBuilder
    private var installerActions: some View {
        Button(primaryInstallButtonTitle) {
            model.installOrUpdateOfficialTools()
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.installerProgress.isActive || model.isInstallingViaHomebrew)

        if model.toolInstallState == .installed {
            Button(localized("Check for Updates")) {
                Task { await model.refreshToolStatus(checkLatestOnline: true) }
            }
            .disabled(model.isCheckingUpdates || model.installerProgress.isActive)
        }

        if model.toolDiscovery.homebrewAvailable {
            Button("Install / Update via Homebrew CLI") {
                model.installOrUpdateViaHomebrew()
            }
            .disabled(model.installerProgress.isActive || model.isInstallingViaHomebrew)
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch model.toolInstallState {
        case .installed:
            Label(localized("Installed"), systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .updateAvailable(let latest):
            Label("Update Available (v\(latest))", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(.orange)
        case .notFound:
            Label(localized("Not Found"), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        }
    }

    private var primaryInstallButtonTitle: String {
        switch model.toolInstallState {
        case .notFound:
            return localized("Install MKVToolNix")
        case .updateAvailable(let latest):
            return "Update to v\(latest)"
        case .installed:
            return localized("Reinstall / Verify Tools")
        }
    }

    @ViewBuilder
    private func binaryPathLabel(_ url: URL?) -> some View {
        if let url {
            Text((url.path as NSString).abbreviatingWithTildeInPath)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        } else {
            Label(localized("Not Found"), systemImage: "xmark.circle")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var installerProgressView: some View {
        switch model.installerProgress.stage {
        case .idle:
            if let checkErr = model.lastUpdateCheckError {
                Text(checkErr)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .checkingRelease, .resolvingDownload, .mounting, .installing, .verifying:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(model.installerProgress.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .downloading:
            VStack(alignment: .leading, spacing: 4) {
                if let fraction = model.installerProgress.fractionCompleted {
                    ProgressView(value: fraction, total: 1.0)
                        .progressViewStyle(.linear)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
                Text(model.installerProgress.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        case .completed:
            Label(model.installerProgress.statusText, systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }
}
