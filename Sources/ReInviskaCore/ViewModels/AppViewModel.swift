import AppKit
import Foundation
import Observation
import os
import UniformTypeIdentifiers

@MainActor
@Observable
public final class AppViewModel {
    public static let maxLogEntriesTarget: Int = 2_000
    public static let maxLogEntriesTrimThreshold: Int = 2_500
    public static let maxLogMessageLength: Int = 4_096
    /// Minimum spacing between automatic launch-time app update checks.
    public static let appUpdateCheckInterval: TimeInterval = 24 * 60 * 60

    // MARK: - Observable State

    public var files: [MKVFile] = [] {
        didSet {
            handleFilesDidChange(oldCount: oldValue.count)
        }
    }

    public private(set) var batchExtractItems: [BatchExtractItem] = []
    /// Language (`Audio: eng`, `Subtitles: jpn`) and flag (`Default Audio`, `Default Subtitles`,
    /// `Forced Subtitles`, `SDH …`, `Commentary …`, `Original …`) rows, computed in the same pass as `batchExtractItems`.
    public private(set) var batchLanguageFlagItems: [BatchLanguageFlagItem] = []
    /// Codec rows (`Video: HEVC`, `Audio: TrueHD`, `Subtitles: PGS`, …), computed in the same pass as `batchExtractItems`.
    public private(set) var batchCodecItems: [BatchCodecItem] = []
    public private(set) var hasAnyCheckedItem: Bool = false
    public private(set) var visibleFilesListRows: [FilesListRow] = []

    public var selectedFileIDs: Set<UUID> = []
    @ObservationIgnored private var lastSelectedFileID: UUID?

    public var outputDirectoryPath: String = "" {
        didSet {
            if preferences.rememberOutputDirectory {
                userDefaults.set(outputDirectoryPath, forKey: UserDefaultsKey.outputDirectoryPath)
            }
            recomputePreFlightSummary()
        }
    }

    public var extractTimecodes: Bool = false {
        didSet { recomputePreFlightSummary() }
    }
    public var extractCues: Bool = false {
        didSet { recomputePreFlightSummary() }
    }

    public var preferences: ExtractionPreferences {
        didSet {
            persistPreferences()
            if !preferences.rememberOutputDirectory {
                userDefaults.removeObject(forKey: UserDefaultsKey.outputDirectoryPath)
            } else {
                userDefaults.set(outputDirectoryPath, forKey: UserDefaultsKey.outputDirectoryPath)
            }
            if oldValue.restoreFileListAtRelaunch != preferences.restoreFileListAtRelaunch {
                syncPersistedFileListPaths()
            }
            if preferences.modernProgressManualDismissOnly || !preferences.modernProgressDismissAfterDelay {
                cancelModernAutoDismissTimer()
            }
            if oldValue.detectTagsAndCuesheets != preferences.detectTagsAndCuesheets {
                rebuildDerivedState(recomputeBatch: true)
            } else if Self.affectsPreFlight(oldValue, preferences) {
                recomputePreFlightSummary()
            }
            if !oldValue.detectTagsAndCuesheets && preferences.detectTagsAndCuesheets {
                reprobeCuesheetsForLoadedFiles()
            }
            syncMenuState()
        }
    }

    public var customToolsDirectoryPath: String = "" {
        didSet {
            if customToolsDirectoryPath.isEmpty {
                userDefaults.removeObject(forKey: UserDefaultsKey.customToolsDirectoryPath)
            } else {
                userDefaults.set(customToolsDirectoryPath, forKey: UserDefaultsKey.customToolsDirectoryPath)
            }
        }
    }

    public var toolDiscovery: ToolDiscoveryResult = ToolDiscoveryResult(
        mkvmergeURL: nil,
        mkvextractURL: nil,
        source: .notFound,
        installedVersion: nil
    ) {
        didSet { syncMenuState() }
    }

    public var latestOfficialVersion: String?
    public var isCheckingUpdates: Bool = false
    public var lastUpdateCheckError: String?
    public var installerProgress: InstallerProgress = InstallerProgress(stage: .idle)
    public var isInstallingViaHomebrew: Bool = false

    // Inspection state
    public var isInspectingFiles: Bool = false
    public var pendingInspectionCount: Int = 0

    public private(set) var isEditingTrackProperties = false {
        didSet { syncMenuState() }
    }
    public private(set) var lastPropEditSummary: String?

    // Extraction state
    public var isShowingProgressSheet: Bool = false
    public var batchRunState: BatchRunState = .idle {
        didSet { syncMenuState() }
    }
    public private(set) var hasCompletedExtraction: Bool = false
    public var currentFileName: String = ""
    public var currentFileProgress: Double = 0
    public var currentFileIndex: Int = 0
    public var totalFilesInBatch: Int = 0
    public var lastOutputDirectories: [URL] = []
    public var logs: [LogEntry] = []
    /// Aggregated Wave 2B post-processing telemetry (missing ASS fonts, deduplicated fonts, conversions)
    /// from the most recent batch extraction.
    public private(set) var lastBatchPostProcessingSummary: ExtractionPostProcessingSummary = ExtractionPostProcessingSummary()
    /// Per-file missing ASS font lists from the most recent batch extraction (keyed by source filename).
    public private(set) var missingFontsByFileName: [String: [String]] = [:]

    // Wave 3A pre-flight summary, byte-weighted progress, ETA, concurrency & retry state
    public private(set) var preFlightSummary: ExtractionPreFlightSummary = ExtractionPreFlightSummary()
    public private(set) var estimatedTimeRemaining: TimeInterval?
    public private(set) var activeExtractionConcurrency: Int = 1
    public private(set) var activeExtractionFileNames: [String] = []
    public private(set) var perFileProgress: [UUID: Double] = [:]
    public private(set) var fileByteWeights: [UUID: Int64] = [:]
    public private(set) var totalBatchBytes: Int64 = 0
    public private(set) var completedFilesInBatch: Int = 0
    /// Ordered file IDs that failed during the most recent extraction run (for one-click retry).
    public private(set) var failedFileIDs: [UUID] = []

    // Wave 3A Modern Progress Bar state machine
    /// Progress style snapshotted at `beginExtraction()` so mid-run preference edits never collide.
    public private(set) var activeProgressStyle: ProgressBarStyle = .modern
    public private(set) var isModernProgressTrayVisible: Bool = false
    public private(set) var isModernProgressHovered: Bool = false
    /// `true` only when the completed modern extraction run had 0 failures and was not cancelled.
    public private(set) var modernTrayEndedCleanly: Bool = false

    // UI presentation state
    public var selectedSettingsTab: SettingsTab = .commandLineTools
    public var jsonInspectorFile: MKVFile?
    public var isShowingLogSheet: Bool = false {
        didSet { syncMenuState() }
    }
    public var alertErrorMessage: String?

    /// Shell-escaped `mkvextract` command line most recently launched (or about to launch) by `beginExtraction()`.
    public private(set) var lastExecutedCommand: String?

    // Re:Inviska app update state (GitHub Releases)
    public private(set) var appUpdateStatus: AppUpdateCheckStatus = .idle
    /// Newest release reported by the last successful check when it is newer than `currentAppVersion`.
    /// Kept across a later failed check; cleared when a check reports up to date.
    public private(set) var availableAppUpdate: AppRelease?
    public private(set) var lastAppUpdateCheckDate: Date?
    public private(set) var dismissedAppUpdateVersion: String?

    @ObservationIgnored public let menuState: MenuState
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let propEditRunner: MKVPropEditRunner
    @ObservationIgnored private var activeHeaderEdit: Task<MKVPropEditBatchResult, Never>?
    @ObservationIgnored private var activeHeaderRefresh: Task<MKVFile, Error>?
    @ObservationIgnored private var isShuttingDown = false
    @ObservationIgnored private let inspector: MKVMergeInspector
    @ObservationIgnored private let extractor: MKVExtractRunner
    @ObservationIgnored private let discoveryService: ToolDiscoveryService
    @ObservationIgnored private let installerService: MKVToolNixInstallerService
    @ObservationIgnored private let appUpdateService: AppUpdateService
    @ObservationIgnored private let volumeStorageService: VolumeStorageService
    @ObservationIgnored private let completionNotificationService: any CompletionNotificationDelivering
    @ObservationIgnored private let fontInstallerService: FontInstallerService
    @ObservationIgnored private let dragExportService: TrackDragExportService
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleepForDuration: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private let isAppActive: @MainActor () -> Bool
    @ObservationIgnored private let sourceFileSizeProvider: @Sendable (URL) -> Int64?
    @ObservationIgnored private var activeExtractionTask: Task<Void, Never>?
    @ObservationIgnored private var activeInstallTask: Task<Void, Never>?
    @ObservationIgnored private var activeAuxiliaryTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let modernAutoDismissTaskBox = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
    @ObservationIgnored private var modernAutoDismissToken: UUID?
    @ObservationIgnored private var modernAutoDismissRemaining: TimeInterval?
    @ObservationIgnored private var modernAutoDismissSegmentStart: Date?
    @ObservationIgnored internal var activeExtractionRunID: UUID?
    @ObservationIgnored private var activeWorkerIDs: [UUID] = []
    @ObservationIgnored private var extractionStartDate: Date?
    @ObservationIgnored private var smoothedETA: TimeInterval?
    @ObservationIgnored private var finderExportDirectories: Set<URL> = []
    @ObservationIgnored private var activeScanCount: Int = 0
    @ObservationIgnored private var isUpdatingExpansionOnly: Bool = false
    @ObservationIgnored internal var filesMutationCount: Int = 0
    @ObservationIgnored private var queuedOpenURLs: [URL] = []
    @ObservationIgnored private var didFinishInitialToolCheck: Bool = false
    /// `true` for the deterministic `--demo-mode` fixture (`DemoSnapshotData`); see `enterDemoSnapshotMode()`.
    @ObservationIgnored public private(set) var isDemoSnapshotMode: Bool = false

    private static let etaSmoothingAlpha: Double = 0.3
    private static let maxDisplayedETA: TimeInterval = 100 * 3_600

    // MARK: - Init

    public init(
        userDefaults: UserDefaults = .standard,
        menuState: MenuState = MenuState(),
        inspector: MKVMergeInspector = MKVMergeInspector(),
        propEditRunner: MKVPropEditRunner = MKVPropEditRunner(),
        extractor: MKVExtractRunner = MKVExtractRunner(),
        discoveryService: ToolDiscoveryService = ToolDiscoveryService(),
        installerService: MKVToolNixInstallerService = MKVToolNixInstallerService(),
        appUpdateService: AppUpdateService = AppUpdateService(),
        now: @escaping @Sendable () -> Date = Date.init,
        volumeStorageService: VolumeStorageService = VolumeStorageService(),
        completionNotificationService: any CompletionNotificationDelivering = UserNotificationsCompletionService(),
        fontInstallerService: FontInstallerService = FontInstallerService(),
        dragExportService: TrackDragExportService = TrackDragExportService(),
        sleepForDuration: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        },
        isAppActive: @escaping @MainActor () -> Bool = { NSApp?.isActive ?? false },
        sourceFileSizeProvider: @escaping @Sendable (URL) -> Int64? = ExtractionPreFlightSummary.defaultSourceFileSize(for:)
    ) {
        self.userDefaults = userDefaults
        self.menuState = menuState
        self.inspector = inspector
        self.propEditRunner = propEditRunner
        self.extractor = extractor
        self.discoveryService = discoveryService
        self.installerService = installerService
        self.appUpdateService = appUpdateService
        self.volumeStorageService = volumeStorageService
        self.completionNotificationService = completionNotificationService
        self.fontInstallerService = fontInstallerService
        self.dragExportService = dragExportService
        self.now = now
        self.sleepForDuration = sleepForDuration
        self.isAppActive = isAppActive
        self.sourceFileSizeProvider = sourceFileSizeProvider

        let loadedPrefs = Self.loadAppPreferences(from: userDefaults)
        self.preferences = loadedPrefs
        self.activeProgressStyle = loadedPrefs.progressBarStyle
        self.preFlightSummary = ExtractionPreFlightSummary(collisionPolicy: loadedPrefs.existingFileBehavior)
        self.customToolsDirectoryPath = userDefaults.string(forKey: UserDefaultsKey.customToolsDirectoryPath) ?? ""
        if loadedPrefs.rememberOutputDirectory {
            self.outputDirectoryPath = userDefaults.string(forKey: UserDefaultsKey.outputDirectoryPath) ?? ""
        } else {
            self.outputDirectoryPath = ""
        }
        self.lastAppUpdateCheckDate = userDefaults.object(forKey: UserDefaultsKey.lastAppUpdateCheckDate) as? Date
        self.dismissedAppUpdateVersion = userDefaults.string(forKey: UserDefaultsKey.dismissedAppUpdateVersion)

        syncMenuState()
    }

    // Use the brand accent for an unconfigured app. Preserve explicit System selections
    // and the compatibility defaults used when decoding extraction preferences.
    private static func loadAppPreferences(from defaults: UserDefaults) -> ExtractionPreferences {
        var preferences = ExtractionPreferences.load(from: defaults)
        if defaults.object(forKey: UserDefaultsKey.accentColor) == nil {
            preferences.accentColor = .teal
        }
        return preferences
    }

    deinit {
        modernAutoDismissTaskBox.withLock { task in
            task?.cancel()
            task = nil
        }
    }

    // MARK: - Shutdown Cleanup

    /// Cancels all in-flight tasks, terminates active child processes, and detaches any mounted installer DMGs.
    /// Invoked from `NSApplicationDelegate.applicationWillTerminate(_:)`.
    public func shutdownForTermination() {
        isShuttingDown = true
        activeHeaderEdit?.cancel()
        activeHeaderRefresh?.cancel()
        cancelModernAutoDismissTimer()

        activeExtractionTask?.cancel()
        activeExtractionTask = nil

        activeInstallTask?.cancel()
        activeInstallTask = nil

        for (_, task) in activeAuxiliaryTasks {
            task.cancel()
        }
        activeAuxiliaryTasks.removeAll()

        for directory in finderExportDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        finderExportDirectories.removeAll()
        ProcessRunner.terminateAllActiveProcesses()
        extractor.removeActiveStagingDirectories()
        MKVToolNixInstallerService.detachAllActiveMountsSync()
    }

    // MARK: - Computed Properties

    public var isToolsReady: Bool {
        toolDiscovery.isReady
    }

    public var toolInstallState: ToolInstallState {
        ToolDiscoveryService.computeInstallState(
            discovery: toolDiscovery,
            latestOfficialVersion: latestOfficialVersion
        )
    }

    public var isExtracting: Bool {
        batchRunState == .running
    }

    public var canBeginExtraction: Bool {
        !isExtracting && !isEditingTrackProperties && isToolsReady && hasAnyCheckedItem
    }

    /// `true` when at least one failed file from the most recent extraction run is still loaded
    /// with checked items and ready to retry.
    public var canRetryFailed: Bool {
        guard !isExtracting, !isEditingTrackProperties, isToolsReady, !failedFileIDs.isEmpty else { return false }
        let failedSet = Set(failedFileIDs)
        return files.contains { file in
            failedSet.contains(file.id)
                && file.hasAnySelection(detectTagsAndCuesheets: preferences.detectTagsAndCuesheets)
        }
    }

    /// Running Re:Inviska version (`CFBundleShortVersionString`, or the injected service version).
    public var currentAppVersion: String {
        appUpdateService.currentVersion
    }

    public var isCheckingForAppUpdates: Bool {
        appUpdateStatus == .checking
    }

    public var appUpdateCheckError: String? {
        if case .failed(let message) = appUpdateStatus { message } else { nil }
    }

    /// `true` when a newer release is known and the user has not dismissed that version (or a newer one).
    public var shouldShowAppUpdateBanner: Bool {
        guard let update = availableAppUpdate else { return false }
        if let dismissed = dismissedAppUpdateVersion.flatMap(SemanticVersion.init), update.version <= dismissed {
            return false
        }
        return true
    }

    /// Byte-weighted batch progress across active and completed files (`0.0...1.0`).
    public var overallBatchProgress: Double {
        guard totalFilesInBatch > 0 else { return 0 }
        switch batchRunState {
        case .completed, .completedWithWarnings:
            return 1.0
        default:
            if totalBatchBytes > 0, !fileByteWeights.isEmpty {
                var weighted: Double = 0
                for (fileID, weight) in fileByteWeights {
                    let fraction = min(max(perFileProgress[fileID] ?? 0, 0), 1)
                    weighted += Double(weight) * fraction
                }
                return min(max(weighted / Double(totalBatchBytes), 0), 1)
            }
            let completed = Double(max(currentFileIndex - 1, 0))
            return min(max((completed + currentFileProgress) / Double(totalFilesInBatch), 0), 1)
        }
    }

    // MARK: - Startup & Tool Discovery

    public func performStartupChecks() async {
        trackTask { model in
            await model.checkForAppUpdatesIfNeeded()
        }
        await refreshToolStatus(checkLatestOnline: true)
        // SwiftUI can replace the window task while a cold document launch is
        // discovering tools. Leave the queue intact for the replacement task.
        guard !Task.isCancelled, !didFinishInitialToolCheck else { return }
        didFinishInitialToolCheck = true

        if isToolsReady, !isDemoSnapshotMode {
            // Restoration belongs to the model if the window task is replaced mid-scan.
            await trackTask { model in
                await model.restorePersistedFilesIfEnabled()
            }.value
        }

        if !queuedOpenURLs.isEmpty {
            let urls = queuedOpenURLs
            queuedOpenURLs.removeAll()
            // Once dequeued, inspection belongs to the model just like a later Finder open.
            await trackTask { model in
                await model.addURLs(urls)
            }.value
        }
    }

    public func handleIncomingURLs(_ urls: [URL]) {
        if !didFinishInitialToolCheck {
            queuedOpenURLs.append(contentsOf: urls)
            return
        }
        trackTask { model in
            await model.addURLs(urls)
        }
    }

    public func refreshToolStatus(checkLatestOnline: Bool) async {
        guard !isDemoSnapshotMode else { return }
        let customDir: URL? = customToolsDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil
            : URL(fileURLWithPath: customToolsDirectoryPath, isDirectory: true)
        let config = ToolDiscoveryConfiguration(customDirectory: customDir)
        toolDiscovery = await discoveryService.discover(configuration: config)

        if checkLatestOnline {
            await checkForOfficialUpdates()
        }
    }

    public func checkForOfficialUpdates() async {
        guard !isCheckingUpdates else { return }
        isCheckingUpdates = true
        lastUpdateCheckError = nil
        defer { isCheckingUpdates = false }

        do {
            latestOfficialVersion = try await installerService.fetchLatestOfficialVersion()
        } catch {
            lastUpdateCheckError = error.localizedDescription
        }
    }

    // MARK: - Re:Inviska App Updates (GitHub Releases)

    /// Launch-time check: runs only when `preferences.checkForAppUpdatesOnLaunch` is on and the
    /// last successful check is at least `appUpdateCheckInterval` (24 h) old.
    public func checkForAppUpdatesIfNeeded() async {
        await checkForAppUpdates(manual: false)
    }

    /// `manual: true` (Settings / menu) bypasses the launch preference and the 24-hour throttle.
    /// A successful check stores its time in `UserDefaultsKey.lastAppUpdateCheckDate`.
    public func checkForAppUpdates(manual: Bool) async {
        guard !isCheckingForAppUpdates else { return }
        if !manual {
            guard preferences.checkForAppUpdatesOnLaunch, isAppUpdateCheckDue else { return }
        }

        appUpdateStatus = .checking
        do {
            let result = try await appUpdateService.checkForUpdate()
            let checkedAt = now()
            lastAppUpdateCheckDate = checkedAt
            userDefaults.set(checkedAt, forKey: UserDefaultsKey.lastAppUpdateCheckDate)
            switch result {
            case .updateAvailable(let release):
                availableAppUpdate = release
                appUpdateStatus = .updateAvailable(release)
            case .upToDate(let latest):
                availableAppUpdate = nil
                appUpdateStatus = .upToDate(latestVersion: latest.versionString)
            }
        } catch is CancellationError {
            appUpdateStatus = .idle
        } catch {
            appUpdateStatus = Task.isCancelled ? .idle : .failed(error.localizedDescription)
        }
    }

    /// Whether the 24-hour launch throttle has elapsed. A stored date in the future (clock change) counts as due.
    public var isAppUpdateCheckDue: Bool {
        guard let last = lastAppUpdateCheckDate else { return true }
        let elapsed = now().timeIntervalSince(last)
        return elapsed < 0 || elapsed >= Self.appUpdateCheckInterval
    }

    /// Hides the banner for the currently available version; any newer release shows it again.
    public func dismissAppUpdateBanner() {
        guard let update = availableAppUpdate else { return }
        let version = update.versionString
        dismissedAppUpdateVersion = version
        userDefaults.set(version, forKey: UserDefaultsKey.dismissedAppUpdateVersion)
    }

    /// Opens the available release's GitHub page after re-validating its URL.
    public func openAppUpdateReleasePage() {
        guard let url = availableAppUpdate?.releaseURL,
              AppUpdateService.isAllowedReleasePageURL(url) else { return }
        NSWorkspace.shared.open(url)
    }

    public func installOrUpdateOfficialTools() {
        guard !isDemoSnapshotMode, !installerProgress.isActive, !isInstallingViaHomebrew else { return }
        lastUpdateCheckError = nil

        activeInstallTask = Task { [weak self] in
            guard let model = self else { return }
            defer { model.activeInstallTask = nil }
            do {
                let version = try await model.installerService.installOrUpdateOfficial { [weak model] progress in
                    Task { @MainActor in
                        model?.installerProgress = progress
                    }
                }
                model.appendLog(.info, "Installed MKVToolNix v\(version) via MKVToolNix Installer.")
                // Clear custom dir if user was missing tools so app-managed install becomes active immediately.
                if !model.toolDiscovery.isReady && !model.customToolsDirectoryPath.isEmpty {
                    model.customToolsDirectoryPath = ""
                }
                await model.refreshToolStatus(checkLatestOnline: true)
            } catch {
                if Task.isCancelled {
                    model.installerProgress = InstallerProgress(stage: .idle)
                } else {
                    model.installerProgress = InstallerProgress(stage: .failed(error.localizedDescription))
                    model.appendLog(.error, "MKVToolNix Installer failed: \(error.localizedDescription)")
                }
            }
        }
    }

    public func installOrUpdateViaHomebrew() {
        guard !isDemoSnapshotMode, !installerProgress.isActive, !isInstallingViaHomebrew else { return }
        isInstallingViaHomebrew = true
        lastUpdateCheckError = nil
        installerProgress = InstallerProgress(stage: .installing)

        activeInstallTask = Task { [weak self] in
            guard let model = self else { return }
            defer {
                model.isInstallingViaHomebrew = false
                model.activeInstallTask = nil
            }
            do {
                try await model.installerService.installOrUpdateViaHomebrew { [weak model] line in
                    Task { @MainActor in
                        model?.appendLog(.info, "[brew] \(line)")
                    }
                }
                await model.refreshToolStatus(checkLatestOnline: true)
                let version = model.toolDiscovery.installedVersion ?? "latest"
                model.installerProgress = InstallerProgress(stage: .completed(version: version))
            } catch {
                if Task.isCancelled {
                    model.installerProgress = InstallerProgress(stage: .idle)
                } else {
                    model.installerProgress = InstallerProgress(stage: .failed(error.localizedDescription))
                    model.appendLog(.error, "Homebrew MKVToolNix install failed: \(error.localizedDescription)")
                }
            }
        }
    }

    public func setCustomToolsDirectory(_ url: URL) {
        customToolsDirectoryPath = url.path
        trackTask { model in
            await model.refreshToolStatus(checkLatestOnline: false)
        }
    }

    public func resetCustomToolsDirectory() {
        customToolsDirectoryPath = ""
        trackTask { model in
            await model.refreshToolStatus(checkLatestOnline: false)
        }
    }

    // MARK: - File Loading & Scanning

    public func presentAddFilesPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Matroska Files"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        let supportedTypes = Array(AppConstants.supportedExtensions)
            .sorted()
            .compactMap { UTType(filenameExtension: $0) }
        if !supportedTypes.isEmpty {
            panel.allowedContentTypes = supportedTypes
        }
        if panel.runModal() == .OK {
            let urls = panel.urls
            trackTask { model in
                await model.addURLs(urls)
            }
        }
    }

    public func presentAddDirectoryPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add Directory"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            let urls = panel.urls
            trackTask { model in
                await model.addURLs(urls)
            }
        }
    }

    public func presentOutputDirectoryPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose Output Directory"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if !outputDirectoryPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: outputDirectoryPath, isDirectory: true)
        }
        if panel.runModal() == .OK, let selected = panel.url {
            outputDirectoryPath = selected.path
        }
    }

    public func presentCustomToolsDirectoryPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose MKVToolNix Directory"
        panel.message = "Select the folder containing mkvmerge and mkvextract (or MKVToolNix.app)."
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let selected = panel.url {
            setCustomToolsDirectory(selected)
        }
    }

    nonisolated public static func canonicalPath(for url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    public func addURLs(_ inputURLs: [URL]) async {
        guard !inputURLs.isEmpty else { return }

        activeScanCount += 1
        updateInspectingState()

        let shouldResetForNewBatch = hasCompletedExtraction
        let existingPathsSnapshot = shouldResetForNewBatch ? Set<String>() : Set(files.map(\.canonicalPath))
        let discovered: [(url: URL, canonicalPath: String)] = await Task.detached(priority: .userInitiated) {
            Self.collectSupportedFilesWithCanonicalPaths(from: inputURLs)
        }.value

        activeScanCount = max(0, activeScanCount - 1)
        updateInspectingState()

        guard !Task.isCancelled else { return }

        let newURLs = discovered
            .filter { !existingPathsSnapshot.contains($0.canonicalPath) }
            .map(\.url)
        guard !newURLs.isEmpty else { return }

        guard let mkvmergeURL = toolDiscovery.mkvmergeURL else {
            alertErrorMessage = "MKVToolNix tools (mkvmerge) are not installed. Open Settings → Command-Line Tools to install them with MKVToolNix Installer."
            appendLog(.warning, "Skipped \(newURLs.count) file(s) because mkvmerge is not installed.")
            return
        }

        pendingInspectionCount += newURLs.count
        updateInspectingState()
        defer {
            pendingInspectionCount = max(0, pendingInspectionCount - newURLs.count)
            updateInspectingState()
        }

        appendLog(.command, "Inspecting \(newURLs.count) file(s) with \(mkvmergeURL.path) -J (max 4 concurrent)")

        let outcomes = await inspector.inspectFiles(
            newURLs,
            mkvmergeURL: mkvmergeURL,
            mkvextractURL: toolDiscovery.mkvextractURL,
            preferences: preferences,
            maxConcurrent: 4
        )

        guard !Task.isCancelled else { return }

        var addedFiles: [MKVFile] = []
        var failureMessages: [String] = []
        var logBatch: [(LogLevel, String)] = []

        for outcome in outcomes {
            switch outcome.result {
            case .success(let mkvFile):
                addedFiles.append(mkvFile)
                logBatch.append((
                    .info,
                    "Loaded \(mkvFile.fileName): \(mkvFile.tracks.count) track(s), \(mkvFile.chaptersCount) chapter(s), \(mkvFile.attachments.count) attachment(s)"
                ))
            case .failure(let error):
                failureMessages.append(error.localizedDescription)
                logBatch.append((.error, error.localizedDescription))
            }
        }

        if !logBatch.isEmpty {
            appendLogs(logBatch)
        }

        if !addedFiles.isEmpty {
            // Dismiss finished Modern Progress tray on adding new files when enabled and not manual-only.
            if isModernProgressTrayVisible,
               activeProgressStyle == .modern,
               !isExtracting,
               !preferences.modernProgressManualDismissOnly,
               preferences.modernProgressDismissOnAddFiles {
                dismissModernProgressTray()
            }

            // Read the active preset on MainActor after inspection completes so edits/deletions
            // during inspection are respected without race conditions.
            if let autoApplyPreset = activeAutoApplySelectionPreset {
                addedFiles = addedFiles.map { autoApplyPreset.applied(to: $0) }
            }

            if hasCompletedExtraction {
                var seenPaths: Set<String> = []
                var replacement = addedFiles.filter { seenPaths.insert($0.canonicalPath).inserted }
                Self.sortFilesLocaleAware(&replacement)
                selectedFileIDs.removeAll()
                lastSelectedFileID = nil
                hasCompletedExtraction = false
                failedFileIDs.removeAll()
                files = replacement
            } else {
                var currentPaths = Set(files.map(\.canonicalPath))
                let uniqueAdded = addedFiles.filter { currentPaths.insert($0.canonicalPath).inserted }
                if !uniqueAdded.isEmpty {
                    var updated = files
                    updated.append(contentsOf: uniqueAdded)
                    Self.sortFilesLocaleAware(&updated)
                    files = updated
                }
            }
        }

        if !failureMessages.isEmpty {
            alertErrorMessage = failureMessages.prefix(3).joined(separator: "\n")
        }
    }

    nonisolated public static func collectSupportedFiles(from inputURLs: [URL]) -> [URL] {
        collectSupportedFilesWithCanonicalPaths(from: inputURLs).map(\.url)
    }

    nonisolated public static func collectSupportedFilesWithCanonicalPaths(
        from inputURLs: [URL]
    ) -> [(url: URL, canonicalPath: String)] {
        let fm = FileManager.default
        var results: [(url: URL, canonicalPath: String)] = []
        var seen: Set<String> = []

        func appendIfSupported(_ fileURL: URL) {
            guard fileURL.isFileURL else { return }
            let ext = fileURL.pathExtension.lowercased()
            guard AppConstants.supportedExtensions.contains(ext) else { return }
            let standardized = fileURL.standardizedFileURL
            guard standardized.path.hasPrefix("/") else { return }
            let canonical = canonicalPath(for: standardized)
            if seen.insert(canonical).inserted {
                results.append((standardized, canonical))
            }
        }

        for url in inputURLs {
            // Reject non-file URLs (prevents relative `--flag` or `@options` injection).
            guard url.isFileURL else { continue }
            let standardized = url.standardizedFileURL
            guard standardized.path.hasPrefix("/") else { continue }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: standardized.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: standardized,
                    includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) {
                    while let nextObject = enumerator.nextObject() {
                        if let candidate = nextObject as? URL {
                            appendIfSupported(candidate)
                        }
                    }
                }
            } else {
                appendIfSupported(standardized)
            }
        }

        return results.sorted {
            $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }

    public func sortFilesLocaleAware() {
        var updated = files
        Self.sortFilesLocaleAware(&updated)
        files = updated
    }

    private static func sortFilesLocaleAware(_ list: inout [MKVFile]) {
        list.sort { lhs, rhs in
            let nameOrder = lhs.fileName.localizedStandardCompare(rhs.fileName)
            if nameOrder != .orderedSame {
                return nameOrder == .orderedAscending
            }
            return lhs.url.path.localizedStandardCompare(rhs.url.path) == .orderedAscending
        }
    }

    private func reprobeCuesheetsForLoadedFiles() {
        guard let mkvextractURL = toolDiscovery.mkvextractURL else { return }
        let candidates = files.filter { $0.hasChapters && !$0.hasCuesheet }
        guard !candidates.isEmpty else { return }

        trackTask { model in
            var discoveredIDs: Set<UUID> = []
            for candidate in candidates {
                if Task.isCancelled { return }
                let found = await model.inspector.probeCuesheet(at: candidate.url, mkvextractURL: mkvextractURL)
                if found {
                    discoveredIDs.insert(candidate.id)
                }
            }
            guard !Task.isCancelled, !discoveredIDs.isEmpty else { return }

            var updated = model.files
            var changed = false
            for idx in updated.indices where discoveredIDs.contains(updated[idx].id) {
                if !updated[idx].hasCuesheet {
                    updated[idx].hasCuesheet = true
                    changed = true
                }
            }
            if changed {
                model.files = updated
            }
        }
    }

    // MARK: - List & Selection Mutations

    public func removeFile(id: UUID) {
        guard !isExtracting else { return }
        selectedFileIDs.remove(id)
        if lastSelectedFileID == id {
            lastSelectedFileID = nil
        }
        var updated = files
        updated.removeAll { $0.id == id }
        files = updated
    }

    public func removeSelectedFiles() {
        guard !isExtracting, !selectedFileIDs.isEmpty else { return }
        let idsToRemove = selectedFileIDs
        selectedFileIDs.removeAll()
        lastSelectedFileID = nil
        var updated = files
        updated.removeAll { idsToRemove.contains($0.id) }
        files = updated
    }

    public func selectFile(id: UUID, extendingSelection: Bool, rangeSelection: Bool) {
        if rangeSelection,
           let anchorID = lastSelectedFileID,
           let anchorIndex = files.firstIndex(where: { $0.id == anchorID }),
           let targetIndex = files.firstIndex(where: { $0.id == id }) {
            let lower = min(anchorIndex, targetIndex)
            let upper = max(anchorIndex, targetIndex)
            let rangeIDs = Set(files[lower...upper].map(\.id))
            if extendingSelection {
                selectedFileIDs.formUnion(rangeIDs)
            } else {
                selectedFileIDs = rangeIDs
            }
            return
        }

        if extendingSelection {
            if selectedFileIDs.contains(id) {
                selectedFileIDs.remove(id)
            } else {
                selectedFileIDs.insert(id)
                lastSelectedFileID = id
            }
        } else {
            selectedFileIDs = [id]
            lastSelectedFileID = id
        }
    }

    public func clearList() {
        guard !isExtracting else { return }
        selectedFileIDs.removeAll()
        lastSelectedFileID = nil
        hasCompletedExtraction = false
        failedFileIDs.removeAll()
        files = []
    }

    /// Re-inspects previously persisted file paths on relaunch when `restoreFileListAtRelaunch` is on,
    /// filtering out missing or unreadable paths cleanly before calling `addURLs`.
    public func restorePersistedFilesIfEnabled() async {
        guard preferences.restoreFileListAtRelaunch, !isDemoSnapshotMode else { return }
        let storedPaths = userDefaults.stringArray(forKey: UserDefaultsKey.persistedFileListPaths) ?? []
        guard !storedPaths.isEmpty else { return }

        let fm = FileManager.default
        let validURLs: [URL] = storedPaths.compactMap { rawPath in
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.hasPrefix("/") else { return nil }
            let url = URL(fileURLWithPath: trimmed, isDirectory: false).standardizedFileURL
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir),
                  !isDir.boolValue,
                  fm.isReadableFile(atPath: url.path) else {
                return nil
            }
            return url
        }

        guard !validURLs.isEmpty else {
            userDefaults.removeObject(forKey: UserDefaultsKey.persistedFileListPaths)
            return
        }

        await addURLs(validURLs)
    }

    public func expandAll() {
        var updated = files
        var changed = false
        for idx in updated.indices {
            if !updated[idx].isExpanded {
                updated[idx].isExpanded = true
                changed = true
            }
            if updated[idx].hasAttachments && !updated[idx].isAttachmentsExpanded {
                updated[idx].isAttachmentsExpanded = true
                changed = true
            }
        }
        guard changed else { return }
        isUpdatingExpansionOnly = true
        files = updated
        isUpdatingExpansionOnly = false
    }

    public func collapseAll() {
        var updated = files
        var changed = false
        for idx in updated.indices {
            if updated[idx].isExpanded {
                updated[idx].isExpanded = false
                changed = true
            }
            if updated[idx].isAttachmentsExpanded {
                updated[idx].isAttachmentsExpanded = false
                changed = true
            }
        }
        guard changed else { return }
        isUpdatingExpansionOnly = true
        files = updated
        isUpdatingExpansionOnly = false
    }

    public func toggleFileExpanded(id: UUID) {
        guard let idx = files.firstIndex(where: { $0.id == id }) else { return }
        isUpdatingExpansionOnly = true
        files[idx].isExpanded.toggle()
        isUpdatingExpansionOnly = false
    }

    public func toggleAttachmentsExpanded(id: UUID) {
        guard let idx = files.firstIndex(where: { $0.id == id }) else { return }
        isUpdatingExpansionOnly = true
        files[idx].isAttachmentsExpanded.toggle()
        isUpdatingExpansionOnly = false
    }

    public func setTrackSelected(fileID: UUID, trackID: Int, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }),
              let tIdx = files[fIdx].tracks.firstIndex(where: { $0.id == trackID }) else { return }
        guard files[fIdx].tracks[tIdx].isSelected != isSelected else { return }
        files[fIdx].tracks[tIdx].isSelected = isSelected
    }

    public func setChaptersSelected(fileID: UUID, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        guard files[fIdx].extractChapters != isSelected else { return }
        files[fIdx].extractChapters = isSelected
    }

    public func setCuesheetSelected(fileID: UUID, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        guard files[fIdx].extractCuesheet != isSelected else { return }
        files[fIdx].extractCuesheet = isSelected
    }

    public func setTagsSelected(fileID: UUID, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        guard files[fIdx].extractTags != isSelected else { return }
        files[fIdx].extractTags = isSelected
    }

    public func toggleAllAttachments(fileID: UUID) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        let target = files[fIdx].attachmentsSelectionState != .on
        var updated = files
        for aIdx in updated[fIdx].attachments.indices {
            updated[fIdx].attachments[aIdx].isSelected = target
        }
        files = updated
    }

    public func setAttachmentSelected(fileID: UUID, attachmentID: Int, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }),
              let aIdx = files[fIdx].attachments.firstIndex(where: { $0.id == attachmentID }) else { return }
        guard files[fIdx].attachments[aIdx].isSelected != isSelected else { return }
        files[fIdx].attachments[aIdx].isSelected = isSelected
    }

    // MARK: - Batch Extract Live Sync

    public func selectionState(for key: BatchExtractKey) -> TriStateSelection {
        if let cached = batchExtractItems.first(where: { $0.key == key }) {
            return cached.selectionState
        }
        return .off
    }

    public func toggleBatchItem(_ key: BatchExtractKey) {
        let targetState = selectionState(for: key) != .on
        var updated = files
        var changed = false

        switch key {
        case .track(let type, let index):
            for fIdx in updated.indices {
                if let tIdx = updated[fIdx].tracks.firstIndex(where: { $0.type == type && $0.typeIndex == index }) {
                    if updated[fIdx].tracks[tIdx].isSelected != targetState {
                        updated[fIdx].tracks[tIdx].isSelected = targetState
                        changed = true
                    }
                }
            }
        case .chapters:
            for fIdx in updated.indices where updated[fIdx].hasChapters {
                if updated[fIdx].extractChapters != targetState {
                    updated[fIdx].extractChapters = targetState
                    changed = true
                }
            }
        case .cuesheet:
            for fIdx in updated.indices where preferences.detectTagsAndCuesheets && updated[fIdx].hasCuesheet {
                if updated[fIdx].extractCuesheet != targetState {
                    updated[fIdx].extractCuesheet = targetState
                    changed = true
                }
            }
        case .tags:
            for fIdx in updated.indices where updated[fIdx].hasTags {
                if updated[fIdx].extractTags != targetState {
                    updated[fIdx].extractTags = targetState
                    changed = true
                }
            }
        case .attachments:
            for fIdx in updated.indices where updated[fIdx].hasAttachments {
                for aIdx in updated[fIdx].attachments.indices {
                    if updated[fIdx].attachments[aIdx].isSelected != targetState {
                        updated[fIdx].attachments[aIdx].isSelected = targetState
                        changed = true
                    }
                }
            }
        }

        if changed {
            files = updated
        }
    }

    public func selectionState(for key: BatchLanguageFlagKey) -> TriStateSelection {
        batchLanguageFlagItems.first(where: { $0.key == key })?.selectionState ?? .off
    }

    /// Checks every matching audio/subtitle/video track across all files (or unchecks them when the row is `.on`)
    /// in one `files` assignment, so positional rows and Files List checkboxes stay in sync.
    public func toggleBatchLanguageFlagItem(_ key: BatchLanguageFlagKey) {
        let targetState = selectionState(for: key) != .on
        var updated = files
        var changed = false

        for fIdx in updated.indices {
            for tIdx in updated[fIdx].tracks.indices where key.matches(updated[fIdx].tracks[tIdx]) {
                if updated[fIdx].tracks[tIdx].isSelected != targetState {
                    updated[fIdx].tracks[tIdx].isSelected = targetState
                    changed = true
                }
            }
        }

        if changed {
            files = updated
        }
    }

    public func selectionState(for key: BatchCodecKey) -> TriStateSelection {
        batchCodecItems.first(where: { $0.key == key })?.selectionState ?? .off
    }

    /// Checks every track matching `key` across all loaded files (or unchecks them when `.on`)
    /// in one `files` assignment.
    public func toggleBatchCodecItem(_ key: BatchCodecKey) {
        let targetState = selectionState(for: key) != .on
        var updated = files
        var changed = false

        for fIdx in updated.indices {
            for tIdx in updated[fIdx].tracks.indices where key.matches(updated[fIdx].tracks[tIdx]) {
                if updated[fIdx].tracks[tIdx].isSelected != targetState {
                    updated[fIdx].tracks[tIdx].isSelected = targetState
                    changed = true
                }
            }
        }

        if changed {
            files = updated
        }
    }

    /// Returns the number of tracks across all loaded files matching `rule`.
    public func matchingTrackCount(matching rule: SelectionRule) -> Int {
        guard rule.hasAnyCriterion else { return 0 }
        var count = 0
        for file in files {
            for track in file.tracks where rule.matches(track) {
                count += 1
            }
        }
        return count
    }

    /// Computes the tri-state selection of all tracks across loaded files matching `rule`.
    public func selectionState(matching rule: SelectionRule) -> TriStateSelection {
        guard rule.hasAnyCriterion else { return .off }
        var total = 0
        var selected = 0
        for file in files {
            for track in file.tracks where rule.matches(track) {
                total += 1
                if track.isSelected { selected += 1 }
            }
        }
        if total == 0 || selected == 0 { return .off }
        return selected == total ? .on : .mixed
    }

    /// Toggles all tracks matching `rule` across loaded files in one `files` assignment.
    public func toggleTracks(matching rule: SelectionRule) {
        guard rule.hasAnyCriterion else { return }
        let targetState = selectionState(matching: rule) != .on
        var updated = files
        var changed = false

        for fIdx in updated.indices {
            for tIdx in updated[fIdx].tracks.indices where rule.matches(updated[fIdx].tracks[tIdx]) {
                if updated[fIdx].tracks[tIdx].isSelected != targetState {
                    updated[fIdx].tracks[tIdx].isSelected = targetState
                    changed = true
                }
            }
        }

        if changed {
            files = updated
        }
    }

    /// Returns the number of tracks whose name matches `query` (case-insensitive substring or regex).
    public func matchingTrackCount(
        forNameQuery query: String,
        isRegex: Bool = false,
        trackType: MKVTrackType? = nil
    ) -> Int {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let rule = SelectionRule(trackType: trackType, namePattern: trimmed, isRegex: isRegex)
        return matchingTrackCount(matching: rule)
    }

    /// Computes the tri-state selection for tracks whose name matches `query`.
    public func selectionState(
        matchingTrackName query: String,
        isRegex: Bool = false,
        trackType: MKVTrackType? = nil
    ) -> TriStateSelection {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .off }
        let rule = SelectionRule(trackType: trackType, namePattern: trimmed, isRegex: isRegex)
        return selectionState(matching: rule)
    }

    /// Toggles tracks whose name matches `query` across all loaded files in one `files` assignment.
    public func toggleTracks(
        matchingName query: String,
        isRegex: Bool = false,
        trackType: MKVTrackType? = nil
    ) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let rule = SelectionRule(trackType: trackType, namePattern: trimmed, isRegex: isRegex)
        toggleTracks(matching: rule)
    }

    // MARK: - Selection Presets (v1.2.0)

    /// The currently configured auto-apply preset, or `nil` if unset or no longer present.
    public var activeAutoApplySelectionPreset: SelectionPreset? {
        guard let presetID = preferences.autoApplySelectionPresetID else { return nil }
        return preferences.savedSelectionPresets.first { $0.id == presetID }
    }

    /// Inserts a new preset or updates an existing preset with the same `id`, persisting via `preferences`.
    public func saveSelectionPreset(_ preset: SelectionPreset) {
        var updated = preferences
        if let index = updated.savedSelectionPresets.firstIndex(where: { $0.id == preset.id }) {
            updated.savedSelectionPresets[index] = preset
        } else {
            updated.savedSelectionPresets.append(preset)
        }
        preferences = updated
    }

    /// Deletes the preset with `id` and clears `autoApplySelectionPresetID` if it pointed to that preset.
    public func deleteSelectionPreset(id: UUID) {
        var updated = preferences
        updated.savedSelectionPresets.removeAll { $0.id == id }
        if updated.autoApplySelectionPresetID == id {
            updated.autoApplySelectionPresetID = nil
        }
        preferences = updated
    }

    /// Sets the auto-apply preset ID (or `nil` to disable auto-apply). Clears to `nil` if `id` does not exist.
    public func setAutoApplySelectionPreset(id: UUID?) {
        var updated = preferences
        if let id, updated.savedSelectionPresets.contains(where: { $0.id == id }) {
            updated.autoApplySelectionPresetID = id
        } else {
            updated.autoApplySelectionPresetID = nil
        }
        preferences = updated
    }

    /// Applies `preset` across all loaded files in a single `files` assignment.
    public func applySelectionPreset(_ preset: SelectionPreset) {
        guard !files.isEmpty else { return }
        let updated = files.map { preset.applied(to: $0) }
        if updated != files {
            files = updated
        }
    }

    /// Applies the saved preset matching `id` across all loaded files, if present.
    public func applySelectionPreset(id: UUID) {
        guard let preset = preferences.savedSelectionPresets.first(where: { $0.id == id }) else {
            return
        }
        applySelectionPreset(preset)
    }

    // MARK: - On-Demand JSON Inspector & Finder Helpers

    public func presentJSONInspector(forFileID id: UUID) {
        guard let file = files.first(where: { $0.id == id }) else { return }
        jsonInspectorFile = file
    }

    public func loadJSONForInspector(file: MKVFile) async throws -> String {
        if !file.rawJSON.isEmpty {
            return file.rawJSON
        }
        guard let mkvmergeURL = toolDiscovery.mkvmergeURL else {
            throw MKVMergeInspectorError.processFailed(
                file: file.fileName,
                exitCode: -1,
                details: "mkvmerge is not available. Configure MKVToolNix in Settings."
            )
        }
        guard FileManager.default.fileExists(atPath: file.url.path) else {
            throw MKVMergeInspectorError.processFailed(
                file: file.fileName,
                exitCode: -1,
                details: "File no longer exists at \(file.url.path)."
            )
        }
        return try await inspector.fetchPrettyJSON(for: file.url, mkvmergeURL: mkvmergeURL)
    }

    public func revealFileInFinder(id: UUID) {
        guard let file = files.first(where: { $0.id == id }) else { return }
        revealFileInFinder(file)
    }

    public func revealFileInFinder(_ file: MKVFile) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    // MARK: - In-place track header editing

    public var canEditTrackProperties: Bool {
        !isShuttingDown && !isDemoSnapshotMode && !isExtracting && !isEditingTrackProperties
            && toolDiscovery.mkvpropeditURL != nil
            && files.contains { $0.tracks.contains(where: \.isSelected) }
    }

    public func previewTrackPropertyEdits(patch: TrackPropertyEditPatch) -> [FilePropertyEditPlan] {
        MKVPropEditRunner.buildPlans(files: files, patch: patch, mkvpropeditURL: toolDiscovery.mkvpropeditURL)
    }

    /// Apply only the immutable preview the user confirmed, including the original tool path.
    public func applyTrackPropertyEdits(plans: [FilePropertyEditPlan]) async -> MKVPropEditBatchResult {
        guard canEditTrackProperties, let mergeURL = toolDiscovery.mkvmergeURL,
              let patch = plans.first?.patch, plans == previewTrackPropertyEdits(patch: patch) else {
            let message = "Cannot apply these changes. Check the tools and selected tracks, then review the preview again."
            appendLog(.warning, message)
            return MKVPropEditBatchResult(results: [], wasCancelled: false, refusal: message)
        }
        isEditingTrackProperties = true
        lastPropEditSummary = nil
        defer { isEditingTrackProperties = false }

        let extractURL = toolDiscovery.mkvextractURL
        let inspectionPreferences = preferences
        // Keep a handle for application termination and forward cancellation from the sheet.
        let edit = Task { [propEditRunner] in await propEditRunner.run(plans: plans) }
        activeHeaderEdit = edit
        var batch = await withTaskCancellationHandler {
            await edit.value
        } onCancel: {
            edit.cancel()
        }
        activeHeaderEdit = nil
        var refreshed: [UUID: MKVFile] = [:]
        for result in batch.results {
            if let command = result.executedCommand {
                lastExecutedCommand = command
                appendLog(.command, command)
            }
            let level: LogLevel = switch result.outcome {
            case .success: .info
            case .warning, .cancelled: .warning
            case .failure: .error
            }
            appendLog(level, "mkvpropedit \(result.outcome) — \(result.fileURL.lastPathComponent) \(result.detail)")
            guard result.succeeded, !isShuttingDown else { continue }
            do {
                // Cancelling later edits cannot undo earlier writes. Finish refreshing those files
                // independently of the caller's cancellation, while still allowing app shutdown.
                let refresh = Task { [inspector] in
                    try await inspector.inspectFile(
                        at: result.fileURL, mkvmergeURL: mergeURL,
                        mkvextractURL: extractURL, preferences: inspectionPreferences
                    )
                }
                activeHeaderRefresh = refresh
                defer { activeHeaderRefresh = nil }
                refreshed[result.fileID] = try await refresh.value
            } catch {
                batch.refreshFailureCount += 1
                appendLog(.error, "Couldn’t refresh \(result.fileURL.lastPathComponent) — \(error.localizedDescription)")
            }
        }

        // Merge into the current list after all suspensions. Preserve identity, selection, order
        // and disclosure, and trigger the existing batch and pre-flight rebuild only once.
        if !refreshed.isEmpty {
            files = files.map { current in
                guard let fresh = refreshed[current.id], fresh.url.path == current.url.standardizedFileURL.path
                else { return current }
                let trackIDs = Set(current.selectedTracks.map(\.id))
                let attachmentIDs = Set(current.selectedAttachments.map(\.id))
                var updated = current
                updated.tracks = fresh.tracks.map { track in
                    var track = track
                    track.isSelected = trackIDs.contains(track.id)
                    return track
                }
                updated.attachments = fresh.attachments.map { attachment in
                    var attachment = attachment
                    attachment.isSelected = attachmentIDs.contains(attachment.id)
                    return attachment
                }
                updated.chaptersCount = fresh.chaptersCount
                updated.hasTags = fresh.hasTags
                updated.hasCuesheet = fresh.hasCuesheet
                updated.rawJSON = fresh.rawJSON
                return updated
            }
        }
        lastPropEditSummary = batch.summary
        appendLog(.info, batch.summary)
        return batch
    }

    // MARK: - Extraction Execution

    public func buildExtractionPlans() -> [ExtractionPlan] {
        let customOutputURL = customOutputDirectoryURL
        return files.compactMap { makeExtractionPlan(for: $0, customOutputURL: customOutputURL) }
    }

    /// Copy-pasteable, shell-escaped `mkvextract` command for `fileID`'s currently checked items, resolved
    /// with the current preferences, output folder, and `existingFileBehavior` (display/clipboard only).
    /// `nil` when the file is unknown, nothing is checked, `mkvextract` is unavailable, or every output is skipped.
    public func copyableCommand(for fileID: UUID) -> String? {
        guard let mkvextractURL = toolDiscovery.mkvextractURL,
              let file = files.first(where: { $0.id == fileID }),
              let plan = makeExtractionPlan(for: file, customOutputURL: customOutputDirectoryURL) else {
            return nil
        }
        let resolved = MKVExtractRunner.resolvePlan(plan)
        guard resolved.hasWork else { return nil }
        return MKVExtractRunner.shellEscapedCommand(
            executablePath: mkvextractURL.path,
            arguments: resolved.arguments
        )
    }

    private var customOutputDirectoryURL: URL? {
        let trimmedOutputDir = outputDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedOutputDir.isEmpty else { return nil }
        return URL(
            fileURLWithPath: (trimmedOutputDir as NSString).expandingTildeInPath,
            isDirectory: true
        ).standardizedFileURL
    }

    private func makeExtractionPlan(for file: MKVFile, customOutputURL: URL?) -> ExtractionPlan? {
        guard file.hasAnySelection(detectTagsAndCuesheets: preferences.detectTagsAndCuesheets) else {
            return nil
        }
        return ExtractionPlan(
            sourceURL: file.url,
            outputDirectory: customOutputURL ?? file.sourceDirectory,
            selectedTracks: file.selectedTracks,
            extractTimecodes: extractTimecodes,
            extractCues: extractCues,
            extractChapters: file.hasChapters && file.extractChapters,
            extractTags: file.hasTags && file.extractTags,
            extractCuesheet: preferences.detectTagsAndCuesheets && file.hasCuesheet && file.extractCuesheet,
            selectedAttachments: file.selectedAttachments,
            allAttachments: file.attachments,
            preferences: preferences
        )
    }

    public func beginExtraction() {
        guard canBeginExtraction else { return }
        startExtraction(for: files)
    }

    /// Re-runs extraction only for files that failed in the most recent batch run,
    /// preserving each file's exact track, attachment, chapter, and tag selection state.
    public func retryFailedExtractions() {
        guard canRetryFailed else { return }
        let failedSet = Set(failedFileIDs)
        let retryTargets = files.filter { failedSet.contains($0.id) }
        guard !retryTargets.isEmpty else { return }
        startExtraction(for: retryTargets)
    }

    private func startExtraction(for targetFiles: [MKVFile]) {
        guard !isExtracting, let mkvextractURL = toolDiscovery.mkvextractURL else { return }

        let customOutputURL = customOutputDirectoryURL
        let sizeProvider = sourceFileSizeProvider
        let jobSpecs: [(fileID: UUID, plan: ExtractionPlan, weightBytes: Int64)] = targetFiles.compactMap { file in
            guard let plan = makeExtractionPlan(for: file, customOutputURL: customOutputURL) else {
                return nil
            }
            let weight = ExtractionPreFlightSummary.estimatedBytes(for: plan, sourceFileSize: sizeProvider)
            return (fileID: file.id, plan: plan, weightBytes: weight)
        }
        guard !jobSpecs.isEmpty else { return }

        // Snapshot progress presentation style so mid-run preference edits never collide.
        let runStyle = preferences.progressBarStyle
        activeProgressStyle = runStyle
        cancelModernAutoDismissTimer()

        batchRunState = .running
        hasCompletedExtraction = false
        failedFileIDs = []
        modernTrayEndedCleanly = false
        estimatedTimeRemaining = nil
        smoothedETA = nil
        extractionStartDate = now()

        switch runStyle {
        case .classic:
            isShowingProgressSheet = true
            isModernProgressTrayVisible = false
        case .modern:
            isShowingProgressSheet = false
            isModernProgressTrayVisible = true
        }

        totalFilesInBatch = jobSpecs.count
        completedFilesInBatch = 0
        currentFileIndex = 1
        currentFileProgress = 0
        currentFileName = jobSpecs.first?.plan.sourceURL.lastPathComponent ?? ""
        activeExtractionFileNames = []
        activeWorkerIDs = []
        fileByteWeights = Dictionary(uniqueKeysWithValues: jobSpecs.map { ($0.fileID, $0.weightBytes) })
        perFileProgress = Dictionary(uniqueKeysWithValues: jobSpecs.map { ($0.fileID, 0.0) })
        totalBatchBytes = jobSpecs.reduce(Int64(0)) { acc, spec in
            acc.addingReportingOverflow(spec.weightBytes).overflow ? Int64.max : acc + spec.weightBytes
        }

        lastOutputDirectories = Array(Set(jobSpecs.map { $0.plan.outputDirectory }))
        lastExecutedCommand = nil
        lastBatchPostProcessingSummary = ExtractionPostProcessingSummary()
        missingFontsByFileName = [:]

        let recommendedConcurrency = volumeStorageService.recommendedConcurrency(
            forSourceURLs: jobSpecs.map(\.plan.sourceURL),
            destinationURLs: jobSpecs.map(\.plan.outputDirectory),
            allowConcurrentSSD: preferences.allowConcurrentSSDExtraction
        )
        let effectiveConcurrency = min(max(recommendedConcurrency, 1), jobSpecs.count)
        activeExtractionConcurrency = effectiveConcurrency

        let runID = UUID()
        activeExtractionRunID = runID

        let batchFontDeduplicator: FontDeduplicator? = preferences.deduplicateBatchFonts
            ? FontDeduplicator()
            : nil

        if effectiveConcurrency > 1 {
            appendLog(
                .info,
                "Starting batch extraction for \(jobSpecs.count) file(s) (\(effectiveConcurrency) concurrent SSD workers)…"
            )
        } else {
            appendLog(.info, "Starting batch extraction for \(jobSpecs.count) file(s)…")
        }

        struct WorkerCompletion: Sendable {
            let fileID: UUID
            let sourceName: String
            let coalescer: ExtractionMessageCoalescer
            let result: Result<ExtractionFileResult, Error>
            let skippedAllOutputs: Bool
        }

        let extractorRef = extractor

        activeExtractionTask = Task { [weak self] in
            guard let model = self else { return }

            // Pre-resolve every plan sequentially off MainActor with a shared reservedPaths set
            // so concurrent workers targeting the same output folder can never collide or overwrite.
            let plansOnly = jobSpecs.map(\.plan)
            let resolvedCommands = await Task.detached(priority: .userInitiated) {
                MKVExtractRunner.resolveBatchPlans(plansOnly)
            }.value

            var warningFileCount = 0
            var failedFileCount = 0
            var failedIDSet: Set<UUID> = []
            var wasCancelled = Task.isCancelled
            var totalDeduplicatedFonts = 0
            var totalConvertedOutputs = 0
            var missingFontsByKey: [String: String] = [:]
            var perFileMissingFonts: [String: [String]] = [:]

            if !wasCancelled {
                let preparedJobs = Array(zip(jobSpecs, resolvedCommands))
                var activeNamesByID: [UUID: String] = [:]

                @MainActor
                func refreshActiveWorkerLabels() {
                    let orderedNames = model.activeWorkerIDs.compactMap { activeNamesByID[$0] }
                    model.activeExtractionFileNames = orderedNames
                    if orderedNames.count == 1, let single = orderedNames.first {
                        model.currentFileName = single
                    } else if orderedNames.count > 1 {
                        model.currentFileName = orderedNames.joined(separator: " & ")
                    }
                    model.currentFileIndex = min(
                        max(model.completedFilesInBatch + (orderedNames.isEmpty ? 0 : 1), 1),
                        model.totalFilesInBatch
                    )
                }

                await withTaskGroup(of: WorkerCompletion.self) { group in
                    var nextIndex = 0

                    @MainActor
                    func launchNext() {
                        guard nextIndex < preparedJobs.count, !wasCancelled, !Task.isCancelled else { return }
                        let (spec, resolved) = preparedJobs[nextIndex]
                        nextIndex += 1

                        let sourceName = spec.plan.sourceURL.lastPathComponent
                        model.activeWorkerIDs.append(spec.fileID)
                        activeNamesByID[spec.fileID] = sourceName
                        model.perFileProgress[spec.fileID] = 0
                        refreshActiveWorkerLabels()

                        if resolved.hasWork {
                            let command = MKVExtractRunner.shellEscapedCommand(
                                executablePath: mkvextractURL.path,
                                arguments: resolved.arguments
                            )
                            model.lastExecutedCommand = command
                            model.appendLog(.command, command)
                        } else {
                            model.appendLog(.info, "All selected outputs already exist for \(sourceName); skipping.")
                        }

                        let coalescer = ExtractionMessageCoalescer(
                            runID: runID,
                            fileID: spec.fileID,
                            fileName: sourceName
                        )
                        let plan = spec.plan
                        let skippedAll = !resolved.hasWork
                        let onMessage: @Sendable (MKVExtractGUIMessage) -> Void = { [weak model] message in
                            coalescer.enqueue(message, target: model)
                        }

                        group.addTask {
                            do {
                                let fileResult = try await extractorRef.extractDetailed(
                                    plan: plan,
                                    resolved: resolved,
                                    mkvextractURL: mkvextractURL,
                                    fontDeduplicator: batchFontDeduplicator,
                                    onMessage: onMessage
                                )
                                return WorkerCompletion(
                                    fileID: spec.fileID,
                                    sourceName: sourceName,
                                    coalescer: coalescer,
                                    result: .success(fileResult),
                                    skippedAllOutputs: skippedAll
                                )
                            } catch {
                                return WorkerCompletion(
                                    fileID: spec.fileID,
                                    sourceName: sourceName,
                                    coalescer: coalescer,
                                    result: .failure(error),
                                    skippedAllOutputs: skippedAll
                                )
                            }
                        }
                    }

                    for _ in 0..<effectiveConcurrency {
                        launchNext()
                    }

                    while let completion = await group.next() {
                        completion.coalescer.flushNow(to: model)
                        model.activeWorkerIDs.removeAll { $0 == completion.fileID }
                        activeNamesByID.removeValue(forKey: completion.fileID)

                        switch completion.result {
                        case .success(let fileResult):
                            totalDeduplicatedFonts += fileResult.deduplicatedFontsCount
                            totalConvertedOutputs += fileResult.convertedOutputsCount
                            if !fileResult.missingFonts.isEmpty {
                                perFileMissingFonts[completion.sourceName] = fileResult.missingFonts
                                for font in fileResult.missingFonts {
                                    let key = ASSFontAnalyzer.normalizeFontKey(font)
                                    if !key.isEmpty, missingFontsByKey[key] == nil {
                                        missingFontsByKey[key] = font
                                    }
                                }
                            }

                            switch fileResult.outcome {
                            case .succeeded:
                                model.perFileProgress[completion.fileID] = 1.0
                                model.completedFilesInBatch += 1
                                model.appendLog(.info, "Finished \(completion.sourceName) successfully.")
                            case .succeededWithWarnings(let warnings):
                                model.perFileProgress[completion.fileID] = 1.0
                                model.completedFilesInBatch += 1
                                warningFileCount += 1
                                model.appendLog(
                                    .warning,
                                    "Finished \(completion.sourceName) with \(max(warnings.count, 1)) warning(s)."
                                )
                            case .failed(let exitCode, let errors):
                                model.perFileProgress[completion.fileID] = 1.0
                                model.completedFilesInBatch += 1
                                failedFileCount += 1
                                failedIDSet.insert(completion.fileID)
                                let detail = errors.isEmpty ? "exit code \(exitCode)" : errors.joined(separator: "; ")
                                model.appendLog(.error, "Failed \(completion.sourceName): \(detail)")
                            case .cancelled:
                                wasCancelled = true
                                model.appendLog(.warning, "Cancelled while processing \(completion.sourceName).")
                                group.cancelAll()
                            }

                        case .failure(let error):
                            if Task.isCancelled {
                                wasCancelled = true
                                model.appendLog(.warning, "Cancelled extraction.")
                                group.cancelAll()
                            } else {
                                model.perFileProgress[completion.fileID] = 1.0
                                model.completedFilesInBatch += 1
                                failedFileCount += 1
                                failedIDSet.insert(completion.fileID)
                                model.appendLog(.error, "Error extracting \(completion.sourceName): \(error.localizedDescription)")
                            }
                        }

                        if model.activeWorkerIDs.isEmpty {
                            model.currentFileProgress = wasCancelled ? model.currentFileProgress : 1.0
                        } else {
                            let activeSum = model.activeWorkerIDs.reduce(0.0) { $0 + (model.perFileProgress[$1] ?? 0) }
                            model.currentFileProgress = activeSum / Double(model.activeWorkerIDs.count)
                        }
                        refreshActiveWorkerLabels()
                        model.recomputeEstimatedTimeRemaining()

                        if Task.isCancelled {
                            wasCancelled = true
                            group.cancelAll()
                        } else if !wasCancelled {
                            launchNext()
                        }
                    }
                }
            }

            let sortedMissingFonts = missingFontsByKey.values.sorted { lhs, rhs in
                let order = lhs.localizedCaseInsensitiveCompare(rhs)
                return order == .orderedSame ? lhs < rhs : order == .orderedAscending
            }
            model.missingFontsByFileName = perFileMissingFonts
            model.lastBatchPostProcessingSummary = ExtractionPostProcessingSummary(
                missingFonts: sortedMissingFonts,
                deduplicatedFontsCount: totalDeduplicatedFonts,
                convertedOutputsCount: totalConvertedOutputs
            )
            if totalDeduplicatedFonts > 0 {
                model.appendLog(
                    .info,
                    "Batch font deduplication skipped \(totalDeduplicatedFonts) duplicate font file(s)."
                )
            }

            model.failedFileIDs = jobSpecs.map(\.fileID).filter { failedIDSet.contains($0) }
            model.activeWorkerIDs.removeAll()
            model.activeExtractionFileNames.removeAll()
            model.estimatedTimeRemaining = nil
            model.smoothedETA = nil
            model.extractionStartDate = nil

            if wasCancelled {
                model.batchRunState = .cancelled
            } else if failedFileCount > 0 {
                model.batchRunState = .failed(failedFileCount)
            } else if warningFileCount > 0 {
                model.batchRunState = .completedWithWarnings(warningFileCount)
                model.hasCompletedExtraction = true
            } else {
                model.batchRunState = .completed
                model.hasCompletedExtraction = true
            }

            if model.activeProgressStyle == .modern && model.isModernProgressTrayVisible {
                let endedCleanly = !wasCancelled && failedFileCount == 0
                model.modernTrayEndedCleanly = endedCleanly
                if endedCleanly {
                    model.armModernAutoDismissIfConfigured()
                }
            }

            if !wasCancelled {
                Self.requestDockAttentionIfInactive()
                let summary = ExtractionCompletionSummary(
                    totalFiles: jobSpecs.count,
                    failedFiles: failedFileCount,
                    warningFiles: warningFileCount,
                    wasCancelled: false
                )
                let prefsSnapshot = model.preferences
                let activeNow = model.isAppActive()
                await model.completionNotificationService.deliverCompletionNotification(
                    summary: summary,
                    preferences: prefsSnapshot,
                    isAppActive: activeNow
                )
            }

            // Delivery can wait on the permission prompt. A run started meanwhile owns this state now.
            guard model.activeExtractionRunID == runID else { return }
            model.activeExtractionRunID = nil
            model.activeExtractionTask = nil
            model.recomputePreFlightSummary()
        }
    }

    internal func waitForActiveExtraction() async {
        await activeExtractionTask?.value
    }

    public func cancelExtraction() {
        guard isExtracting else { return }
        appendLog(.warning, "Sending SIGTERM to active mkvextract process…")
        activeExtractionTask?.cancel()
    }

    public func dismissProgressSheet() {
        guard !isExtracting else { return }
        isShowingProgressSheet = false
        batchRunState = .idle
    }

    // MARK: - Modern Progress State Machine (Wave 3A)

    /// Cancels any active auto-dismiss timer task and hides the Modern Progress tray cleanly.
    public func dismissModernProgressTray() {
        cancelModernAutoDismissTimer()
        guard !isExtracting else { return }
        isModernProgressTrayVisible = false
        isModernProgressHovered = false
        modernTrayEndedCleanly = false
        batchRunState = .idle
    }

    /// Pauses the remaining auto-dismiss delay timer while `hovered == true` and resumes the
    /// remaining duration when `hovered == false`.
    public func setModernProgressHovered(_ hovered: Bool) {
        guard isModernProgressHovered != hovered else { return }
        isModernProgressHovered = hovered

        guard isModernProgressTrayVisible,
              activeProgressStyle == .modern,
              !isExtracting,
              modernTrayEndedCleanly,
              !preferences.modernProgressManualDismissOnly,
              preferences.modernProgressDismissAfterDelay else {
            return
        }

        if hovered {
            guard let remaining = modernAutoDismissRemaining else { return }
            if let segmentStart = modernAutoDismissSegmentStart {
                let elapsed = max(0, now().timeIntervalSince(segmentStart))
                modernAutoDismissRemaining = max(0, remaining - elapsed)
            }
            modernAutoDismissSegmentStart = nil
            modernAutoDismissToken = nil
            cancelModernAutoDismissTaskOnly()
        } else {
            guard let remaining = modernAutoDismissRemaining else { return }
            scheduleModernAutoDismissTimer(for: remaining)
        }
    }

    /// Dismisses the finished Modern Progress tray on outside click when enabled, not manual-only,
    /// not extracting, and the run ended cleanly (0 failures, not cancelled).
    public func handleClickOutsideModernProgressTray() {
        guard isModernProgressTrayVisible,
              activeProgressStyle == .modern,
              !isExtracting,
              modernTrayEndedCleanly,
              !preferences.modernProgressManualDismissOnly,
              preferences.modernProgressDismissOnClickOutside else {
            return
        }
        dismissModernProgressTray()
    }

    /// Master-switch helper: sets `modernProgressManualDismissOnly` while preserving saved trigger checkboxes.
    public func setModernProgressManualDismissOnly(_ enabled: Bool) {
        var updated = preferences
        updated.setModernProgressManualDismissOnly(enabled)
        preferences = updated
    }

    /// Trigger helper: toggles delay auto-dismiss and clears `modernProgressManualDismissOnly` when enabled.
    public func setModernProgressDismissAfterDelay(_ enabled: Bool) {
        var updated = preferences
        updated.setModernProgressDismissAfterDelay(enabled)
        preferences = updated
    }

    /// Trigger helper: updates the delay duration clamped into `2...30` seconds.
    public func setModernProgressDismissDelaySeconds(_ seconds: Int) {
        var updated = preferences
        updated.setModernProgressDismissDelaySeconds(seconds)
        preferences = updated
    }

    /// Trigger helper: toggles click-outside auto-dismiss and clears `modernProgressManualDismissOnly` when enabled.
    public func setModernProgressDismissOnClickOutside(_ enabled: Bool) {
        var updated = preferences
        updated.setModernProgressDismissOnClickOutside(enabled)
        preferences = updated
    }

    /// Trigger helper: toggles add-files auto-dismiss and clears `modernProgressManualDismissOnly` when enabled.
    public func setModernProgressDismissOnAddFiles(_ enabled: Bool) {
        var updated = preferences
        updated.setModernProgressDismissOnAddFiles(enabled)
        preferences = updated
    }

    private func armModernAutoDismissIfConfigured() {
        guard isModernProgressTrayVisible,
              activeProgressStyle == .modern,
              !isExtracting,
              modernTrayEndedCleanly,
              !preferences.modernProgressManualDismissOnly,
              preferences.modernProgressDismissAfterDelay else {
            cancelModernAutoDismissTimer()
            return
        }

        let delay = TimeInterval(
            ExtractionPreferences.clampedDismissDelaySeconds(preferences.modernProgressDismissDelaySeconds)
        )
        modernAutoDismissRemaining = delay
        if isModernProgressHovered {
            modernAutoDismissSegmentStart = nil
            modernAutoDismissToken = nil
            cancelModernAutoDismissTaskOnly()
        } else {
            scheduleModernAutoDismissTimer(for: delay)
        }
    }

    private func scheduleModernAutoDismissTimer(for duration: TimeInterval) {
        cancelModernAutoDismissTaskOnly()
        if duration <= 0 {
            dismissModernProgressTray()
            return
        }

        let token = UUID()
        modernAutoDismissToken = token
        modernAutoDismissRemaining = duration
        modernAutoDismissSegmentStart = now()

        let sleep = sleepForDuration
        let task = Task { [weak self] in
            do {
                try await sleep(duration)
            } catch {
                return
            }
            guard let model = self,
                  !Task.isCancelled,
                  model.modernAutoDismissToken == token,
                  model.isModernProgressTrayVisible,
                  model.activeProgressStyle == .modern,
                  !model.isExtracting,
                  model.modernTrayEndedCleanly,
                  !model.isModernProgressHovered,
                  !model.preferences.modernProgressManualDismissOnly,
                  model.preferences.modernProgressDismissAfterDelay else {
                return
            }
            model.dismissModernProgressTray()
        }
        modernAutoDismissTaskBox.withLock { $0 = task }
    }

    private func cancelModernAutoDismissTaskOnly() {
        modernAutoDismissTaskBox.withLock { task in
            task?.cancel()
            task = nil
        }
    }

    private func cancelModernAutoDismissTimer() {
        modernAutoDismissToken = nil
        modernAutoDismissRemaining = nil
        modernAutoDismissSegmentStart = nil
        cancelModernAutoDismissTaskOnly()
    }

    // MARK: - Byte-Weighted Progress & ETA Helpers

    internal func updateWorkerProgress(fileID: UUID, fraction: Double) {
        guard isExtracting, fileByteWeights[fileID] != nil else { return }
        let clamped = min(max(fraction, 0), 1)
        perFileProgress[fileID] = clamped
        if activeWorkerIDs.isEmpty {
            currentFileProgress = clamped
        } else {
            let activeSum = activeWorkerIDs.reduce(0.0) { $0 + (perFileProgress[$1] ?? 0) }
            currentFileProgress = activeSum / Double(activeWorkerIDs.count)
        }
        recomputeEstimatedTimeRemaining()
    }

    internal func recomputeEstimatedTimeRemaining() {
        guard isExtracting, let startDate = extractionStartDate else {
            estimatedTimeRemaining = nil
            smoothedETA = nil
            return
        }
        let progress = overallBatchProgress
        let elapsed = now().timeIntervalSince(startDate)
        guard elapsed >= 1.0, progress > 0, progress < 1.0 else {
            estimatedTimeRemaining = nil
            return
        }
        let rawRemaining = elapsed * ((1.0 - progress) / progress)
        // Wrong size tags can make early progress vanishingly small, which overflows `Duration` in the view.
        guard rawRemaining < Self.maxDisplayedETA else {
            estimatedTimeRemaining = nil
            return
        }
        let updated: TimeInterval
        if let previous = smoothedETA {
            updated = Self.etaSmoothingAlpha * rawRemaining + (1.0 - Self.etaSmoothingAlpha) * previous
        } else {
            updated = rawRemaining
        }
        smoothedETA = updated
        estimatedTimeRemaining = max(updated, 0)
    }

    /// Test-friendly helper to configure active byte weights and start time for deterministic ETA/progress checks.
    internal func configureProgressSessionForTesting(
        weights: [UUID: Int64],
        startedAt: Date
    ) {
        batchRunState = .running
        totalFilesInBatch = weights.count
        fileByteWeights = weights
        perFileProgress = Dictionary(uniqueKeysWithValues: weights.keys.map { ($0, 0.0) })
        totalBatchBytes = weights.values.reduce(0, +)
        activeWorkerIDs = Array(weights.keys)
        extractionStartDate = startedAt
        smoothedETA = nil
        estimatedTimeRemaining = nil
    }

    // MARK: - Log Export & Native Service Facades

    /// Formats the extraction log as UTF-8 plain text with a timestamped header.
    public func formattedExtractionLogText() -> String {
        let exportedAt = now().formatted(.iso8601)
        var lines: [String] = [
            "\(AppConstants.appDisplayName) Extraction Log",
            "Exported: \(exportedAt)",
            "Entries: \(logs.count)",
            String(repeating: "-", count: 60)
        ]
        lines.reserveCapacity(logs.count + 4)
        for entry in logs {
            let tag: String = switch entry.level {
            case .command: "[CMD]"
            case .info: "[INFO]"
            case .warning: "[WARN]"
            case .error: "[ERR]"
            }
            lines.append("\(entry.timestamp.formatted(.iso8601)) \(tag) \(entry.message)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Writes `formattedExtractionLogText()` to `url` as UTF-8 plain text using an atomic write.
    public func saveExtractionLog(to url: URL) throws {
        guard url.isFileURL else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let text = formattedExtractionLogText()
        try Data(text.utf8).write(to: url, options: [.atomic])
    }

    /// Extracts a single track, attachment, chapters, or tags item into a private temporary directory
    /// for drag-to-Finder export.
    public func exportItemForDrag(
        _ item: DragExportItem,
        from fileID: UUID
    ) async throws -> TrackDragExportResult {
        guard !isEditingTrackProperties else {
            throw TrackDragExportError.invalidItem("Wait for track header editing to finish.")
        }
        guard let mkvextractURL = toolDiscovery.mkvextractURL else {
            throw TrackDragExportError.invalidItem("mkvextract is not installed.")
        }
        guard let file = files.first(where: { $0.id == fileID }) else {
            throw TrackDragExportError.invalidItem("Source file is no longer loaded.")
        }
        return try await dragExportService.exportItem(
            item,
            from: file,
            preferences: preferences,
            mkvextractURL: mkvextractURL
        )
    }

    // Finder may still be reading the staged file after the drag session ends.
    func retainFinderExport(_ result: TrackDragExportResult) {
        finderExportDirectories.insert(result.stagingDirectory)
    }

    func installFont(_ attachment: MKVAttachment, from fileID: UUID) async throws -> FontInstallItemStatus {
        let result = try await exportItemForDrag(.attachment(attachment), from: fileID)
        defer { try? FileManager.default.removeItem(at: result.stagingDirectory) }
        let candidate = FontInstallCandidate(sourceURL: result.exportedFileURL, contentType: attachment.contentType)
        let summary = try await fontInstallerService.installFonts([candidate], collisionBehavior: preferences.existingFileBehavior)
        return summary.results.first?.status ?? .failed(reason: "No font was installed.")
    }

    public func revealLastOutputInFinder() {
        if let dir = lastOutputDirectories.first {
            NSWorkspace.shared.open(dir)
        } else if !outputDirectoryPath.isEmpty {
            let url = URL(fileURLWithPath: (outputDirectoryPath as NSString).expandingTildeInPath, isDirectory: true)
            NSWorkspace.shared.open(url)
        } else if let firstFile = files.first {
            NSWorkspace.shared.activateFileViewerSelecting([firstFile.url])
        }
    }

    public func appendLog(_ level: LogLevel, _ message: String) {
        appendLogs([(level, message)])
    }

    public func appendLogs(_ entries: [(LogLevel, String)]) {
        guard !entries.isEmpty else { return }
        let now = Date()
        var newEntries: [LogEntry] = []
        newEntries.reserveCapacity(entries.count)
        for (level, rawMessage) in entries {
            let safeMessage: String
            if rawMessage.count > Self.maxLogMessageLength {
                safeMessage = String(rawMessage.prefix(Self.maxLogMessageLength)) + "… [truncated]"
            } else {
                safeMessage = rawMessage
            }
            newEntries.append(LogEntry(timestamp: now, level: level, message: safeMessage))
        }

        logs.append(contentsOf: newEntries)
        if logs.count > Self.maxLogEntriesTrimThreshold {
            logs.removeFirst(logs.count - Self.maxLogEntriesTarget)
        }
    }

    public func clearLogs() {
        logs.removeAll()
    }

    // MARK: - Derived State Computation

    private func handleFilesDidChange(oldCount: Int) {
        filesMutationCount += 1
        if files.isEmpty {
            hasCompletedExtraction = false
            failedFileIDs.removeAll()
        }
        if files.count != oldCount {
            let validIDs = Set(files.map(\.id))
            if !selectedFileIDs.isEmpty {
                let pruned = selectedFileIDs.intersection(validIDs)
                if pruned != selectedFileIDs {
                    selectedFileIDs = pruned
                }
            }
            if !failedFileIDs.isEmpty {
                let prunedFailed = failedFileIDs.filter { validIDs.contains($0) }
                if prunedFailed != failedFileIDs {
                    failedFileIDs = prunedFailed
                }
            }
        }
        rebuildDerivedState(recomputeBatch: !isUpdatingExpansionOnly)
        if !isUpdatingExpansionOnly {
            syncPersistedFileListPaths()
            syncMenuState()
        }
    }

    private func rebuildDerivedState(recomputeBatch: Bool) {
        let detectCuesheet = preferences.detectTagsAndCuesheets
        visibleFilesListRows = Self.buildVisibleRows(files: files, detectTagsAndCuesheets: detectCuesheet)

        guard recomputeBatch else { return }
        let summary = Self.computeBatchSummary(files: files, detectTagsAndCuesheets: detectCuesheet)
        if summary.items != batchExtractItems {
            batchExtractItems = summary.items
        }
        if summary.languageFlagItems != batchLanguageFlagItems {
            batchLanguageFlagItems = summary.languageFlagItems
        }
        if summary.codecItems != batchCodecItems {
            batchCodecItems = summary.codecItems
        }
        if summary.hasAnyChecked != hasAnyCheckedItem {
            hasAnyCheckedItem = summary.hasAnyChecked
        }
        recomputePreFlightSummary()
    }

    public func recomputePreFlightSummary() {
        let plans = buildExtractionPlans()
        guard !plans.isEmpty else {
            let empty = ExtractionPreFlightSummary(collisionPolicy: preferences.existingFileBehavior)
            if empty != preFlightSummary {
                preFlightSummary = empty
            }
            return
        }

        let resolvedBatch: [ResolvedExtractionCommand]
        if isDemoSnapshotMode {
            resolvedBatch = MKVExtractRunner.resolveBatchPlans(plans, fileExists: { _ in false })
        } else {
            // Cache per-directory entry sets once so large batches (e.g., 200 files x 50 fonts)
            // avoid thousands of redundant stat() syscalls on @MainActor while remaining exact.
            var dirEntriesCache: [String: Set<String>] = [:]
            let fm = FileManager.default
            resolvedBatch = MKVExtractRunner.resolveBatchPlans(plans) { candidateURL in
                let parentPath = candidateURL.deletingLastPathComponent().standardizedFileURL.path
                let entries: Set<String>
                if let cached = dirEntriesCache[parentPath] {
                    entries = cached
                } else {
                    let loaded: Set<String>
                    if let names = try? fm.contentsOfDirectory(atPath: parentPath) {
                        loaded = Set(names.map { $0.folding(options: .caseInsensitive, locale: nil) })
                    } else {
                        loaded = []
                    }
                    dirEntriesCache[parentPath] = loaded
                    entries = loaded
                }
                let foldedName = candidateURL.lastPathComponent.folding(options: .caseInsensitive, locale: nil)
                guard entries.contains(foldedName) else { return false }
                return fm.fileExists(atPath: candidateURL.path)
            }
        }

        var outputCount = 0
        var collisionCount = 0
        var estimatedBytes: Int64 = 0
        let sizeProvider = sourceFileSizeProvider

        for (plan, resolved) in zip(plans, resolvedBatch) {
            outputCount += resolved.outputFiles.count
            collisionCount += resolved.collisionCount
            let planBytes = ExtractionPreFlightSummary.estimatedBytes(for: plan, sourceFileSize: sizeProvider)
            estimatedBytes = estimatedBytes.addingReportingOverflow(planBytes).overflow
                ? Int64.max
                : estimatedBytes + planBytes
        }

        let availableDiskBytes: Int64?
        if isDemoSnapshotMode {
            availableDiskBytes = nil
        } else {
            var seenDirs: Set<String> = []
            var minFree: Int64?
            for plan in plans {
                let dirPath = plan.outputDirectory.standardizedFileURL.path
                guard seenDirs.insert(dirPath).inserted else { continue }
                if let free = volumeStorageService.availableDiskBytes(for: plan.outputDirectory) {
                    minFree = minFree.map { min($0, free) } ?? free
                }
            }
            availableDiskBytes = minFree
        }

        let updated = ExtractionPreFlightSummary(
            fileCount: plans.count,
            outputCount: outputCount,
            estimatedBytes: estimatedBytes,
            collisionCount: collisionCount,
            collisionPolicy: preferences.existingFileBehavior,
            availableDiskBytes: availableDiskBytes
        )
        if updated != preFlightSummary {
            preFlightSummary = updated
        }
    }

    private func syncPersistedFileListPaths() {
        guard !isDemoSnapshotMode else { return }
        guard preferences.restoreFileListAtRelaunch else {
            userDefaults.removeObject(forKey: UserDefaultsKey.persistedFileListPaths)
            return
        }
        let paths = files.map { $0.url.standardizedFileURL.path }
        if paths.isEmpty {
            userDefaults.removeObject(forKey: UserDefaultsKey.persistedFileListPaths)
        } else {
            userDefaults.set(paths, forKey: UserDefaultsKey.persistedFileListPaths)
        }
    }

    private static func affectsPreFlight(_ lhs: ExtractionPreferences, _ rhs: ExtractionPreferences) -> Bool {
        lhs.existingFileBehavior != rhs.existingFileBehavior
            || lhs.createSubfolderPerFile != rhs.createSubfolderPerFile
            || lhs.filenameStyle != rhs.filenameStyle
            || lhs.languageCodeFormat != rhs.languageCodeFormat
            || lhs.includeTrackNameInFilenames != rhs.includeTrackNameInFilenames
            || lhs.appendForcedTag != rhs.appendForcedTag
            || lhs.includeSDHTag != rhs.includeSDHTag
            || lhs.sdhTagStyle != rhs.sdhTagStyle
            || lhs.includeCommentaryTag != rhs.includeCommentaryTag
            || lhs.includeDefaultTag != rhs.includeDefaultTag
            || lhs.customFilenameTemplate != rhs.customFilenameTemplate
            || lhs.extractAttachmentsToFontsFolder != rhs.extractAttachmentsToFontsFolder
            || lhs.deduplicateBatchFonts != rhs.deduplicateBatchFonts
            || lhs.chapterFormat != rhs.chapterFormat
            || lhs.chapterExportFormat != rhs.chapterExportFormat
            || lhs.subtitleConversionFormat != rhs.subtitleConversionFormat
            || lhs.wrapRawStreamsInPlayableContainer != rhs.wrapRawStreamsInPlayableContainer
    }

    static func buildVisibleRows(
        files: [MKVFile],
        detectTagsAndCuesheets: Bool
    ) -> [FilesListRow] {
        var rows: [FilesListRow] = []
        rows.reserveCapacity(files.count * 4)

        for (fileIndex, file) in files.enumerated() {
            rows.append(.fileHeader(
                fileID: file.id,
                fileName: file.fileName,
                isExpanded: file.isExpanded,
                isFirst: fileIndex == 0
            ))

            guard file.isExpanded else { continue }

            for track in file.tracks {
                rows.append(.track(
                    fileID: file.id,
                    trackID: track.id,
                    title: track.inviskaRowTitle,
                    isDefault: track.isDefault,
                    isForced: track.isForced,
                    isSelected: track.isSelected
                ))
            }

            if file.hasChapters {
                rows.append(.chapters(
                    fileID: file.id,
                    chaptersCount: file.chaptersCount,
                    isSelected: file.extractChapters
                ))
            }

            if detectTagsAndCuesheets && file.hasCuesheet {
                rows.append(.cuesheet(
                    fileID: file.id,
                    isSelected: file.extractCuesheet
                ))
            }

            if file.hasTags {
                rows.append(.tags(
                    fileID: file.id,
                    isSelected: file.extractTags
                ))
            }

            if file.hasAttachments {
                rows.append(.attachmentsHeader(
                    fileID: file.id,
                    count: file.attachments.count,
                    isExpanded: file.isAttachmentsExpanded,
                    selectionState: file.attachmentsSelectionState
                ))

                if file.isAttachmentsExpanded {
                    for attachment in file.attachments {
                        rows.append(.attachment(
                            fileID: file.id,
                            attachmentID: attachment.id,
                            fileName: attachment.fileName,
                            formattedSize: attachment.formattedSize,
                            isSelected: attachment.isSelected
                        ))
                    }
                }
            }
        }

        return rows
    }

    private struct BatchSummary {
        var items: [BatchExtractItem] = []
        var languageFlagItems: [BatchLanguageFlagItem] = []
        var codecItems: [BatchCodecItem] = []
        var hasAnyChecked = false
    }

    /// Computes `batchExtractItems`, `batchLanguageFlagItems`, `batchCodecItems`, and `hasAnyCheckedItem`
    /// in a single linear pass over all files.
    private static func computeBatchSummary(
        files: [MKVFile],
        detectTagsAndCuesheets: Bool
    ) -> BatchSummary {
        guard !files.isEmpty else { return BatchSummary() }

        struct TrackSlot: Hashable {
            let type: MKVTrackType
            let index: Int
        }

        var trackTotals: [TrackSlot: Int] = [:]
        var trackSelected: [TrackSlot: Int] = [:]
        var maxTrackIndex: [MKVTrackType: Int] = [:]
        var languageFlagTotals: [BatchLanguageFlagKey: Int] = [:]
        var languageFlagSelected: [BatchLanguageFlagKey: Int] = [:]
        var codecTotals: [BatchCodecKey: Int] = [:]
        var codecSelected: [BatchCodecKey: Int] = [:]

        var chaptersTotal = 0
        var chaptersSelected = 0
        var cuesheetTotal = 0
        var cuesheetSelected = 0
        var tagsTotal = 0
        var tagsSelected = 0
        var attachmentsTotal = 0
        var attachmentsSelected = 0
        var anyTrackChecked = false

        for file in files {
            var seenSlotsInFile: Set<TrackSlot> = []
            for track in file.tracks {
                if track.isSelected {
                    anyTrackChecked = true
                }
                guard track.type == .video || track.type == .audio || track.type == .subtitles else {
                    continue
                }
                for key in BatchLanguageFlagKey.keys(matching: track) {
                    languageFlagTotals[key, default: 0] += 1
                    if track.isSelected {
                        languageFlagSelected[key, default: 0] += 1
                    }
                }
                if let codecKey = BatchCodecKey.key(matching: track) {
                    codecTotals[codecKey, default: 0] += 1
                    if track.isSelected {
                        codecSelected[codecKey, default: 0] += 1
                    }
                }
                let slot = TrackSlot(type: track.type, index: track.typeIndex)
                if seenSlotsInFile.insert(slot).inserted {
                    trackTotals[slot, default: 0] += 1
                    if track.isSelected {
                        trackSelected[slot, default: 0] += 1
                    }
                    if track.typeIndex > (maxTrackIndex[track.type] ?? 0) {
                        maxTrackIndex[track.type] = track.typeIndex
                    }
                }
            }

            if file.hasChapters {
                chaptersTotal += 1
                if file.extractChapters { chaptersSelected += 1 }
            }

            if detectTagsAndCuesheets && file.hasCuesheet {
                cuesheetTotal += 1
                if file.extractCuesheet { cuesheetSelected += 1 }
            }

            if file.hasTags {
                tagsTotal += 1
                if file.extractTags { tagsSelected += 1 }
            }

            if file.hasAttachments {
                for attachment in file.attachments {
                    attachmentsTotal += 1
                    if attachment.isSelected { attachmentsSelected += 1 }
                }
            }
        }

        func triState(selected: Int, total: Int) -> TriStateSelection {
            if total == 0 || selected == 0 { return .off }
            if selected == total { return .on }
            return .mixed
        }

        var items: [BatchExtractItem] = []
        let trackOrder: [MKVTrackType] = [.video, .audio, .subtitles]
        for trackType in trackOrder {
            if let maxCount = maxTrackIndex[trackType], maxCount > 0 {
                for index in 1...maxCount {
                    let slot = TrackSlot(type: trackType, index: index)
                    let total = trackTotals[slot] ?? 0
                    let selected = trackSelected[slot] ?? 0
                    items.append(BatchExtractItem(
                        key: .track(type: trackType, index: index),
                        selectionState: triState(selected: selected, total: total)
                    ))
                }
            }
        }

        if chaptersTotal > 0 {
            items.append(BatchExtractItem(
                key: .chapters,
                selectionState: triState(selected: chaptersSelected, total: chaptersTotal)
            ))
        }

        if detectTagsAndCuesheets && cuesheetTotal > 0 {
            items.append(BatchExtractItem(
                key: .cuesheet,
                selectionState: triState(selected: cuesheetSelected, total: cuesheetTotal)
            ))
        }

        if tagsTotal > 0 {
            items.append(BatchExtractItem(
                key: .tags,
                selectionState: triState(selected: tagsSelected, total: tagsTotal)
            ))
        }

        if attachmentsTotal > 0 {
            items.append(BatchExtractItem(
                key: .attachments,
                selectionState: triState(selected: attachmentsSelected, total: attachmentsTotal)
            ))
        }

        // Language rows per type, sorted by code; `und` only when it is the type's sole language.
        var languageFlagItems: [BatchLanguageFlagItem] = []
        for trackType in [MKVTrackType.audio, .subtitles] {
            var codes: [String] = []
            for key in languageFlagTotals.keys {
                if case .language(let type, let code) = key, type == trackType {
                    codes.append(code)
                }
            }
            if codes.contains(where: { $0 != "und" }) {
                codes.removeAll { $0 == "und" }
            }
            for code in codes.sorted() {
                let key = BatchLanguageFlagKey.language(type: trackType, code: code)
                languageFlagItems.append(BatchLanguageFlagItem(
                    key: key,
                    selectionState: triState(selected: languageFlagSelected[key] ?? 0, total: languageFlagTotals[key] ?? 0)
                ))
            }
        }
        let flagOrder: [BatchLanguageFlagKey] = [
            .defaultAudio,
            .defaultSubtitles,
            .forcedSubtitles,
            .hearingImpaired(type: .audio),
            .hearingImpaired(type: .subtitles),
            .hearingImpaired(type: .video),
            .commentary(type: .audio),
            .commentary(type: .subtitles),
            .commentary(type: .video),
            .original(type: .audio),
            .original(type: .subtitles),
            .original(type: .video)
        ]
        for key in flagOrder {
            if let total = languageFlagTotals[key], total > 0 {
                languageFlagItems.append(BatchLanguageFlagItem(
                    key: key,
                    selectionState: triState(selected: languageFlagSelected[key] ?? 0, total: total)
                ))
            }
        }

        var codecItems: [BatchCodecItem] = []
        for trackType in trackOrder {
            let labels = codecTotals.keys
                .filter { $0.type == trackType }
                .map(\.codecLabel)
                .sorted { lhs, rhs in
                    let order = lhs.localizedStandardCompare(rhs)
                    return order == .orderedSame ? lhs < rhs : order == .orderedAscending
                }
            for label in labels {
                let key = BatchCodecKey(type: trackType, codecLabel: label)
                if let total = codecTotals[key], total > 0 {
                    codecItems.append(BatchCodecItem(
                        key: key,
                        selectionState: triState(selected: codecSelected[key] ?? 0, total: total)
                    ))
                }
            }
        }

        let hasAny = anyTrackChecked
            || chaptersSelected > 0
            || (detectTagsAndCuesheets && cuesheetSelected > 0)
            || tagsSelected > 0
            || attachmentsSelected > 0

        return BatchSummary(
            items: items,
            languageFlagItems: languageFlagItems,
            codecItems: codecItems,
            hasAnyChecked: hasAny
        )
    }

    // MARK: - Demo Snapshot Mode

    /// Marks this model as the `--demo-mode` fixture: tool discovery, MKVToolNix version checks, and
    /// installer actions become no-ops, so the seeded `toolDiscovery` stays fixed and nothing reaches the network.
    public func enterDemoSnapshotMode() {
        isDemoSnapshotMode = true
    }

    // MARK: - Task Tracking & Persistence Helpers

    @discardableResult
    private func trackTask(_ operation: @escaping @MainActor (AppViewModel) async -> Void) -> Task<Void, Never> {
        let taskID = UUID()
        let task = Task { [weak self] in
            guard let model = self else { return }
            defer { model.activeAuxiliaryTasks.removeValue(forKey: taskID) }
            await operation(model)
        }
        activeAuxiliaryTasks[taskID] = task
        return task
    }

    private func updateInspectingState() {
        let inspecting = activeScanCount > 0 || pendingInspectionCount > 0
        if isInspectingFiles != inspecting {
            isInspectingFiles = inspecting
        }
    }

    private func syncMenuState() {
        menuState.update(
            hasFiles: !files.isEmpty,
            canBeginExtraction: canBeginExtraction,
            isExtracting: isExtracting,
            isShowingLog: isShowingLogSheet
        )
    }

    /// Writes every v1.0.0 and v1.1.0 preference through `ExtractionPreferences.persist(to:)`.
    private func persistPreferences() {
        preferences.persist(to: userDefaults)
    }

    /// Bounces the Dock icon once when the app is in the background. `NSApp` is `nil` in headless
    /// test runners that never create `NSApplication.shared`, so this is a no-op there.
    private static func requestDockAttentionIfInactive() {
        let application: NSApplication? = NSApp
        guard let application, !application.isActive else { return }
        application.requestUserAttention(.informationalRequest)
    }
}

// MARK: - Bounded Extraction Progress & Log Coalescer

    /// Coalesces rapid `mkvextract --gui-mode` output lines (~50 ms batches) to prevent
    /// MainActor Task flooding and guards against out-of-order progress ticks across concurrent workers.
private final class ExtractionMessageCoalescer: Sendable {
    private static let maxBufferedLogsPerFlush = 250

    private let runID: UUID
    private let fileID: UUID
    private let fileName: String
    private let state = OSAllocatedUnfairLock(initialState: BufferState())

    private struct BufferState: Sendable {
        var latestProgress: Int?
        var pendingLogs: [(LogLevel, String)] = []
        var droppedLogs: Int = 0
        var flushScheduled = false
        var finished = false
    }

    init(runID: UUID, fileID: UUID, fileName: String) {
        self.runID = runID
        self.fileID = fileID
        self.fileName = fileName
    }

    func enqueue(_ message: MKVExtractGUIMessage, target model: AppViewModel?) {
        let shouldSchedule: Bool = state.withLock { s in
            guard !s.finished else { return false }
            switch message {
            case .progress(let pct):
                s.latestProgress = pct
            case .warning(let text):
                appendLocked(&s, level: .warning, text: "[\(fileName)] \(text)")
            case .error(let text):
                appendLocked(&s, level: .error, text: "[\(fileName)] \(text)")
            case .info(let text):
                appendLocked(&s, level: .info, text: text)
            }

            if s.flushScheduled {
                return false
            }
            s.flushScheduled = true
            return true
        }

        if shouldSchedule {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(50)) { @Sendable [weak self, weak model] in
                guard let self else { return }
                Task { @MainActor in
                    guard let model else { return }
                    self.flushBatch(to: model, markFinished: false)
                }
            }
        }
    }

    @MainActor
    func flushNow(to model: AppViewModel) {
        flushBatch(to: model, markFinished: true)
    }

    @MainActor
    private func flushBatch(to model: AppViewModel, markFinished: Bool) {
        let batch: (progress: Int?, logs: [(LogLevel, String)]) = state.withLock { s in
            let progress = s.latestProgress
            var logs = s.pendingLogs
            if s.droppedLogs > 0 {
                logs.append((.info, "[\(fileName)] (+ \(s.droppedLogs) high-rate output line(s) omitted)"))
            }
            s.latestProgress = nil
            s.pendingLogs.removeAll(keepingCapacity: !markFinished)
            s.droppedLogs = 0
            s.flushScheduled = false
            if markFinished {
                s.finished = true
            }
            return (progress, logs)
        }

        guard model.activeExtractionRunID == runID else { return }

        if let pct = batch.progress, model.isExtracting {
            model.updateWorkerProgress(fileID: fileID, fraction: Double(pct) / 100.0)
        }
        if !batch.logs.isEmpty {
            model.appendLogs(batch.logs)
        }
    }

    private func appendLocked(_ s: inout BufferState, level: LogLevel, text: String) {
        if s.pendingLogs.count < Self.maxBufferedLogsPerFlush {
            s.pendingLogs.append((level, text))
        } else {
            s.droppedLogs += 1
        }
    }
}
