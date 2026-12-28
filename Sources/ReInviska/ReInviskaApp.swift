import AppKit
import ReInviskaCore
import SwiftUI

@MainActor
final class ReInviskaAppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: AppViewModel?
    private var pendingURLs: [URL] = []

    func applicationWillFinishLaunching(_ notification: Notification) {
        // `swift run` starts a bare executable with no Dock icon or menu bar; the bundled app is already regular.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.activate()
        drainPendingURLs()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let viewModel {
            viewModel.handleIncomingURLs(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.identifier?.rawValue.contains("main") == true {
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let viewModel {
            viewModel.shutdownForTermination()
        } else {
            ProcessRunner.terminateAllActiveProcesses()
            MKVToolNixInstallerService.detachAllActiveMountsSync()
        }
    }

    func attach(viewModel: AppViewModel) {
        self.viewModel = viewModel
        drainPendingURLs()
    }

    private func drainPendingURLs() {
        guard let viewModel, !pendingURLs.isEmpty else { return }
        let urls = pendingURLs
        pendingURLs.removeAll()
        viewModel.handleIncomingURLs(urls)
    }
}

@main
struct ReInviskaApp: App {
    @NSApplicationDelegateAdaptor(ReInviskaAppDelegate.self) private var appDelegate
    @State private var model: AppViewModel
    @ObservedObject private var menuState: MenuState
    private let demoOptions: DemoLaunchOptions

    init() {
        LaunchDefaults.register()
        // `--demo-mode` swaps in the deterministic, offline README screenshot fixture.
        let demoOptions = DemoLaunchOptions()
        let menuState = MenuState()
        let viewModel = demoOptions.isDemoMode
            ? DemoSnapshotData.makeDemoViewModel(menuState: menuState)
            : AppViewModel(menuState: menuState)
        self.demoOptions = demoOptions
        _model = State(initialValue: viewModel)
        _menuState = ObservedObject(wrappedValue: menuState)
    }

    var body: some Scene {
        Window(AppConstants.appDisplayName, id: demoOptions.isDemoMode ? "demo-main" : "main") {
            MainWindowView(model: model, demoOptions: demoOptions)
                .reInviskaTheme(model)
                .modifier(DemoSettingsLauncher(model: model, tab: demoOptions.settingsTab))
                .onAppear {
                    // The demo ignores Finder open events so no real file joins the fixture.
                    if !demoOptions.isDemoMode {
                        appDelegate.attach(viewModel: model)
                    }
                }
        }
        .defaultSize(width: 960, height: demoOptions.isDemoMode ? 780 : 620)
        .commands {
            ReInviskaCommands(
                model: model,
                hasFiles: menuState.hasFiles,
                canBeginExtraction: menuState.canBeginExtraction,
                isExtracting: menuState.isExtracting,
                isShowingLog: menuState.isShowingLog,
                openAboutWindow: { openAboutPanel() }
            )
        }

        Settings {
            SettingsView(model: model, scrollSettingsToBottom: demoOptions.scrollSettingsToBottom)
                .reInviskaTheme(model)
        }
        .windowResizability(.contentSize)
    }

    private func openAboutPanel() {
        AboutWindowController.shared.show(model: model)
    }
}

/// Registration-domain defaults (never persisted) that must exist before `NSApplication` finishes launching.
private enum LaunchDefaults {
    /// AppKit's launch-time argument scan reads every `-flag` as taking the next token as its value and
    /// opens any leftover token as a document. A valueless flag shifts that pairing: in
    /// `--demo-mode -ApplePersistenceIgnoreState YES`, `--demo-mode` swallows the persistence flag and
    /// `YES` becomes a file to open, so SwiftUI treats the launch as a document open and never presents
    /// the main window. Real documents still arrive through Apple Events (Finder, `open -a`, Dock) and drag
    /// and drop; only stray command-line tokens stop counting as files.
    static func register() {
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": false])
    }
}

/// `--demo-mode --demo-settings[=<tab>]`: opens Settings at the requested tab once the main window is up.
private struct DemoSettingsLauncher: ViewModifier {
    let model: AppViewModel
    let tab: SettingsTab?
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.task {
            guard let tab else { return }
            model.selectedSettingsTab = tab
            // Let the main window finish ordering in first so window stacking is reproducible.
            try? await Task.sleep(for: .milliseconds(300))
            openSettings()
        }
    }
}

@MainActor
private final class AboutWindowController {
    static let shared = AboutWindowController()
    private var window: NSWindow?

    func show(model: AppViewModel) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        let hosting = NSHostingController(rootView: AboutView(model: model).reInviskaTheme(model))
        let panel = NSWindow(contentViewController: hosting)
        panel.title = "About \(AppConstants.appDisplayName)"
        panel.styleMask = [.titled, .closable]
        panel.isReleasedWhenClosed = false
        panel.center()
        self.window = panel
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}
