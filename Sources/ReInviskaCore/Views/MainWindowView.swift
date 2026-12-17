import AppKit
import SwiftUI

public struct MainWindowView: View {
    @Bindable var model: AppViewModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            statusBanners

            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    FilesListView(model: model)
                    outputDirectoryBar
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                BatchExtractColumnView(model: model)
                    .frame(maxHeight: .infinity)
            }
            .padding(16)
        }
        .frame(minWidth: 760, minHeight: 480)
        .noInitialFocus()
        .task {
            await model.performStartupChecks()
        }
        .sheet(isPresented: $model.isShowingProgressSheet) {
            ExtractionProgressSheet(model: model)
                .interactiveDismissDisabled(model.isExtracting)
                .reInviskaTheme(model)
        }
        .sheet(item: $model.jsonInspectorFile) { file in
            JSONInspectorSheet(file: file) {
                try await model.loadJSONForInspector(file: file)
            }
            .reInviskaTheme(model)
        }
        .sheet(isPresented: $model.isShowingLogSheet) {
            ExtractionLogView(model: model)
                .reInviskaTheme(model)
        }
        .alert(
            "Re:Inviska",
            isPresented: Binding(
                get: { model.alertErrorMessage != nil },
                set: { if !$0 { model.alertErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                model.alertErrorMessage = nil
            }
        } message: {
            Text(model.alertErrorMessage ?? "")
        }
    }

    // MARK: - Status Banners

    /// Release shown in the update banner, or `nil` while the banner is hidden or dismissed.
    private var bannerRelease: AppRelease? {
        model.shouldShowAppUpdateBanner ? model.availableAppUpdate : nil
    }

    /// Floating Liquid Glass banners above the (opaque) content. Both can show at once; they share
    /// one `GlassEffectContainer` so neighbouring glass blends instead of sampling itself.
    @ViewBuilder
    private var statusBanners: some View {
        let showsMissingTools = !model.isToolsReady
        let release = bannerRelease

        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if showsMissingTools {
                    missingToolsBanner
                        .transition(bannerTransition)
                }
                if let release {
                    appUpdateBanner(release)
                        .transition(bannerTransition)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, showsMissingTools || release != nil ? 12 : 0)
        .animation(ThemeMotion.banner(reduceMotion: reduceMotion), value: showsMissingTools)
        .animation(ThemeMotion.banner(reduceMotion: reduceMotion), value: release)
    }

    private var bannerTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
    }

    private var missingToolsBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("MKVToolNix command-line tools are required")
                    .font(.subheadline.weight(.semibold))
                Text("mkvmerge or mkvextract was not found. Install them with MKVToolNix Installer in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button("Open Settings to Install…") {
                model.selectedSettingsTab = .commandLineTools
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
            .controlSize(.small)
        }
        .bannerChrome()
    }

    private func appUpdateBanner(_ release: AppRelease) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title3)
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(AppConstants.appDisplayName) \(release.versionString) is available")
                    .font(.subheadline.weight(.semibold))
                Text("You have version \(model.currentAppVersion). Download the new release from GitHub.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button("View Release…") {
                model.openAppUpdateReleasePage()
            }
            .controlSize(.small)

            Button {
                model.dismissAppUpdateBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Hide until a newer version is released")
            .accessibilityLabel("Dismiss update notice")
        }
        .bannerChrome()
    }

    private var outputDirectoryBar: some View {
        HStack(spacing: 8) {
            Text("Output Directory:")
                .font(.body)
                .fixedSize()

            TextField(
                "Leave blank to extract to source directory",
                text: $model.outputDirectoryPath
            )
            .textFieldStyle(.roundedBorder)

            Button {
                model.presentOutputDirectoryPanel()
            } label: {
                Image(systemName: "folder")
            }
            .help("Choose Output Directory (Shift-Command-O)")
            .accessibilityLabel("Choose Output Directory")
        }
    }
}

private extension View {
    /// Shared layout + Liquid Glass surface for the top banners (glass applied last, after layout).
    func bannerChrome() -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}
