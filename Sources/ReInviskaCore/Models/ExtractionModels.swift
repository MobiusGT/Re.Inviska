import Foundation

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

/// Structured Wave 2B post-processing telemetry for one extracted file or an entire batch.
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

/// Per-file extraction result pairing `ExtractionFileOutcome` with structured Wave 2B metadata
/// (missing ASS fonts, deduplicated fonts, and converted chapter/subtitle outputs).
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
