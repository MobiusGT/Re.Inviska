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

// MARK: - Batch Extract by Language & Track Flags (v1.1.0+, expanded in v1.2.0)

/// Secondary Batch Extract rows that select tracks by language or by track flag across every loaded file.
public enum BatchLanguageFlagKey: Hashable, Sendable, Identifiable {
    /// `Audio: <code>` / `Subtitles: <code>`; `code` is `MKVTrack.normalizedLanguageCode`.
    case language(type: MKVTrackType, code: String)
    case defaultAudio
    case defaultSubtitles
    case forcedSubtitles
    /// Hearing Impaired / SDH tracks scoped by track type (v1.2.0).
    case hearingImpaired(type: MKVTrackType)
    /// Commentary tracks scoped by track type (v1.2.0).
    case commentary(type: MKVTrackType)
    /// Original-language tracks scoped by track type (v1.2.0).
    case original(type: MKVTrackType)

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
        case .hearingImpaired(let type):
            "SDH \(type.inviskaLabelPrefix)"
        case .commentary(let type):
            "Commentary \(type.inviskaLabelPrefix)"
        case .original(let type):
            "Original \(type.inviskaLabelPrefix)"
        }
    }

    /// Every key whose row covers `track`.
    public static func keys(matching track: MKVTrack) -> [BatchLanguageFlagKey] {
        switch track.type {
        case .audio:
            var keys: [BatchLanguageFlagKey] = [.language(type: .audio, code: track.normalizedLanguageCode)]
            if track.isDefault { keys.append(.defaultAudio) }
            if track.isHearingImpaired { keys.append(.hearingImpaired(type: .audio)) }
            if track.isCommentary { keys.append(.commentary(type: .audio)) }
            if track.isOriginal { keys.append(.original(type: .audio)) }
            return keys
        case .subtitles:
            var keys: [BatchLanguageFlagKey] = [.language(type: .subtitles, code: track.normalizedLanguageCode)]
            if track.isDefault { keys.append(.defaultSubtitles) }
            if track.isForced { keys.append(.forcedSubtitles) }
            if track.isHearingImpaired { keys.append(.hearingImpaired(type: .subtitles)) }
            if track.isCommentary { keys.append(.commentary(type: .subtitles)) }
            if track.isOriginal { keys.append(.original(type: .subtitles)) }
            return keys
        case .video:
            var keys: [BatchLanguageFlagKey] = []
            if track.isHearingImpaired { keys.append(.hearingImpaired(type: .video)) }
            if track.isCommentary { keys.append(.commentary(type: .video)) }
            if track.isOriginal { keys.append(.original(type: .video)) }
            return keys
        case .other:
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
        case .hearingImpaired(let type):
            type != .other && track.type == type && track.isHearingImpaired
        case .commentary(let type):
            type != .other && track.type == type && track.isCommentary
        case .original(let type):
            type != .other && track.type == type && track.isOriginal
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

// MARK: - Batch Extract by Codec (v1.2.0)

/// Batch Extract rows grouping tracks by `(trackType, normalizedCodecLabel)` across loaded files.
public struct BatchCodecKey: Hashable, Sendable, Identifiable {
    public let type: MKVTrackType
    public let codecLabel: String

    public var id: Self { self }

    public var displayTitle: String {
        "\(type.inviskaLabelPrefix): \(codecLabel)"
    }

    public init(type: MKVTrackType, codecLabel: String) {
        self.type = type
        self.codecLabel = codecLabel
    }

    /// Returns the codec grouping key for video, audio, and subtitle tracks (`nil` for `.other`).
    public static func key(matching track: MKVTrack) -> BatchCodecKey? {
        guard track.type == .video || track.type == .audio || track.type == .subtitles else {
            return nil
        }
        return BatchCodecKey(type: track.type, codecLabel: track.normalizedCodecLabel)
    }

    /// Whether toggling this row changes `track`. Agrees with `key(matching:)`.
    public func matches(_ track: MKVTrack) -> Bool {
        (type == .video || type == .audio || type == .subtitles)
            && track.type == type
            && track.normalizedCodecLabel == codecLabel
    }
}

public struct BatchCodecItem: Identifiable, Equatable, Sendable {
    public let key: BatchCodecKey
    public let selectionState: TriStateSelection

    public var id: BatchCodecKey { key }

    public var title: String { key.displayTitle }

    public init(key: BatchCodecKey, selectionState: TriStateSelection) {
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

    /// Short, deterministic codec label normalized from Matroska `codecID` (and VFW FourCC when present),
    /// falling back to `codecDisplay` for unrecognized codecs (e.g., `HEVC`, `TrueHD`, `FLAC`, `PGS`, `ASS`, `SRT`).
    public var normalizedCodecLabel: String {
        Self.canonicalCodecLabel(forCodecID: codecID, vfwFourCC: vfwFourCC) ?? codecDisplay
    }

    /// Maps known Matroska `codec_id` values (case-insensitive) to a concise display label.
    /// Returns `nil` when `codecID` is not in the known Matroska table.
    public static func canonicalCodecLabel(
        forCodecID codecID: String,
        vfwFourCC: String? = nil
    ) -> String? {
        let normalized = codecID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else { return nil }

        if normalized == "V_MS/VFW/FOURCC" {
            if let fourCC = vfwFourCC?.trimmingCharacters(in: .whitespacesAndNewlines), !fourCC.isEmpty {
                return fourCC.uppercased() == "WVC1" ? "VC-1" : fourCC.uppercased()
            }
            return "VFW"
        }

        switch normalized {
        // Video
        case "V_MPEG4/ISO/AVC": return "AVC"
        case "V_MPEGH/ISO/HEVC": return "HEVC"
        case "V_AV1": return "AV1"
        case "V_VP9": return "VP9"
        case "V_VP8": return "VP8"
        case "V_MPEG1": return "MPEG-1"
        case "V_MPEG2": return "MPEG-2"
        case "V_THEORA": return "Theora"
        case "V_VC1": return "VC-1"

        // Audio
        case "A_TRUEHD": return "TrueHD"
        case "A_MLP": return "MLP"
        case "A_EAC3": return "E-AC-3"
        case "A_AC3": return "AC-3"
        case "A_DTS": return "DTS"
        case "A_OPUS": return "Opus"
        case "A_FLAC": return "FLAC"
        case "A_AAC": return "AAC"
        case "A_ALAC": return "ALAC"
        case "A_VORBIS": return "Vorbis"
        case "A_MPEG/L3": return "MP3"
        case "A_MPEG/L2": return "MP2"
        case "A_MPEG/L1": return "MP1"
        case "A_PCM/INT/LIT", "A_PCM/INT/BIG", "A_PCM/FLOAT/IEEE": return "PCM"
        case "A_TTA1": return "TTA"
        case "A_WAVPACK4": return "WavPack"

        // Subtitles
        case "S_TEXT/UTF8", "S_TEXT/ASCII": return "SRT"
        case "S_TEXT/ASS", "S_ASS": return "ASS"
        case "S_TEXT/SSA", "S_SSA": return "SSA"
        case "S_HDMV/PGS": return "PGS"
        case "S_HDMV/TEXTST": return "TextST"
        case "S_TEXT/WEBVTT": return "WebVTT"
        case "S_VOBSUB": return "VobSub"
        case "S_DVBSUB": return "DVBSub"
        case "S_TEXT/USF": return "USF"
        case "S_KATE": return "Kate"

        default:
            if normalized.hasPrefix("A_DTS/") && normalized.count > 6 { return "DTS" }
            if normalized.hasPrefix("A_AAC/") && normalized.count > 6 { return "AAC" }
            if normalized.hasPrefix("V_REAL/") && normalized.count > 7 { return "RealVideo" }
            if normalized.hasPrefix("A_REAL/") && normalized.count > 7 { return "RealAudio" }
            return nil
        }
    }
}
