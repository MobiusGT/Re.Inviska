import Foundation
import os

public enum MKVTrackType: String, Codable, Sendable, CaseIterable, Hashable {
    case video
    case audio
    case subtitles
    case other

    public init(rawType: String) {
        switch rawType.lowercased() {
        case "video": self = .video
        case "audio": self = .audio
        case "subtitles", "subtitle": self = .subtitles
        default: self = .other
        }
    }

    public var inviskaLabelPrefix: String {
        switch self {
        case .video: "Video"
        case .audio: "Audio"
        case .subtitles: "Subtitles"
        case .other: "Track"
        }
    }

    public var batchLabelPrefix: String {
        switch self {
        case .video: "Video Track"
        case .audio: "Audio Track"
        case .subtitles: "Subtitle Track"
        case .other: "Track"
        }
    }
}

public struct MKVTrack: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let type: MKVTrackType
    public let typeIndex: Int
    public let codec: String
    public let codecID: String
    public let trackName: String?
    public let language: String?
    public let languageIETF: String?

    // All 7 Matroska track flags + enabled (RFC 9559)
    public let isDefault: Bool
    public let isForced: Bool
    public let isHearingImpaired: Bool
    public let isCommentary: Bool
    public let isOriginal: Bool
    public let isVisualImpaired: Bool
    public let isTextDescriptions: Bool
    public let isEnabled: Bool

    /// Matroska TrackNumber, distinct from mkvmerge's zero-based track ID.
    public let trackNumber: Int?
    public var number: Int? { trackNumber }
    public let uid: UInt64?

    // Rich mkvmerge -J track metadata (optional; nil when absent)
    public let tagNumberOfBytes: Int64?
    public let audioChannels: Int?
    public let audioSamplingFrequency: Int?
    public let pixelDimensions: String?
    public let defaultDuration: Int64?
    public let tagBPS: Int64?
    public let tagDuration: String?
    public let codecPrivateData: String?
    public let vfwFourCC: String?

    public var isSelected: Bool

    public init(
        id: Int,
        type: MKVTrackType,
        typeIndex: Int,
        codec: String,
        codecID: String,
        trackName: String? = nil,
        language: String? = nil,
        languageIETF: String? = nil,
        isDefault: Bool = false,
        isForced: Bool = false,
        isHearingImpaired: Bool = false,
        isCommentary: Bool = false,
        isOriginal: Bool = false,
        isVisualImpaired: Bool = false,
        isTextDescriptions: Bool = false,
        isEnabled: Bool = true,
        number: Int? = nil,
        trackNumber: Int? = nil,
        uid: UInt64? = nil,
        tagNumberOfBytes: Int64? = nil,
        audioChannels: Int? = nil,
        audioSamplingFrequency: Int? = nil,
        pixelDimensions: String? = nil,
        defaultDuration: Int64? = nil,
        tagBPS: Int64? = nil,
        tagDuration: String? = nil,
        codecPrivateData: String? = nil,
        vfwFourCC: String? = nil,
        isSelected: Bool = false
    ) {
        self.id = id
        self.type = type
        self.typeIndex = typeIndex
        self.codec = codec
        self.codecID = codecID
        self.trackName = trackName
        self.language = language
        self.languageIETF = languageIETF
        self.isDefault = isDefault
        self.isForced = isForced
        self.isHearingImpaired = isHearingImpaired
        self.isCommentary = isCommentary
        self.isOriginal = isOriginal
        self.isVisualImpaired = isVisualImpaired
        self.isTextDescriptions = isTextDescriptions
        self.isEnabled = isEnabled
        self.trackNumber = trackNumber ?? number
        self.uid = uid
        self.tagNumberOfBytes = tagNumberOfBytes
        self.audioChannels = audioChannels
        self.audioSamplingFrequency = audioSamplingFrequency
        self.pixelDimensions = pixelDimensions
        self.defaultDuration = defaultDuration
        self.tagBPS = tagBPS
        self.tagDuration = tagDuration
        self.codecPrivateData = codecPrivateData
        self.vfwFourCC = vfwFourCC
            ?? CodecExtensionMapper.extractVFWFourCC(from: codecPrivateData, forCodecID: codecID)
        self.isSelected = isSelected
    }

    public var displayName: String {
        let trimmed = trackName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Unnamed" : trimmed
    }

    public var displayLanguage: String {
        if let lang = language?.trimmingCharacters(in: .whitespacesAndNewlines), !lang.isEmpty {
            return lang
        }
        if let ietf = languageIETF?.trimmingCharacters(in: .whitespacesAndNewlines), !ietf.isEmpty {
            return ietf
        }
        return "und"
    }

    public var codecDisplay: String {
        let trimmedCodec = codec.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCodec.isEmpty {
            return trimmedCodec
        }
        return codecID.isEmpty ? "Unknown" : codecID
    }

    /// Exact Inviska MKV Extract v11 track row format.
    public var inviskaRowTitle: String {
        "\(type.inviskaLabelPrefix) \(typeIndex) - Name: \(displayName) | Language: \(displayLanguage) | Codec: \(codecDisplay)"
    }
}

public struct MKVAttachment: Identifiable, Equatable, Hashable, Sendable {
    public let id: Int
    public let fileName: String
    public let contentType: String?
    public let size: Int64?
    public let formattedSize: String?
    public let description: String?
    public var isSelected: Bool

    public init(
        id: Int,
        fileName: String,
        contentType: String? = nil,
        size: Int64? = nil,
        description: String? = nil,
        isSelected: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.contentType = contentType
        self.size = size
        self.formattedSize = Self.formatByteSize(size)
        self.description = description
        self.isSelected = isSelected
    }

    /// Formats attachment byte counts once at model creation using a single shared locked formatter,
    /// avoiding repeated `ByteCountFormatter` work inside SwiftUI view body passes.
    private static func formatByteSize(_ size: Int64?) -> String? {
        guard let size, size > 0 else { return nil }
        return SharedByteFormatter.format(size)
    }
}

private enum SharedByteFormatter {
    // ByteCountFormatter is not Sendable in Foundation; all access is serialized through OSAllocatedUnfairLock.
    private final class Box: @unchecked Sendable {
        let formatter: ByteCountFormatter
        init() {
            let f = ByteCountFormatter()
            f.countStyle = .file
            self.formatter = f
        }
    }

    private static let lock = OSAllocatedUnfairLock(initialState: Box())

    static func format(_ byteCount: Int64) -> String {
        lock.withLock { $0.formatter.string(fromByteCount: byteCount) }
    }
}

public enum TriStateSelection: Equatable, Sendable {
    case off
    case mixed
    case on
}

public struct MKVFile: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let canonicalPath: String
    public var tracks: [MKVTrack]
    public var chaptersCount: Int
    public var hasTags: Bool
    public var hasCuesheet: Bool
    public var attachments: [MKVAttachment]
    public var rawJSON: String

    // Selection states for metadata items
    public var extractChapters: Bool
    public var extractCuesheet: Bool
    public var extractTags: Bool

    // Disclosure states
    public var isExpanded: Bool
    public var isAttachmentsExpanded: Bool

    public init(
        id: UUID = UUID(),
        url: URL,
        canonicalPath: String? = nil,
        tracks: [MKVTrack] = [],
        chaptersCount: Int = 0,
        hasTags: Bool = false,
        hasCuesheet: Bool = false,
        attachments: [MKVAttachment] = [],
        rawJSON: String = "",
        extractChapters: Bool = false,
        extractCuesheet: Bool = false,
        extractTags: Bool = false,
        isExpanded: Bool = true,
        isAttachmentsExpanded: Bool = false
    ) {
        self.id = id
        self.url = url
        self.canonicalPath = canonicalPath ?? url.standardizedFileURL.path
        self.tracks = tracks
        self.chaptersCount = chaptersCount
        self.hasTags = hasTags
        self.hasCuesheet = hasCuesheet
        self.attachments = attachments
        self.rawJSON = rawJSON
        self.extractChapters = extractChapters
        self.extractCuesheet = extractCuesheet
        self.extractTags = extractTags
        self.isExpanded = isExpanded
        self.isAttachmentsExpanded = isAttachmentsExpanded
    }

    public var fileName: String {
        url.lastPathComponent
    }

    public var baseName: String {
        url.deletingPathExtension().lastPathComponent
    }

    public var sourceDirectory: URL {
        url.deletingLastPathComponent()
    }

    public var hasChapters: Bool {
        chaptersCount > 0
    }

    public var hasAttachments: Bool {
        !attachments.isEmpty
    }

    public var attachmentsSelectionState: TriStateSelection {
        guard !attachments.isEmpty else { return .off }
        let selectedCount = attachments.count { $0.isSelected }
        if selectedCount == 0 {
            return .off
        } else if selectedCount == attachments.count {
            return .on
        } else {
            return .mixed
        }
    }

    public var selectedTracks: [MKVTrack] {
        tracks.filter(\.isSelected)
    }

    public var selectedAttachments: [MKVAttachment] {
        attachments.filter(\.isSelected)
    }

    public func hasAnySelection(detectTagsAndCuesheets: Bool) -> Bool {
        if tracks.contains(where: \.isSelected) { return true }
        if hasChapters && extractChapters { return true }
        if detectTagsAndCuesheets && hasCuesheet && extractCuesheet { return true }
        if hasTags && extractTags { return true }
        if attachments.contains(where: \.isSelected) { return true }
        return false
    }
}
