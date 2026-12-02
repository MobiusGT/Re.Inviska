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

    // MARK: - Persistent Keys

    private enum DefaultsKey {
        static let autoExpandFiles = "preferences.autoExpandFiles"
        static let rememberOutputDirectory = "preferences.rememberOutputDirectory"
        static let detectTagsAndCuesheets = "preferences.detectTagsAndCuesheets"
        static let chapterFormat = "preferences.chapterFormat"
        static let extractAttachmentsToFontsFolder = "preferences.extractAttachmentsToFontsFolder"
        static let existingFileBehavior = "preferences.existingFileBehavior"
        static let languageCodeFormat = "preferences.languageCodeFormat"
        static let includeTrackNameInFilenames = "preferences.includeTrackNameInFilenames"
        static let outputDirectoryPath = "state.outputDirectoryPath"
        static let customToolsDirectoryPath = "tools.customDirectoryPath"
    }

    // MARK: - Observable State

    public var files: [MKVFile] = [] {
        didSet {
            handleFilesDidChange(oldCount: oldValue.count)
        }
    }

    public private(set) var batchExtractItems: [BatchExtractItem] = []
    public private(set) var hasAnyCheckedItem: Bool = false
    public private(set) var visibleFilesListRows: [FilesListRow] = []

    public var selectedFileIDs: Set<UUID> = []
    @ObservationIgnored private var lastSelectedFileID: UUID?

    public var outputDirectoryPath: String = "" {
        didSet {
            if preferences.rememberOutputDirectory {
                userDefaults.set(outputDirectoryPath, forKey: DefaultsKey.outputDirectoryPath)
            }
        }
    }

    public var extractTimecodes: Bool = false
    public var extractCues: Bool = false

    public var preferences: ExtractionPreferences {
        didSet {
            persistPreferences()
            if !preferences.rememberOutputDirectory {
                userDefaults.removeObject(forKey: DefaultsKey.outputDirectoryPath)
            } else {
                userDefaults.set(outputDirectoryPath, forKey: DefaultsKey.outputDirectoryPath)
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
                userDefaults.removeObject(forKey: DefaultsKey.customToolsDirectoryPath)
            } else {
                userDefaults.set(customToolsDirectoryPath, forKey: DefaultsKey.customToolsDirectoryPath)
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

    // UI presentation state
    public var selectedSettingsTab: SettingsTab = .commandLineTools
    public var jsonInspectorFile: MKVFile?
    public var isShowingLogSheet: Bool = false {
        didSet { syncMenuState() }
    }
    public var alertErrorMessage: String?

    @ObservationIgnored public let menuState: MenuState
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let inspector: MKVMergeInspector
    @ObservationIgnored private let extractor: MKVExtractRunner
    @ObservationIgnored private let discoveryService: ToolDiscoveryService
    @ObservationIgnored private let installerService: MKVToolNixInstallerService
    @ObservationIgnored private var activeExtractionTask: Task<Void, Never>?
    @ObservationIgnored private var activeInstallTask: Task<Void, Never>?
    @ObservationIgnored private var activeAuxiliaryTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var activeScanCount: Int = 0
    @ObservationIgnored private var isUpdatingExpansionOnly: Bool = false
    @ObservationIgnored internal var filesMutationCount: Int = 0
    @ObservationIgnored private var queuedOpenURLs: [URL] = []
    @ObservationIgnored private var didFinishInitialToolCheck: Bool = false

    // MARK: - Init

    public init(
        userDefaults: UserDefaults = .standard,
        menuState: MenuState = MenuState(),
        inspector: MKVMergeInspector = MKVMergeInspector(),
        extractor: MKVExtractRunner = MKVExtractRunner(),
        discoveryService: ToolDiscoveryService = ToolDiscoveryService(),
        installerService: MKVToolNixInstallerService = MKVToolNixInstallerService()
    ) {
        self.userDefaults = userDefaults
        self.menuState = menuState
        self.inspector = inspector
        self.extractor = extractor
        self.discoveryService = discoveryService
        self.installerService = installerService

        let loadedPrefs = Self.loadPreferences(from: userDefaults)
        self.preferences = loadedPrefs
        self.customToolsDirectoryPath = userDefaults.string(forKey: DefaultsKey.customToolsDirectoryPath) ?? ""
        if loadedPrefs.rememberOutputDirectory {
            self.outputDirectoryPath = userDefaults.string(forKey: DefaultsKey.outputDirectoryPath) ?? ""
        } else {
            self.outputDirectoryPath = ""
        }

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
        await refreshToolStatus(checkLatestOnline: true)
        didFinishInitialToolCheck = true

        if !queuedOpenURLs.isEmpty {
            let urls = queuedOpenURLs
            queuedOpenURLs.removeAll()
            await addURLs(urls)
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

    public func installOrUpdateOfficialTools() {
        guard !installerProgress.isActive, !isInstallingViaHomebrew else { return }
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
        guard !installerProgress.isActive, !isInstallingViaHomebrew else { return }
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
        let trimmedOutputDir = outputDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let customOutputURL: URL? = trimmedOutputDir.isEmpty
            ? nil
            : URL(fileURLWithPath: (trimmedOutputDir as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL

        return files.compactMap { file in
            guard file.hasAnySelection(detectTagsAndCuesheets: preferences.detectTagsAndCuesheets) else {
                return nil
            }
            let outputDir = customOutputURL ?? file.sourceDirectory
            return ExtractionPlan(
                sourceURL: file.url,
                outputDirectory: outputDir,
                selectedTracks: file.selectedTracks,
                extractTimecodes: extractTimecodes,
                extractCues: extractCues,
                extractChapters: file.hasChapters && file.extractChapters,
                extractTags: file.hasTags && file.extractTags,
                extractCuesheet: preferences.detectTagsAndCuesheets && file.hasCuesheet && file.extractCuesheet,
                selectedAttachments: file.selectedAttachments,
                preferences: preferences
            )
        }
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

        appendLog(.info, "Starting batch extraction for \(plans.count) file(s)…")

        activeExtractionTask = Task { [weak self] in
            guard let model = self else { return }
            var warningFileCount = 0
            var failedFileCount = 0
            var wasCancelled = false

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
                    let cmdPreview = MKVExtractRunner.displayCommandString(
                        mkvextractURL: mkvextractURL,
                        arguments: resolved.arguments
                    )
                    model.appendLog(.command, cmdPreview)
                } else {
                    model.appendLog(.info, "All selected outputs already exist for \(sourceName); skipping.")
                }

                let coalescer = ExtractionMessageCoalescer(
                    expectedFileIndex: fileIndex,
                    fileName: sourceName
                )

                do {
                    let outcome = try await model.extractor.extract(
                        plan: plan,
                        resolved: resolved,
                        mkvextractURL: mkvextractURL
                    ) { [weak model] message in
                        coalescer.enqueue(message, target: model)
                    }

                    coalescer.flushNow(to: model)

                    switch outcome {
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

    /// Computes `batchExtractItems` and `hasAnyCheckedItem` in a single linear pass over all files.
    private static func computeBatchSummary(
        files: [MKVFile],
        detectTagsAndCuesheets: Bool
    ) -> (items: [BatchExtractItem], hasAnyChecked: Bool) {
        guard !files.isEmpty else { return ([], false) }

        struct TrackSlot: Hashable {
            let type: MKVTrackType
            let index: Int
        }

        var trackTotals: [TrackSlot: Int] = [:]
        var trackSelected: [TrackSlot: Int] = [:]
        var maxTrackIndex: [MKVTrackType: Int] = [:]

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

        let hasAny = anyTrackChecked
            || chaptersSelected > 0
            || (detectTagsAndCuesheets && cuesheetSelected > 0)
            || tagsSelected > 0
            || attachmentsSelected > 0

        return (items, hasAny)
    }

    // MARK: - Task Tracking & Persistence Helpers

    private func trackTask(_ operation: @escaping @MainActor (AppViewModel) async -> Void) {
        let taskID = UUID()
        let task = Task { [weak self] in
            guard let model = self else { return }
            defer { model.activeAuxiliaryTasks.removeValue(forKey: taskID) }
            await operation(model)
        }
        activeAuxiliaryTasks[taskID] = task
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

    private func persistPreferences() {
        userDefaults.set(preferences.autoExpandFiles, forKey: DefaultsKey.autoExpandFiles)
        userDefaults.set(preferences.rememberOutputDirectory, forKey: DefaultsKey.rememberOutputDirectory)
        userDefaults.set(preferences.detectTagsAndCuesheets, forKey: DefaultsKey.detectTagsAndCuesheets)
        userDefaults.set(preferences.chapterFormat.rawValue, forKey: DefaultsKey.chapterFormat)
        userDefaults.set(preferences.extractAttachmentsToFontsFolder, forKey: DefaultsKey.extractAttachmentsToFontsFolder)
        userDefaults.set(preferences.existingFileBehavior.rawValue, forKey: DefaultsKey.existingFileBehavior)
        userDefaults.set(preferences.languageCodeFormat.rawValue, forKey: DefaultsKey.languageCodeFormat)
        userDefaults.set(preferences.includeTrackNameInFilenames, forKey: DefaultsKey.includeTrackNameInFilenames)
    }

    private static func loadPreferences(from defaults: UserDefaults) -> ExtractionPreferences {
        let autoExpand = defaults.object(forKey: DefaultsKey.autoExpandFiles) as? Bool ?? true
        let rememberOutput = defaults.object(forKey: DefaultsKey.rememberOutputDirectory) as? Bool ?? true
        let detectTags = defaults.object(forKey: DefaultsKey.detectTagsAndCuesheets) as? Bool ?? false
        let chapterRaw = defaults.string(forKey: DefaultsKey.chapterFormat) ?? ChapterFormat.xml.rawValue
        let chapterFormat = ChapterFormat(rawValue: chapterRaw) ?? .xml
        let toFonts = defaults.object(forKey: DefaultsKey.extractAttachmentsToFontsFolder) as? Bool ?? true
        let existingRaw = defaults.string(forKey: DefaultsKey.existingFileBehavior) ?? ExistingFileBehavior.autoRename.rawValue
        let existingBehavior = ExistingFileBehavior(rawValue: existingRaw) ?? .autoRename
        let langRaw = defaults.string(forKey: DefaultsKey.languageCodeFormat) ?? LanguageCodeFormat.iso639_2.rawValue
        let langFormat = LanguageCodeFormat(rawValue: langRaw) ?? .iso639_2
        let includeTrackName = defaults.object(forKey: DefaultsKey.includeTrackNameInFilenames) as? Bool ?? false

        return ExtractionPreferences(
            autoExpandFiles: autoExpand,
            rememberOutputDirectory: rememberOutput,
            detectTagsAndCuesheets: detectTags,
            chapterFormat: chapterFormat,
            extractAttachmentsToFontsFolder: toFonts,
            existingFileBehavior: existingBehavior,
            languageCodeFormat: langFormat,
            includeTrackNameInFilenames: includeTrackName
        )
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
