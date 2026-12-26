import Foundation

/// Single extractable item supported for drag-to-Finder export.
public enum DragExportItem: Equatable, Sendable {
    case track(MKVTrack)
    case attachment(MKVAttachment)
    case chapters
    case tags
}

/// Errors thrown by `TrackDragExportService`.
public enum TrackDragExportError: Error, LocalizedError, Equatable, Sendable {
    case invalidItem(String)
    case extractionFailed(String)
    case extractionCancelled
    case outputNotProduced

    public var errorDescription: String? {
        switch self {
        case .invalidItem(let reason):
            "Cannot export item: \(reason)"
        case .extractionFailed(let detail):
            "Extraction failed: \(detail)"
        case .extractionCancelled:
            "Drag export was cancelled."
        case .outputNotProduced:
            "mkvextract completed without creating the exported file."
        }
    }
}

/// Result of a single-item drag-to-Finder export staged into a private temporary directory.
public struct TrackDragExportResult: Equatable, Sendable {
    public let exportedFileURL: URL
    public let companionFileURLs: [URL]
    public let stagingDirectory: URL

    public init(
        exportedFileURL: URL,
        companionFileURLs: [URL] = [],
        stagingDirectory: URL
    ) {
        self.exportedFileURL = exportedFileURL
        self.companionFileURLs = companionFileURLs
        self.stagingDirectory = stagingDirectory
    }
}

/// Single-item extraction backend for Wave 3B SwiftUI `Transferable` / `NSFilePromiseProvider`
/// drag-to-Finder workflows, reusing the full `MKVExtractRunner.resolvePlan` + `extractDetailed`
/// containment, naming, conversion, and link-safety pipeline.
public struct TrackDragExportService: Sendable {
    private let runner: MKVExtractRunner
    private let baseTemporaryDirectory: URL

    public init(
        runner: MKVExtractRunner = MKVExtractRunner(),
        baseTemporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) {
        self.runner = runner
        self.baseTemporaryDirectory = baseTemporaryDirectory
    }

    /// Extracts one track, attachment, chapters, or tags item from `file` into a private `0o700`
    /// temporary directory and returns the primary exported file URL (plus any companion files).
    public func exportItem(
        _ item: DragExportItem,
        from file: MKVFile,
        preferences: ExtractionPreferences,
        mkvextractURL: URL
    ) async throws -> TrackDragExportResult {
        let fm = FileManager.default
        let stagingDir = baseTemporaryDirectory
            .appendingPathComponent("reinviska-drag-\(UUID().uuidString)", isDirectory: true)
            .standardizedFileURL
        try fm.createDirectory(
            at: stagingDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        var succeeded = false
        defer {
            if !succeeded {
                try? fm.removeItem(at: stagingDir)
            }
        }

        // Preserve naming and conversion settings while isolating the output directly in `stagingDir`.
        var exportPrefs = preferences
        exportPrefs.createSubfolderPerFile = false
        exportPrefs.extractAttachmentsToFontsFolder = false
        exportPrefs.deduplicateBatchFonts = false
        exportPrefs.checkMissingASSFonts = false
        exportPrefs.existingFileBehavior = .overwrite

        let plan: ExtractionPlan
        switch item {
        case .track(let track):
            guard track.id >= 0 else {
                throw TrackDragExportError.invalidItem("Track ID must be non-negative.")
            }
            plan = ExtractionPlan(
                sourceURL: file.url,
                outputDirectory: stagingDir,
                selectedTracks: [track],
                extractTimecodes: false,
                extractCues: false,
                extractChapters: false,
                extractTags: false,
                extractCuesheet: false,
                selectedAttachments: [],
                allAttachments: file.attachments,
                preferences: exportPrefs
            )

        case .attachment(let attachment):
            guard attachment.id >= 0 else {
                throw TrackDragExportError.invalidItem("Attachment ID must be non-negative.")
            }
            plan = ExtractionPlan(
                sourceURL: file.url,
                outputDirectory: stagingDir,
                selectedTracks: [],
                extractTimecodes: false,
                extractCues: false,
                extractChapters: false,
                extractTags: false,
                extractCuesheet: false,
                selectedAttachments: [attachment],
                allAttachments: file.attachments,
                preferences: exportPrefs
            )

        case .chapters:
            guard file.hasChapters else {
                throw TrackDragExportError.invalidItem("\(file.fileName) has no chapters.")
            }
            plan = ExtractionPlan(
                sourceURL: file.url,
                outputDirectory: stagingDir,
                selectedTracks: [],
                extractTimecodes: false,
                extractCues: false,
                extractChapters: true,
                extractTags: false,
                extractCuesheet: false,
                selectedAttachments: [],
                allAttachments: file.attachments,
                preferences: exportPrefs
            )

        case .tags:
            guard file.hasTags else {
                throw TrackDragExportError.invalidItem("\(file.fileName) has no tags.")
            }
            plan = ExtractionPlan(
                sourceURL: file.url,
                outputDirectory: stagingDir,
                selectedTracks: [],
                extractTimecodes: false,
                extractCues: false,
                extractChapters: false,
                extractTags: true,
                extractCuesheet: false,
                selectedAttachments: [],
                allAttachments: file.attachments,
                preferences: exportPrefs
            )
        }

        let resolved = MKVExtractRunner.resolvePlan(plan)
        guard resolved.hasWork, let primaryURL = resolved.outputFiles.first else {
            throw TrackDragExportError.invalidItem("Could not resolve a safe output path for \(file.fileName).")
        }

        let fileResult = try await runner.extractDetailed(
            plan: plan,
            resolved: resolved,
            mkvextractURL: mkvextractURL
        ) { _ in }

        switch fileResult.outcome {
        case .succeeded, .succeededWithWarnings:
            guard fm.fileExists(atPath: primaryURL.path) else {
                throw TrackDragExportError.outputNotProduced
            }
            let existingCompanions = resolved.companionOutputFiles.filter { fm.fileExists(atPath: $0.path) }
            succeeded = true
            return TrackDragExportResult(
                exportedFileURL: primaryURL,
                companionFileURLs: existingCompanions,
                stagingDirectory: stagingDir
            )

        case .cancelled:
            throw TrackDragExportError.extractionCancelled

        case .failed(let exitCode, let errors):
            let detail = errors.isEmpty ? "mkvextract exited with code \(exitCode)." : errors.joined(separator: "; ")
            throw TrackDragExportError.extractionFailed(detail)
        }
    }

    /// Convenience wrapper returning only the primary exported file URL.
    public func exportFileURL(
        _ item: DragExportItem,
        from file: MKVFile,
        preferences: ExtractionPreferences,
        mkvextractURL: URL
    ) async throws -> URL {
        try await exportItem(
            item,
            from: file,
            preferences: preferences,
            mkvextractURL: mkvextractURL
        ).exportedFileURL
    }
}
