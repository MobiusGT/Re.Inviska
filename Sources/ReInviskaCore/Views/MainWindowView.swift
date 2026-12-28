import AppKit
import SwiftUI

public struct MainWindowView: View {
    @Bindable var model: AppViewModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showsHeaderEditor = false
    @State private var showLogAfterEditing = false
    @State private var clickExclusions = NSHashTable<NSView>.weakObjects()
    private let tint = ChromeTint()
    private let demoOptions: DemoLaunchOptions

    private var showsTray: Bool {
        (model.activeProgressStyle == .modern && model.isModernProgressTrayVisible)
            || (model.isDemoSnapshotMode && demoOptions.showModernProgress && model.isExtracting)
    }

    public init(model: AppViewModel, demoOptions: DemoLaunchOptions = DemoLaunchOptions(arguments: [])) {
        self.demoOptions = demoOptions
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            statusBanners

            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 14) {
                    FilesListView(model: model)
                    BatchExtractColumnView(model: model)
                }
                outputDirectoryBar
                extractionBar
            }
            .padding(16)

            if showsTray {
                ModernProgressTrayView(model: model)
                    .background {
                        TrayClickRegion(exclusions: clickExclusions, onOutside: {
                            model.handleClickOutsideModernProgressTray()
                        })
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom))
            }
        }
        .animation(ThemeMotion.progressTray(reduceMotion: reduceMotion), value: showsTray)
        .frame(minWidth: 760, minHeight: 480)
        .toolbar { mainToolbar }
        .noInitialFocus()
        .task {
            await model.performStartupChecks()
            guard model.isDemoSnapshotMode else { return }
            if demoOptions.showModernProgress {
                // Order the window first so the real bottom transition runs.
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                DemoSnapshotData.showProgress(in: model)
            } else if demoOptions.showHeaderEditor {
                showsHeaderEditor = true
            } else if demoOptions.showLog {
                model.isShowingLogSheet = true
            }
        }
        .sheet(isPresented: Binding(
            get: { model.activeProgressStyle == .classic && model.isShowingProgressSheet },
            set: { if !$0, model.activeProgressStyle == .classic { model.dismissProgressSheet() } }
        )) {
            ExtractionProgressSheet(model: model)
                .interactiveDismissDisabled(model.isExtracting)
                .reInviskaTheme(model)
        }
        .sheet(isPresented: $showsHeaderEditor, onDismiss: {
            if showLogAfterEditing {
                showLogAfterEditing = false
                model.isShowingLogSheet = true
            }
        }) {
            TrackPropertyEditorSheet(model: model) { showLogAfterEditing = true }
                .reInviskaTheme(model)
        }
        .sheet(item: $model.jsonInspectorFile) { file in
            JSONInspectorSheet(file: file) {
                try await model.loadJSONForInspector(file: file)
            }
            .reInviskaTheme(model)
        }
        .modifier(ExtractionLogSheet(model: model, inClassicSheet: false))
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

    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button(localized("Add Files…"), systemImage: "plus") { model.presentAddFilesPanel() }
                .help(localized("Add Files (⌘O)"))
            Button(localized("Add Directory…"), systemImage: "folder.badge.plus") { model.presentAddDirectoryPanel() }
                .help(localized("Add Directory"))
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Button(localized("Edit Track Headers…"), systemImage: "square.and.pencil") { showsHeaderEditor = true }
                .disabled(!model.canEditTrackProperties)
                .help(headerEditorHelp)
            Button(localized("Set Output…"), systemImage: "folder.badge.gearshape") { model.presentOutputDirectoryPanel() }
                .help(localized("Choose Output Directory (⇧⌘O)"))
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Button(localized("View Log"), systemImage: "text.document") { model.isShowingLogSheet = true }
                .background { TrayClickRegion(exclusions: clickExclusions) }
                .help(localized("View Extraction Log"))
            Button(localized("Settings…"), systemImage: "gearshape") { openSettings() }
                .background { TrayClickRegion(exclusions: clickExclusions) }
                .help(localized("Settings (⌘,)"))
        }
    }

    private var headerEditorHelp: String {
        if model.toolDiscovery.mkvpropeditURL == nil { return localized("Install mkvpropedit to edit track headers.") }
        if model.isExtracting { return localized("Wait for extraction to finish.") }
        if model.isEditingTrackProperties { return localized("Updating track headers…") }
        if !model.canEditTrackProperties { return localized("Check one or more tracks to edit their headers.") }
        return localized("Preview changes to checked tracks before editing source files in place.")
    }

    private var extractionBar: some View {
        let summary = model.preFlightSummary
        return HStack(spacing: 10) {
            if summary.hasInsufficientDiskSpace {
                Label(localized("Low disk space"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(localized("Estimated output exceeds the \(summary.formattedAvailableDiskBytes ?? "") available."))
            }
            Text(summary.formattedSummary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .help(summary.formattedSummary)
            Spacer(minLength: 0)
            Button(localized("Clear List")) { model.clearList() }
                .buttonStyle(.glass)
                .disabled(model.files.isEmpty || model.isExtracting)
                .help("Clear all loaded files (⇧⌘C)")
            Button(localized("Begin Extract"), systemImage: "arrow.down.doc") { model.beginExtraction() }
                .buttonStyle(.glassProminent)
                .tint(model.preferences.accentColor.tintColor)
                .disabled(!model.canBeginExtraction)
                .help("Begin extracting checked items (⇧⌘B)")
        }
    }

    // MARK: - Status Banners

    /// Release shown in the update banner, or `nil` while the banner is hidden or dismissed.
    private var bannerRelease: AppRelease? {
        model.shouldShowAppUpdateBanner ? model.availableAppUpdate : nil
    }

    /// A single sampling region for the banners above the opaque content.
    @ViewBuilder
    private var statusBanners: some View {
        let showsMissingTools = !model.isToolsReady
        let release = bannerRelease
        let warning = model.toolDiscovery.versionWarning

        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                if showsMissingTools {
                    missingToolsBanner
                        .transition(bannerTransition)
                }
                if let warning {
                    Button {
                        model.selectedSettingsTab = .commandLineTools
                        openSettings()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(warning).font(.subheadline).multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open Command Line Tools settings")
                    .bannerChrome(tint(model), interactive: true)
                    .background { TrayClickRegion(exclusions: clickExclusions) }
                    .transition(bannerTransition)
                }
                if let release {
                    appUpdateBanner(release)
                        .transition(bannerTransition)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, showsMissingTools || warning != nil || release != nil ? 12 : 0)
        .animation(ThemeMotion.banner(reduceMotion: reduceMotion), value: showsMissingTools)
        .animation(ThemeMotion.banner(reduceMotion: reduceMotion), value: release)
        .animation(ThemeMotion.banner(reduceMotion: reduceMotion), value: warning)
    }

    private var bannerTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top)
    }

    private var missingToolsBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(localized("MKVToolNix command-line tools are required"))
                    .font(.subheadline.weight(.semibold))
                Text(localized("mkvmerge or mkvextract was not found. Install them with MKVToolNix Installer in Settings."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Button(localized("Open Settings to Install…")) {
                model.selectedSettingsTab = .commandLineTools
                openSettings()
            }
            .background { TrayClickRegion(exclusions: clickExclusions) }
            .controlSize(.small)
        }
        .bannerChrome(tint(model))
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

            Button(localized("View Release…")) {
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
        .bannerChrome(tint(model))
    }

    private var outputDirectoryBar: some View {
        HStack(spacing: 8) {
            Text(localized("Output Directory:"))
                .font(.body)
                .fixedSize()

            TextField(
                localized("Leave blank to extract to source directory"),
                text: $model.outputDirectoryPath
            )
            .textFieldStyle(.roundedBorder)

            Button {
                model.presentOutputDirectoryPanel()
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.glass)
            .help("Choose Output Directory (Shift-Command-O)")
            .accessibilityLabel(localized("Choose Output Directory"))
        }
    }
}

private extension View {
    /// Shared layout + Liquid Glass surface for the top banners (glass applied last, after layout).
    func bannerChrome(_ tint: Color?, interactive: Bool = false) -> some View {
        padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .buttonStyle(.glass)
            .glassEffect(.regular.tint(tint).interactive(interactive), in: .rect(cornerRadius: 12))
    }
}

/// A local monitor sees clicks swallowed by controls and scroll views. Only the tray
/// installs one. Log and Settings register their live bounds as additional exclusions.
private struct TrayClickRegion: NSViewRepresentable {
    let exclusions: NSHashTable<NSView>
    var onOutside: (@MainActor () -> Void)?

    final class Coordinator {
        var monitor: Any?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let region = NSView()
        exclusions.add(region)
        if let onOutside {
            context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) {
                [weak region] event in
                guard let window = region?.window, event.window === window,
                      NSApp.isActive, window.isKeyWindow, window.attachedSheet == nil,
                      !exclusions.allObjects.contains(where: { view in
                          view.window === window && view.bounds.contains(view.convert(event.locationInWindow, from: nil))
                      }) else { return event }
                onOutside()
                return event
            }
        }
        return region
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }
}
