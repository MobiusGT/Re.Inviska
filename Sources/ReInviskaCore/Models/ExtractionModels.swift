import Foundation
import os

public struct ExtractionPlan: Equatable, Sendable {
    public let sourceURL: URL
    public let outputDirectory: URL
    public let selectedTracks: [MKVTrack]
    public let extractTimecodes: Bool
    public let extractCues: Bool
    public let extractChapters: Bool
    public let extractTags: Bool
    public let extractCuesheet: Bool
    public let selectedAttachments: [MKVAttachment]
    /// Full list of attachments reported by `mkvmerge -J` for this source file (used for ASS
    /// missing-font verification when attachments are not all selected). Defaults to `[]`.
    public let allAttachments: [MKVAttachment]
    public let preferences: ExtractionPreferences

    public init(
        sourceURL: URL,
        outputDirectory: URL,
        selectedTracks: [MKVTrack],
        extractTimecodes: Bool,
        extractCues: Bool,
        extractChapters: Bool,
        extractTags: Bool,
        extractCuesheet: Bool,
        selectedAttachments: [MKVAttachment],
        allAttachments: [MKVAttachment] = [],
        preferences: ExtractionPreferences
    ) {
        self.sourceURL = sourceURL
        self.outputDirectory = outputDirectory
        self.selectedTracks = selectedTracks
        self.extractTimecodes = extractTimecodes
        self.extractCues = extractCues
        self.extractChapters = extractChapters
        self.extractTags = extractTags
        self.extractCuesheet = extractCuesheet
        self.selectedAttachments = selectedAttachments
        self.allAttachments = allAttachments
        self.preferences = preferences
    }

    public var isEmpty: Bool {
        selectedTracks.isEmpty
            && !extractChapters
            && !extractTags
            && !extractCuesheet
            && selectedAttachments.isEmpty
    }

    public var requiresFontsSubfolder: Bool {
        preferences.extractAttachmentsToFontsFolder && !selectedAttachments.isEmpty
    }
}

public enum MKVExtractGUIMessage: Equatable, Sendable {
    case progress(Int)
    case warning(String)
    case error(String)
    case info(String)
}

public enum ExtractionFileOutcome: Equatable, Sendable {
    case succeeded
    case succeededWithWarnings([String])
    case failed(exitCode: Int32, errors: [String])
    case cancelled
}

/// Structured post-processing telemetry for one extracted file or an entire batch.
public struct ExtractionPostProcessingSummary: Equatable, Sendable {
    public var missingFonts: [String]
    public var deduplicatedFontsCount: Int
    public var convertedOutputsCount: Int

    public init(
        missingFonts: [String] = [],
        deduplicatedFontsCount: Int = 0,
        convertedOutputsCount: Int = 0
    ) {
        self.missingFonts = missingFonts
        self.deduplicatedFontsCount = deduplicatedFontsCount
        self.convertedOutputsCount = convertedOutputsCount
    }

    public var hasMissingFonts: Bool {
        !missingFonts.isEmpty
    }

    public var isEmpty: Bool {
        missingFonts.isEmpty && deduplicatedFontsCount == 0 && convertedOutputsCount == 0
    }
}

/// Per-file extraction result pairing `ExtractionFileOutcome` with post-processing metadata
/// (missing ASS fonts, deduplicated fonts, and converted chapters, subtitles and wrapped streams).
public struct ExtractionFileResult: Equatable, Sendable {
    public let outcome: ExtractionFileOutcome
    public let missingFonts: [String]
    public let deduplicatedFontsCount: Int
    public let convertedOutputsCount: Int

    public init(
        outcome: ExtractionFileOutcome,
        missingFonts: [String] = [],
        deduplicatedFontsCount: Int = 0,
        convertedOutputsCount: Int = 0
    ) {
        self.outcome = outcome
        self.missingFonts = missingFonts
        self.deduplicatedFontsCount = deduplicatedFontsCount
        self.convertedOutputsCount = convertedOutputsCount
    }

    public var summary: ExtractionPostProcessingSummary {
        ExtractionPostProcessingSummary(
            missingFonts: missingFonts,
            deduplicatedFontsCount: deduplicatedFontsCount,
            convertedOutputsCount: convertedOutputsCount
        )
    }
}

public enum LogLevel: String, Sendable {
    case command
    case info
    case warning
    case error
}

public struct LogEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: LogLevel
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: LogLevel,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}

public enum BatchRunState: Equatable, Sendable {
    case idle
    case running
    case completed
    case completedWithWarnings(Int)
    case failed(Int)
    case cancelled
}

/// Pre-flight summary of the pending extraction batch, including estimated output size,
/// collision counts, and destination volume capacity checks (v1.2.0 Wave 3A).
public struct ExtractionPreFlightSummary: Sendable, Equatable {
    public let fileCount: Int
    public let outputCount: Int
    public let estimatedBytes: Int64
    public let collisionCount: Int
    public let collisionPolicy: FileCollisionPolicy
    public let availableDiskBytes: Int64?

    public init(
        fileCount: Int = 0,
        outputCount: Int = 0,
        estimatedBytes: Int64 = 0,
        collisionCount: Int = 0,
        collisionPolicy: FileCollisionPolicy = .autoRename,
        availableDiskBytes: Int64? = nil
    ) {
        self.fileCount = fileCount
        self.outputCount = outputCount
        self.estimatedBytes = max(estimatedBytes, 0)
        self.collisionCount = max(collisionCount, 0)
        self.collisionPolicy = collisionPolicy
        self.availableDiskBytes = availableDiskBytes
    }

    public var hasInsufficientDiskSpace: Bool {
        guard let availableDiskBytes else { return false }
        return estimatedBytes > availableDiskBytes
    }

    public var formattedEstimatedBytes: String {
        Self.formatByteCount(estimatedBytes)
    }

    public var formattedAvailableDiskBytes: String? {
        availableDiskBytes.map(Self.formatByteCount)
    }

    /// Concise one-line pre-flight summary (e.g., `"38 files, 112 outputs, ~14.2 GB, 3 collisions -> Auto-rename"`).
    public var formattedSummary: String {
        guard fileCount > 0 else { return "" }
        let fileLabel = fileCount == 1 ? "1 file" : "\(fileCount) files"
        let outputLabel = outputCount == 1 ? "1 output" : "\(outputCount) outputs"
        var parts = [fileLabel, outputLabel]
        if estimatedBytes > 0 {
            parts.append("~\(formattedEstimatedBytes)")
        }
        if collisionCount > 0 {
            let collisionLabel = collisionCount == 1 ? "1 collision" : "\(collisionCount) collisions"
            parts.append("\(collisionLabel) -> \(collisionPolicy.displayName)")
        }
        return parts.joined(separator: ", ")
    }

    /// Estimates bytes to extract for a single `ExtractionPlan`: sums `tagNumberOfBytes` of selected
    /// tracks plus selected attachment sizes when known, falling back to the source file's
    /// `URLResourceValues.fileSize`, with a safe `1`-byte floor so weights never divide by zero.
    public static func estimatedBytes(
        for plan: ExtractionPlan,
        sourceFileSize: (URL) -> Int64? = defaultSourceFileSize
    ) -> Int64 {
        var total: Int64 = 0
        for track in plan.selectedTracks {
            if let bytes = track.tagNumberOfBytes, bytes > 0 {
                total = total.addingReportingOverflow(bytes).overflow ? Int64.max : total + bytes
            }
        }
        for attachment in plan.selectedAttachments {
            if let size = attachment.size, size > 0 {
                total = total.addingReportingOverflow(size).overflow ? Int64.max : total + size
            }
        }
        if total > 0 {
            return total
        }
        if let fileBytes = sourceFileSize(plan.sourceURL), fileBytes > 0 {
            return fileBytes
        }
        return 1
    }

    public static func defaultSourceFileSize(for url: URL) -> Int64? {
        guard url.isFileURL else { return nil }
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize,
              size > 0 else {
            return nil
        }
        return Int64(size)
    }

    public static func formatByteCount(_ byteCount: Int64) -> String {
        PreFlightByteFormatter.format(max(byteCount, 0))
    }
}

private enum PreFlightByteFormatter {
    // ByteCountFormatter is not Sendable in Foundation; all access is serialized via OSAllocatedUnfairLock.
    private final class Box: @unchecked Sendable {
        let formatter: ByteCountFormatter
        init() {
            let f = ByteCountFormatter()
            f.countStyle = .file
            f.isAdaptive = true
            self.formatter = f
        }
    }

    private static let lock = OSAllocatedUnfairLock(initialState: Box())

    static func format(_ byteCount: Int64) -> String {
        lock.withLock { $0.formatter.string(fromByteCount: byteCount) }
    }
}
