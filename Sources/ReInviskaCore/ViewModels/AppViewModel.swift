import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
public final class AppViewModel {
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
            let validIDs = Set(files.map(\.id))
            selectedFileIDs.formIntersection(validIDs)
            syncMenuState()
        }
    }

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

    public var hasAnyCheckedItem: Bool {
        files.contains { $0.hasAnySelection(detectTagsAndCuesheets: preferences.detectTagsAndCuesheets) }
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

    public var batchExtractItems: [BatchExtractItem] {
        guard !files.isEmpty else { return [] }

        var items: [BatchExtractItem] = []

        let trackOrder: [MKVTrackType] = [.video, .audio, .subtitles]
        for trackType in trackOrder {
            let maxCount = files.map { file in
                file.tracks.count { $0.type == trackType }
            }.max() ?? 0

            if maxCount > 0 {
                for index in 1...maxCount {
                    let key = BatchExtractKey.track(type: trackType, index: index)
                    items.append(BatchExtractItem(key: key, selectionState: selectionState(for: key)))
                }
            }
        }

        if files.contains(where: \.hasChapters) {
            items.append(BatchExtractItem(key: .chapters, selectionState: selectionState(for: .chapters)))
        }

        if preferences.detectTagsAndCuesheets && files.contains(where: \.hasCuesheet) {
            items.append(BatchExtractItem(key: .cuesheet, selectionState: selectionState(for: .cuesheet)))
        }

        if files.contains(where: \.hasTags) {
            items.append(BatchExtractItem(key: .tags, selectionState: selectionState(for: .tags)))
        }

        if files.contains(where: \.hasAttachments) {
            items.append(BatchExtractItem(key: .attachments, selectionState: selectionState(for: .attachments)))
        }

        return items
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
        Task {
            await addURLs(urls)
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
            do {
                let version = try await model.installerService.installOrUpdateOfficial { [weak model] progress in
                    Task { @MainActor in
                        model?.installerProgress = progress
                    }
                }
                model.appendLog(.info, "Installed official MKVToolNix v\(version) into Application Support.")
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
                    model.appendLog(.error, "Official MKVToolNix install failed: \(error.localizedDescription)")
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
            defer { model.isInstallingViaHomebrew = false }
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
                model.installerProgress = InstallerProgress(stage: .failed(error.localizedDescription))
                model.appendLog(.error, "Homebrew MKVToolNix install failed: \(error.localizedDescription)")
            }
        }
    }

    public func setCustomToolsDirectory(_ url: URL) {
        customToolsDirectoryPath = url.path
        Task {
            await refreshToolStatus(checkLatestOnline: false)
        }
    }

    public func resetCustomToolsDirectory() {
        customToolsDirectoryPath = ""
        Task {
            await refreshToolStatus(checkLatestOnline: false)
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
            Task { await addURLs(urls) }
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
            Task { await addURLs(urls) }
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

    public static func canonicalPath(for url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    public func addURLs(_ inputURLs: [URL]) async {
        let discovered = Self.collectSupportedFiles(from: inputURLs)
        guard !discovered.isEmpty else { return }

        let existingPaths = Set(files.map { Self.canonicalPath(for: $0.url) })
        let newURLs = discovered.filter { !existingPaths.contains(Self.canonicalPath(for: $0)) }
        guard !newURLs.isEmpty else { return }

        guard let mkvmergeURL = toolDiscovery.mkvmergeURL else {
            alertErrorMessage = "MKVToolNix tools (mkvmerge) are not installed. Open Settings → Command-Line Tools to install them with 1 click."
            appendLog(.warning, "Skipped \(newURLs.count) file(s) because mkvmerge is not installed.")
            return
        }

        isInspectingFiles = true
        pendingInspectionCount += newURLs.count
        defer {
            pendingInspectionCount = max(0, pendingInspectionCount - newURLs.count)
            if pendingInspectionCount == 0 {
                isInspectingFiles = false
            }
        }

        appendLog(.command, "Inspecting \(newURLs.count) file(s) with \(mkvmergeURL.path) -J (max 4 concurrent)")

        let outcomes = await inspector.inspectFiles(
            newURLs,
            mkvmergeURL: mkvmergeURL,
            mkvextractURL: toolDiscovery.mkvextractURL,
            preferences: preferences,
            maxConcurrent: 4
        )

        var addedFiles: [MKVFile] = []
        var failureMessages: [String] = []

        for outcome in outcomes {
            switch outcome.result {
            case .success(let mkvFile):
                addedFiles.append(mkvFile)
                appendLog(
                    .info,
                    "Loaded \(mkvFile.fileName): \(mkvFile.tracks.count) track(s), \(mkvFile.chaptersCount) chapter(s), \(mkvFile.attachments.count) attachment(s)"
                )
            case .failure(let error):
                failureMessages.append(error.localizedDescription)
                appendLog(.error, error.localizedDescription)
            }
        }

        if !addedFiles.isEmpty {
            var currentPaths = Set(files.map { Self.canonicalPath(for: $0.url) })
            let uniqueAdded = addedFiles.filter { currentPaths.insert(Self.canonicalPath(for: $0.url)).inserted }
            files.append(contentsOf: uniqueAdded)
            sortFilesLocaleAware()
        }

        if !failureMessages.isEmpty {
            alertErrorMessage = failureMessages.prefix(3).joined(separator: "\n")
        }
    }

    public static func collectSupportedFiles(from inputURLs: [URL]) -> [URL] {
        let fm = FileManager.default
        var results: [URL] = []
        var seen: Set<String> = []

        func appendIfSupported(_ fileURL: URL) {
            let ext = fileURL.pathExtension.lowercased()
            guard AppConstants.supportedExtensions.contains(ext) else { return }
            let standardized = fileURL.standardizedFileURL
            let canonical = canonicalPath(for: standardized)
            if seen.insert(canonical).inserted {
                results.append(standardized)
            }
        }

        for url in inputURLs {
            let standardized = url.standardizedFileURL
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
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    public func sortFilesLocaleAware() {
        files.sort { lhs, rhs in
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

        Task {
            for candidate in candidates {
                let found = await inspector.probeCuesheet(at: candidate.url, mkvextractURL: mkvextractURL)
                if found, let idx = files.firstIndex(where: { $0.id == candidate.id }) {
                    files[idx].hasCuesheet = true
                }
            }
        }
    }

    // MARK: - List & Selection Mutations

    public func removeFile(id: UUID) {
        guard !isExtracting else { return }
        selectedFileIDs.remove(id)
        files.removeAll { $0.id == id }
    }

    public func removeSelectedFiles() {
        guard !isExtracting, !selectedFileIDs.isEmpty else { return }
        let idsToRemove = selectedFileIDs
        selectedFileIDs.removeAll()
        lastSelectedFileID = nil
        files.removeAll { idsToRemove.contains($0.id) }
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
        files.removeAll()
    }

    public func expandAll() {
        for idx in files.indices {
            files[idx].isExpanded = true
            if files[idx].hasAttachments {
                files[idx].isAttachmentsExpanded = true
            }
        }
    }

    public func collapseAll() {
        for idx in files.indices {
            files[idx].isExpanded = false
            files[idx].isAttachmentsExpanded = false
        }
    }

    public func toggleFileExpanded(id: UUID) {
        guard let idx = files.firstIndex(where: { $0.id == id }) else { return }
        files[idx].isExpanded.toggle()
    }

    public func toggleAttachmentsExpanded(id: UUID) {
        guard let idx = files.firstIndex(where: { $0.id == id }) else { return }
        files[idx].isAttachmentsExpanded.toggle()
    }

    public func setTrackSelected(fileID: UUID, trackID: Int, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }),
              let tIdx = files[fIdx].tracks.firstIndex(where: { $0.id == trackID }) else { return }
        files[fIdx].tracks[tIdx].isSelected = isSelected
    }

    public func setChaptersSelected(fileID: UUID, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        files[fIdx].extractChapters = isSelected
    }

    public func setCuesheetSelected(fileID: UUID, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        files[fIdx].extractCuesheet = isSelected
    }

    public func setTagsSelected(fileID: UUID, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        files[fIdx].extractTags = isSelected
    }

    public func toggleAllAttachments(fileID: UUID) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }) else { return }
        let target = files[fIdx].attachmentsSelectionState != .on
        for aIdx in files[fIdx].attachments.indices {
            files[fIdx].attachments[aIdx].isSelected = target
        }
    }

    public func setAttachmentSelected(fileID: UUID, attachmentID: Int, isSelected: Bool) {
        guard let fIdx = files.firstIndex(where: { $0.id == fileID }),
              let aIdx = files[fIdx].attachments.firstIndex(where: { $0.id == attachmentID }) else { return }
        files[fIdx].attachments[aIdx].isSelected = isSelected
    }

    // MARK: - Batch Extract Live Sync

    public func selectionState(for key: BatchExtractKey) -> TriStateSelection {
        var total = 0
        var selected = 0

        switch key {
        case .track(let type, let index):
            for file in files {
                if let track = file.tracks.first(where: { $0.type == type && $0.typeIndex == index }) {
                    total += 1
                    if track.isSelected { selected += 1 }
                }
            }
        case .chapters:
            for file in files where file.hasChapters {
                total += 1
                if file.extractChapters { selected += 1 }
            }
        case .cuesheet:
            for file in files where preferences.detectTagsAndCuesheets && file.hasCuesheet {
                total += 1
                if file.extractCuesheet { selected += 1 }
            }
        case .tags:
            for file in files where file.hasTags {
                total += 1
                if file.extractTags { selected += 1 }
            }
        case .attachments:
            for file in files where file.hasAttachments {
                for attachment in file.attachments {
                    total += 1
                    if attachment.isSelected { selected += 1 }
                }
            }
        }

        if total == 0 || selected == 0 {
            return .off
        } else if selected == total {
            return .on
        } else {
            return .mixed
        }
    }

    public func toggleBatchItem(_ key: BatchExtractKey) {
        let targetState = selectionState(for: key) != .on

        switch key {
        case .track(let type, let index):
            for fIdx in files.indices {
                if let tIdx = files[fIdx].tracks.firstIndex(where: { $0.type == type && $0.typeIndex == index }) {
                    files[fIdx].tracks[tIdx].isSelected = targetState
                }
            }
        case .chapters:
            for fIdx in files.indices where files[fIdx].hasChapters {
                files[fIdx].extractChapters = targetState
            }
        case .cuesheet:
            for fIdx in files.indices where preferences.detectTagsAndCuesheets && files[fIdx].hasCuesheet {
                files[fIdx].extractCuesheet = targetState
            }
        case .tags:
            for fIdx in files.indices where files[fIdx].hasTags {
                files[fIdx].extractTags = targetState
            }
        case .attachments:
            for fIdx in files.indices where files[fIdx].hasAttachments {
                for aIdx in files[fIdx].attachments.indices {
                    files[fIdx].attachments[aIdx].isSelected = targetState
                }
            }
        }
    }

    // MARK: - Extraction Execution

    public func buildExtractionPlans() -> [ExtractionPlan] {
        let trimmedOutputDir = outputDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let customOutputURL: URL? = trimmedOutputDir.isEmpty
            ? nil
            : URL(fileURLWithPath: (trimmedOutputDir as NSString).expandingTildeInPath, isDirectory: true)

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

                model.currentFileIndex = index + 1
                model.currentFileName = plan.sourceURL.lastPathComponent
                model.currentFileProgress = 0

                let resolved = MKVExtractRunner.resolvePlan(plan)
                if resolved.hasWork {
                    let cmdPreview = MKVExtractRunner.displayCommandString(
                        mkvextractURL: mkvextractURL,
                        arguments: resolved.arguments
                    )
                    model.appendLog(.command, cmdPreview)
                } else {
                    model.appendLog(.info, "All selected outputs already exist for \(plan.sourceURL.lastPathComponent); skipping.")
                }

                do {
                    let outcome = try await model.extractor.extract(plan: plan, mkvextractURL: mkvextractURL) { [weak model] message in
                        Task { @MainActor in
                            guard let model else { return }
                            switch message {
                            case .progress(let pct):
                                model.currentFileProgress = Double(pct) / 100.0
                            case .warning(let text):
                                model.appendLog(.warning, "[\(plan.sourceURL.lastPathComponent)] \(text)")
                            case .error(let text):
                                model.appendLog(.error, "[\(plan.sourceURL.lastPathComponent)] \(text)")
                            case .info(let text):
                                model.appendLog(.info, text)
                            }
                        }
                    }

                    switch outcome {
                    case .succeeded:
                        model.currentFileProgress = 1.0
                        model.appendLog(.info, "Finished \(plan.sourceURL.lastPathComponent) successfully.")
                    case .succeededWithWarnings(let warnings):
                        model.currentFileProgress = 1.0
                        warningFileCount += 1
                        model.appendLog(
                            .warning,
                            "Finished \(plan.sourceURL.lastPathComponent) with \(max(warnings.count, 1)) warning(s)."
                        )
                    case .failed(let exitCode, let errors):
                        failedFileCount += 1
                        let detail = errors.isEmpty ? "exit code \(exitCode)" : errors.joined(separator: "; ")
                        model.appendLog(.error, "Failed \(plan.sourceURL.lastPathComponent): \(detail)")
                    case .cancelled:
                        wasCancelled = true
                        model.appendLog(.warning, "Cancelled while processing \(plan.sourceURL.lastPathComponent).")
                    }
                } catch {
                    if Task.isCancelled {
                        wasCancelled = true
                        model.appendLog(.warning, "Cancelled extraction.")
                    } else {
                        failedFileCount += 1
                        model.appendLog(.error, "Error extracting \(plan.sourceURL.lastPathComponent): \(error.localizedDescription)")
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
            } else {
                model.batchRunState = .completed
            }
            model.activeExtractionTask = nil
        }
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

    public func revealFileInFinder(_ file: MKVFile) {
        NSWorkspace.shared.activateFileViewerSelecting([file.url])
    }

    public func appendLog(_ level: LogLevel, _ message: String) {
        logs.append(LogEntry(level: level, message: message))
        if logs.count > 2000 {
            logs.removeFirst(logs.count - 2000)
        }
    }

    public func clearLogs() {
        logs.removeAll()
    }

    // MARK: - Persistence Helpers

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
        let toFonts = defaults.object(forKey: DefaultsKey.extractAttachmentsToFontsFolder) as? Bool ?? false
        let existingRaw = defaults.string(forKey: DefaultsKey.existingFileBehavior) ?? ExistingFileBehavior.overwrite.rawValue
        let existingBehavior = ExistingFileBehavior(rawValue: existingRaw) ?? .overwrite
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
