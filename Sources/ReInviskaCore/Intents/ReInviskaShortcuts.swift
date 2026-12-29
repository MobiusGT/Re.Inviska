import AppIntents
import Foundation

/// Outcome of resolving a preset name against `ExtractionPreferences.savedSelectionPresets`.
public enum ExtractPresetResolution: Equatable, Sendable {
    case matchedPreset(SelectionPreset)
    case fallbackAllSubtitles
    case presetNotFound(String)

    public var displayDescription: String {
        switch self {
        case .matchedPreset(let preset):
            "preset \"\(preset.name)\""
        case .fallbackAllSubtitles:
            "all subtitles"
        case .presetNotFound(let name):
            "unknown preset \"\(name)\""
        }
    }
}

/// Errors surfaced by `ExtractWithPresetIntent`.
public enum ExtractWithPresetIntentError: Error, LocalizedError, Equatable, Sendable {
    case presetNotFound(String)
    case toolsNotInstalled
    case noSupportedFiles
    case noMatchingTracks(presetDescription: String)
    case invalidOutputFolder

    public var errorDescription: String? {
        switch self {
        case .presetNotFound(let name):
            "Selection preset \"\(name)\" was not found in Re:Inviska preferences."
        case .toolsNotInstalled:
            "MKVToolNix tools (mkvmerge and mkvextract) are not installed. Open Re:Inviska Settings to install them."
        case .noSupportedFiles:
            "No supported Matroska or WebM files were provided."
        case .noMatchingTracks(let presetDescription):
            "No tracks or metadata matched \(presetDescription) in the provided files."
        case .invalidOutputFolder:
            "The output folder is not a folder on this Mac. Choose another one."
        }
    }
}

/// Structured summary returned by `ExtractWithPresetIntent.execute(...)`.
public struct ExtractWithPresetSummary: Equatable, Sendable {
    public let totalFiles: Int
    public let extractedFiles: Int
    public let skippedFiles: Int
    public let warningFiles: Int
    public let failedFiles: Int
    public let presetDescription: String

    public init(
        totalFiles: Int,
        extractedFiles: Int,
        skippedFiles: Int,
        warningFiles: Int,
        failedFiles: Int,
        presetDescription: String
    ) {
        self.totalFiles = totalFiles
        self.extractedFiles = extractedFiles
        self.skippedFiles = skippedFiles
        self.warningFiles = warningFiles
        self.failedFiles = failedFiles
        self.presetDescription = presetDescription
    }

    public var dialogSummary: String {
        let fileWord = totalFiles == 1 ? "file" : "files"
        var summary = "Extracted \(extractedFiles) of \(totalFiles) \(fileWord) using \(presetDescription)."
        if warningFiles > 0 {
            summary += " \(warningFiles) finished with warnings."
        }
        if failedFiles > 0 {
            summary += " \(failedFiles) failed."
        }
        if skippedFiles > 0 {
            summary += " \(skippedFiles) had no matching items."
        }
        return summary
    }
}

/// macOS Shortcuts & Spotlight App Intent to extract MKV/WebM tracks with a saved Selection Preset.
public struct ExtractWithPresetIntent: AppIntent {
    public static let title: LocalizedStringResource = "Extract MKV Tracks with Preset"
    public static let description = IntentDescription(
        "Inspects Matroska or WebM files, applies a saved Re:Inviska selection preset (or selects all subtitles by default), and runs mkvextract."
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Files", description: "Matroska or WebM files (or folders containing them) to extract.")
    public var files: [IntentFile]

    @Parameter(
        title: "Preset Name",
        description: "Optional name of a saved Re:Inviska selection preset. Leave blank to use the auto-apply preset or all subtitles."
    )
    public var presetName: String?

    @Parameter(
        title: "Output Folder",
        description: "Optional destination folder. Leave blank to use Re:Inviska's saved output folder or each file's folder."
    )
    public var outputDirectory: IntentFile?

    public init() {
        self.files = []
        self.presetName = nil
        self.outputDirectory = nil
    }

    public init(
        files: [IntentFile],
        presetName: String? = nil,
        outputDirectory: IntentFile? = nil
    ) {
        self.files = files
        self.presetName = presetName
        self.outputDirectory = outputDirectory
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let inputURLs = files.compactMap(\.fileURL)
        let outputDirURL = try outputDirectory.map(Self.resolveOutputDirectory)

        let defaults = UserDefaults.standard
        let preferences = ExtractionPreferences.load(from: defaults)
        let savedOutputDirectoryPath = defaults.string(forKey: UserDefaultsKey.outputDirectoryPath)
        let customToolsDirectoryPath = defaults.string(forKey: UserDefaultsKey.customToolsDirectoryPath)

        let summary = try await Self.execute(
            fileURLs: inputURLs,
            presetName: presetName,
            outputDirectoryURL: outputDirURL,
            preferences: preferences,
            savedOutputDirectoryPath: savedOutputDirectoryPath,
            customToolsDirectoryPath: customToolsDirectoryPath
        )
        return .result(dialog: IntentDialog(stringLiteral: summary.dialogSummary))
    }

    // MARK: - Testable Preset Resolution & Execution Pipeline

    /// Folder for a chosen output item (a file selects its parent). Throws instead of falling back to
    /// another location when the item has no path on disk.
    public static func resolveOutputDirectory(_ item: IntentFile) throws -> URL {
        guard let url = item.fileURL, url.isFileURL else {
            throw ExtractWithPresetIntentError.invalidOutputFolder
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            return url.deletingLastPathComponent()
        }
        return url
    }

    /// Resolves `presetName` (case-insensitively) against `preferences.savedSelectionPresets`.
    /// When `presetName` is nil or blank, falls back to the configured `autoApplySelectionPresetID`
    /// if present, or `.fallbackAllSubtitles` otherwise.
    public static func resolvePreset(
        named presetName: String?,
        preferences: ExtractionPreferences
    ) -> ExtractPresetResolution {
        if let rawName = presetName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawName.isEmpty {
            if let matched = preferences.savedSelectionPresets.first(where: {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    .localizedCaseInsensitiveCompare(rawName) == .orderedSame
            }) {
                return .matchedPreset(matched)
            }
            return .presetNotFound(rawName)
        }

        if let autoID = preferences.autoApplySelectionPresetID,
           let autoPreset = preferences.savedSelectionPresets.first(where: { $0.id == autoID }) {
            return .matchedPreset(autoPreset)
        }

        return .fallbackAllSubtitles
    }

    /// Applies a resolved preset (or all-subtitles fallback) to an inspected `MKVFile`.
    public static func applySelection(
        _ resolution: ExtractPresetResolution,
        to file: MKVFile
    ) -> MKVFile {
        switch resolution {
        case .matchedPreset(let preset):
            return preset.applied(to: file)
        case .fallbackAllSubtitles:
            var updated = file
            for idx in updated.tracks.indices {
                updated.tracks[idx].isSelected = (updated.tracks[idx].type == .subtitles)
            }
            for idx in updated.attachments.indices {
                updated.attachments[idx].isSelected = false
            }
            updated.extractChapters = false
            updated.extractTags = false
            updated.extractCuesheet = false
            return updated
        case .presetNotFound:
            return file
        }
    }

    /// Runs the complete headless inspection + preset selection + extraction pipeline.
    public static func execute(
        fileURLs: [URL],
        presetName: String?,
        outputDirectoryURL: URL?,
        preferences: ExtractionPreferences,
        savedOutputDirectoryPath: String? = nil,
        customToolsDirectoryPath: String? = nil,
        toolDiscovery: ToolDiscoveryResult? = nil,
        inspector: MKVMergeInspector = MKVMergeInspector(),
        runner: MKVExtractRunner = MKVExtractRunner(),
        volumeStorageService: VolumeStorageService = VolumeStorageService()
    ) async throws -> ExtractWithPresetSummary {
        let resolution = resolvePreset(named: presetName, preferences: preferences)
        if case .presetNotFound(let missingName) = resolution {
            throw ExtractWithPresetIntentError.presetNotFound(missingName)
        }

        let resolvedTools: ToolDiscoveryResult
        if let toolDiscovery {
            resolvedTools = toolDiscovery
        } else {
            let customPath = customToolsDirectoryPath?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let customDir = (customPath?.isEmpty == false)
                ? URL(fileURLWithPath: customPath!, isDirectory: true)
                : nil
            resolvedTools = await ToolDiscoveryService().discover(
                configuration: ToolDiscoveryConfiguration(customDirectory: customDir)
            )
        }

        guard let mkvmergeURL = resolvedTools.mkvmergeURL,
              let mkvextractURL = resolvedTools.mkvextractURL else {
            throw ExtractWithPresetIntentError.toolsNotInstalled
        }

        let supportedURLs = AppViewModel.collectSupportedFiles(from: fileURLs)
        guard !supportedURLs.isEmpty else {
            throw ExtractWithPresetIntentError.noSupportedFiles
        }

        let fallbackOutputDir: URL? = {
            if let outputDirectoryURL {
                return outputDirectoryURL.standardizedFileURL
            }
            guard preferences.rememberOutputDirectory,
                  let savedPath = savedOutputDirectoryPath?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !savedPath.isEmpty else {
                return nil
            }
            return URL(
                fileURLWithPath: (savedPath as NSString).expandingTildeInPath,
                isDirectory: true
            ).standardizedFileURL
        }()

        let inspectionOutcomes = await inspector.inspectFiles(
            supportedURLs,
            mkvmergeURL: mkvmergeURL,
            mkvextractURL: mkvextractURL,
            preferences: preferences,
            maxConcurrent: 4
        )

        var plans: [ExtractionPlan] = []
        var failedCount = 0
        var skippedCount = 0

        for outcome in inspectionOutcomes {
            switch outcome.result {
            case .failure:
                failedCount += 1
            case .success(let inspectedFile):
                let selectedFile = applySelection(resolution, to: inspectedFile)
                guard selectedFile.hasAnySelection(detectTagsAndCuesheets: preferences.detectTagsAndCuesheets) else {
                    skippedCount += 1
                    continue
                }
                plans.append(ExtractionPlan(
                    sourceURL: selectedFile.url,
                    outputDirectory: fallbackOutputDir ?? selectedFile.sourceDirectory,
                    selectedTracks: selectedFile.selectedTracks,
                    extractTimecodes: false,
                    extractCues: false,
                    extractChapters: selectedFile.hasChapters && selectedFile.extractChapters,
                    extractTags: selectedFile.hasTags && selectedFile.extractTags,
                    extractCuesheet: false,
                    selectedAttachments: selectedFile.selectedAttachments,
                    allAttachments: selectedFile.attachments,
                    preferences: preferences
                ))
            }
        }

        guard !plans.isEmpty else {
            if failedCount == 0 {
                throw ExtractWithPresetIntentError.noMatchingTracks(presetDescription: resolution.displayDescription)
            }
            return ExtractWithPresetSummary(
                totalFiles: supportedURLs.count,
                extractedFiles: 0,
                skippedFiles: skippedCount,
                warningFiles: 0,
                failedFiles: failedCount,
                presetDescription: resolution.displayDescription
            )
        }

        // Pre-resolve the entire batch sequentially so concurrent workers never collide on output paths.
        let resolvedCommands = MKVExtractRunner.resolveBatchPlans(plans)
        let jobs = Array(zip(plans, resolvedCommands))
        let concurrency = volumeStorageService.recommendedConcurrency(
            forSourceURLs: plans.map(\.sourceURL),
            destinationURLs: plans.map(\.outputDirectory),
            allowConcurrentSSD: preferences.allowConcurrentSSDExtraction
        )
        let sharedDeduplicator: FontDeduplicator? = preferences.deduplicateBatchFonts
            ? FontDeduplicator()
            : nil

        var extractedCount = 0
        var warningCount = 0

        await withTaskGroup(of: ExtractionFileOutcome.self) { group in
            var nextIndex = 0
            let limit = min(concurrency, jobs.count)

            func enqueueNext() {
                guard nextIndex < jobs.count, !Task.isCancelled else { return }
                let (plan, resolved) = jobs[nextIndex]
                nextIndex += 1
                group.addTask {
                    do {
                        return try await runner.extractDetailed(
                            plan: plan,
                            resolved: resolved,
                            mkvextractURL: mkvextractURL,
                            fontDeduplicator: sharedDeduplicator
                        ) { _ in }.outcome
                    } catch {
                        return .failed(exitCode: 2, errors: [error.localizedDescription])
                    }
                }
            }

            for _ in 0..<limit {
                enqueueNext()
            }

            while let outcome = await group.next() {
                switch outcome {
                case .succeeded:
                    extractedCount += 1
                case .succeededWithWarnings:
                    extractedCount += 1
                    warningCount += 1
                case .failed:
                    failedCount += 1
                case .cancelled:
                    failedCount += 1
                    group.cancelAll()
                }
                enqueueNext()
            }
        }

        return ExtractWithPresetSummary(
            totalFiles: supportedURLs.count,
            extractedFiles: extractedCount,
            skippedFiles: skippedCount,
            warningFiles: warningCount,
            failedFiles: failedCount,
            presetDescription: resolution.displayDescription
        )
    }
}

/// Exposes Re:Inviska's extraction intent to macOS Shortcuts and Spotlight.
public struct ReInviskaShortcutsProvider: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ExtractWithPresetIntent(),
            phrases: [
                "Extract MKV tracks with \(.applicationName)",
                "Extract subtitles with \(.applicationName)"
            ],
            shortTitle: "Extract MKV Tracks",
            systemImageName: "film.stack"
        )
    }
}
