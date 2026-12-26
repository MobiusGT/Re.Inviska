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
        }
    }

    public var extractTimecodes: Bool = false
    public var extractCues: Bool = false

    public var preferences: ExtractionPreferences {
        didSet {
            persistPreferences()
            if !preferences.rememberOutputDirectory {
                userDefaults.removeObject(forKey: UserDefaultsKey.outputDirectoryPath)
            } else {
                userDefaults.set(outputDirectoryPath, forKey: UserDefaultsKey.outputDirectoryPath)
            }
            if oldValue.detectTagsAndCuesheets != preferences.detectTagsAndCuesheets {
                rebuildDerivedState(recomputeBatch: true)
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
    @ObservationIgnored private let inspector: MKVMergeInspector
    @ObservationIgnored private let extractor: MKVExtractRunner
    @ObservationIgnored private let discoveryService: ToolDiscoveryService
    @ObservationIgnored private let installerService: MKVToolNixInstallerService
    @ObservationIgnored private let appUpdateService: AppUpdateService
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var activeExtractionTask: Task<Void, Never>?
    @ObservationIgnored private var activeInstallTask: Task<Void, Never>?
    @ObservationIgnored private var activeAuxiliaryTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var activeScanCount: Int = 0
    @ObservationIgnored private var isUpdatingExpansionOnly: Bool = false
    @ObservationIgnored internal var filesMutationCount: Int = 0
    @ObservationIgnored private var queuedOpenURLs: [URL] = []
    @ObservationIgnored private var didFinishInitialToolCheck: Bool = false
    /// `true` for the deterministic `--demo-mode` fixture (`DemoSnapshotData`); see `enterDemoSnapshotMode()`.
    @ObservationIgnored public private(set) var isDemoSnapshotMode: Bool = false

    // MARK: - Init

    public init(
        userDefaults: UserDefaults = .standard,
        menuState: MenuState = MenuState(),
        inspector: MKVMergeInspector = MKVMergeInspector(),
        extractor: MKVExtractRunner = MKVExtractRunner(),
        discoveryService: ToolDiscoveryService = ToolDiscoveryService(),
        installerService: MKVToolNixInstallerService = MKVToolNixInstallerService(),
        appUpdateService: AppUpdateService = AppUpdateService(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.userDefaults = userDefaults
        self.menuState = menuState
        self.inspector = inspector
        self.extractor = extractor
        self.discoveryService = discoveryService
        self.installerService = installerService
        self.appUpdateService = appUpdateService
        self.now = now

        let loadedPrefs = ExtractionPreferences.load(from: userDefaults)
        self.preferences = loadedPrefs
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

    // MARK: - Shutdown Cleanup

    /// Cancels all in-flight tasks, terminates active child processes, and detaches any mounted installer DMGs.
    /// Invoked from `NSApplicationDelegate.applicationWillTerminate(_:)`.
    public func shutdownForTermination() {
        activeExtractionTask?.cancel()
        activeExtractionTask = nil

        activeInstallTask?.cancel()
        activeInstallTask = nil

        for (_, task) in activeAuxiliaryTasks {
            task.cancel()
        }
        activeAuxiliaryTasks.removeAll()

        ProcessRunner.terminateAllActiveProcesses()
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
        !isExtracting && isToolsReady && hasAnyCheckedItem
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

    public var overallBatchProgress: Double {
        guard totalFilesInBatch > 0 else { return 0 }
        switch batchRunState {
        case .completed, .completedWithWarnings:
            return 1.0
        default:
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
        guard !Task.isCancelled else { return }
        didFinishInitialToolCheck = true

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
        files = []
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
        guard canBeginExtraction, let mkvextractURL = toolDiscovery.mkvextractURL else { return }

        let plans = buildExtractionPlans()
        guard !plans.isEmpty else { return }

        batchRunState = .running
        hasCompletedExtraction = false
        isShowingProgressSheet = true
        totalFilesInBatch = plans.count
        currentFileIndex = 0
        currentFileProgress = 0
        currentFileName = plans.first?.sourceURL.lastPathComponent ?? ""
        lastOutputDirectories = Array(Set(plans.map(\.outputDirectory)))
        lastExecutedCommand = nil
        lastBatchPostProcessingSummary = ExtractionPostProcessingSummary()
        missingFontsByFileName = [:]

        let batchFontDeduplicator: FontDeduplicator? = preferences.deduplicateBatchFonts
            ? FontDeduplicator()
            : nil

        appendLog(.info, "Starting batch extraction for \(plans.count) file(s)…")

        activeExtractionTask = Task { [weak self] in
            guard let model = self else { return }
            var warningFileCount = 0
            var failedFileCount = 0
            var wasCancelled = false
            var totalDeduplicatedFonts = 0
            var totalConvertedOutputs = 0
            var missingFontsByKey: [String: String] = [:]
            var perFileMissingFonts: [String: [String]] = [:]

            for (index, plan) in plans.enumerated() {
                if Task.isCancelled {
                    wasCancelled = true
                    break
                }

                let fileIndex = index + 1
                let sourceName = plan.sourceURL.lastPathComponent
                model.currentFileIndex = fileIndex
                model.currentFileName = sourceName
                model.currentFileProgress = 0

                // Resolve once off MainActor to prevent main-thread stat() I/O and double-resolve TOCTOU.
                let resolved = await Task.detached(priority: .userInitiated) {
                    MKVExtractRunner.resolvePlan(plan)
                }.value

                if Task.isCancelled {
                    wasCancelled = true
                    break
                }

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
                    expectedFileIndex: fileIndex,
                    fileName: sourceName
                )

                do {
                    let fileResult = try await model.extractor.extractDetailed(
                        plan: plan,
                        resolved: resolved,
                        mkvextractURL: mkvextractURL,
                        fontDeduplicator: batchFontDeduplicator
                    ) { [weak model] message in
                        coalescer.enqueue(message, target: model)
                    }

                    coalescer.flushNow(to: model)

                    totalDeduplicatedFonts += fileResult.deduplicatedFontsCount
                    totalConvertedOutputs += fileResult.convertedOutputsCount
                    if !fileResult.missingFonts.isEmpty {
                        perFileMissingFonts[sourceName] = fileResult.missingFonts
                        for font in fileResult.missingFonts {
                            let key = ASSFontAnalyzer.normalizeFontKey(font)
                            if !key.isEmpty, missingFontsByKey[key] == nil {
                                missingFontsByKey[key] = font
                            }
                        }
                    }

                    switch fileResult.outcome {
                    case .succeeded:
                        model.currentFileProgress = 1.0
                        model.appendLog(.info, "Finished \(sourceName) successfully.")
                    case .succeededWithWarnings(let warnings):
                        model.currentFileProgress = 1.0
                        warningFileCount += 1
                        model.appendLog(
                            .warning,
                            "Finished \(sourceName) with \(max(warnings.count, 1)) warning(s)."
                        )
                    case .failed(let exitCode, let errors):
                        failedFileCount += 1
                        let detail = errors.isEmpty ? "exit code \(exitCode)" : errors.joined(separator: "; ")
                        model.appendLog(.error, "Failed \(sourceName): \(detail)")
                    case .cancelled:
                        wasCancelled = true
                        model.appendLog(.warning, "Cancelled while processing \(sourceName).")
                    }
                } catch {
                    coalescer.flushNow(to: model)
                    if Task.isCancelled {
                        wasCancelled = true
                        model.appendLog(.warning, "Cancelled extraction.")
                    } else {
                        failedFileCount += 1
                        model.appendLog(.error, "Error extracting \(sourceName): \(error.localizedDescription)")
                    }
                }

                if wasCancelled { break }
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
            if !wasCancelled {
                Self.requestDockAttentionIfInactive()
            }
            model.activeExtractionTask = nil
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
        }
        if !selectedFileIDs.isEmpty && files.count != oldCount {
            let validIDs = Set(files.map(\.id))
            let pruned = selectedFileIDs.intersection(validIDs)
            if pruned != selectedFileIDs {
                selectedFileIDs = pruned
            }
        }
        rebuildDerivedState(recomputeBatch: !isUpdatingExpansionOnly)
        if !isUpdatingExpansionOnly {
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
    }

    private static func buildVisibleRows(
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
/// MainActor Task flooding and guards against out-of-order progress ticks across file boundaries.
private final class ExtractionMessageCoalescer: Sendable {
    private static let maxBufferedLogsPerFlush = 250

    private let expectedFileIndex: Int
    private let fileName: String
    private let state = OSAllocatedUnfairLock(initialState: BufferState())

    private struct BufferState: Sendable {
        var latestProgress: Int?
        var pendingLogs: [(LogLevel, String)] = []
        var droppedLogs: Int = 0
        var flushScheduled = false
        var finished = false
    }

    init(expectedFileIndex: Int, fileName: String) {
        self.expectedFileIndex = expectedFileIndex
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
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self, weak model] in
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

        guard model.currentFileIndex == expectedFileIndex else { return }

        if let pct = batch.progress, model.isExtracting {
            model.currentFileProgress = Double(pct) / 100.0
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
