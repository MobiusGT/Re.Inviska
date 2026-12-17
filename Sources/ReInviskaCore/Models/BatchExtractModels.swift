import Foundation

public enum BatchExtractKey: Hashable, Sendable, Identifiable {
    case track(type: MKVTrackType, index: Int)
    case chapters
    case cuesheet
    case tags
    case attachments

    public var id: Self { self }

    public var displayTitle: String {
        switch self {
        case .track(let type, let index):
            "\(type.batchLabelPrefix) \(index)"
        case .chapters:
            "Chapters"
        case .cuesheet:
            "Cuesheet"
        case .tags:
            "Tags"
        case .attachments:
            "Attachments"
        }
    }
}

public struct BatchExtractItem: Identifiable, Equatable, Sendable {
    public let key: BatchExtractKey
    public let selectionState: TriStateSelection

    public var id: BatchExtractKey { key }

    public var title: String { key.displayTitle }

    public init(key: BatchExtractKey, selectionState: TriStateSelection) {
        self.key = key
        self.selectionState = selectionState
    }
}

// MARK: - Batch Extract by Language & Track Flags (v1.1.0)

/// Secondary Batch Extract rows that select tracks by language or by track flag across every loaded file.
public enum BatchLanguageFlagKey: Hashable, Sendable, Identifiable {
    /// `Audio: <code>` / `Subtitles: <code>`; `code` is `MKVTrack.normalizedLanguageCode`.
    case language(type: MKVTrackType, code: String)
    case defaultAudio
    case defaultSubtitles
    case forcedSubtitles

    public var id: Self { self }

    public var displayTitle: String {
        switch self {
        case .language(let type, let code):
            "\(type.inviskaLabelPrefix): \(code)"
        case .defaultAudio:
            "Default Audio"
        case .defaultSubtitles:
            "Default Subtitles"
        case .forcedSubtitles:
            "Forced Subtitles"
        }
    }

    /// Every key whose row covers `track`. Only audio and subtitle tracks have any.
    public static func keys(matching track: MKVTrack) -> [BatchLanguageFlagKey] {
        switch track.type {
        case .audio:
            var keys: [BatchLanguageFlagKey] = [.language(type: .audio, code: track.normalizedLanguageCode)]
            if track.isDefault { keys.append(.defaultAudio) }
            return keys
        case .subtitles:
            var keys: [BatchLanguageFlagKey] = [.language(type: .subtitles, code: track.normalizedLanguageCode)]
            if track.isDefault { keys.append(.defaultSubtitles) }
            if track.isForced { keys.append(.forcedSubtitles) }
            return keys
        case .video, .other:
            return []
        }
    }

    /// Whether toggling this row changes `track`. Agrees with `keys(matching:)`.
    public func matches(_ track: MKVTrack) -> Bool {
        switch self {
        case .language(let type, let code):
            (type == .audio || type == .subtitles) && track.type == type && track.normalizedLanguageCode == code
        case .defaultAudio:
            track.type == .audio && track.isDefault
        case .defaultSubtitles:
            track.type == .subtitles && track.isDefault
        case .forcedSubtitles:
            track.type == .subtitles && track.isForced
        }
    }
}

public struct BatchLanguageFlagItem: Identifiable, Equatable, Sendable {
    public let key: BatchLanguageFlagKey
    public let selectionState: TriStateSelection

    public var id: BatchLanguageFlagKey { key }

    public var title: String { key.displayTitle }

    public init(key: BatchLanguageFlagKey, selectionState: TriStateSelection) {
        self.key = key
        self.selectionState = selectionState
    }
}

extension MKVTrack {
    /// Language grouping key for Batch Extract: trimmed, lowercased `language` (ISO 639-2),
    /// else `languageIETF` (BCP 47), else `und`.
    public var normalizedLanguageCode: String {
        for candidate in [language, languageIETF] {
            if let code = candidate?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !code.isEmpty {
                return code
            }
        }
        return "und"
    }
}
