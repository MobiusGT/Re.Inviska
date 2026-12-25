import Foundation

/// Matroska track flags that can be required by a `SelectionRule`.
public enum SelectionTrackFlag: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case `default`
    case forced
    case hearingImpaired
    case commentary
    case original

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .default: "Default"
        case .forced: "Forced"
        case .hearingImpaired: "Hearing Impaired (SDH)"
        case .commentary: "Commentary"
        case .original: "Original Language"
        }
    }

    public func isSet(on track: MKVTrack) -> Bool {
        switch self {
        case .default: track.isDefault
        case .forced: track.isForced
        case .hearingImpaired: track.isHearingImpaired
        case .commentary: track.isCommentary
        case .original: track.isOriginal
        }
    }
}

/// One matching rule inside a `SelectionPreset`. Every non-nil / non-empty criterion is ANDed together.
public struct SelectionRule: Equatable, Hashable, Codable, Sendable {
    public var trackType: MKVTrackType?
    public var language: String?
    public var requiredFlags: Set<SelectionTrackFlag>
    public var codecQuery: String?
    public var namePattern: String?
    public var isRegex: Bool

    public init(
        trackType: MKVTrackType? = nil,
        language: String? = nil,
        requiredFlags: Set<SelectionTrackFlag> = [],
        codecQuery: String? = nil,
        namePattern: String? = nil,
        isRegex: Bool = false
    ) {
        self.trackType = trackType
        self.language = language
        self.requiredFlags = requiredFlags
        self.codecQuery = codecQuery
        self.namePattern = namePattern
        self.isRegex = isRegex
    }

    private enum CodingKeys: String, CodingKey {
        case trackType
        case language
        case requiredFlags
        case codecQuery
        case namePattern
        case isRegex
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.trackType = try? container.decodeIfPresent(MKVTrackType.self, forKey: .trackType)
        self.language = try? container.decodeIfPresent(String.self, forKey: .language)
        if let decodedFlags = try? container.decodeIfPresent(Set<SelectionTrackFlag>.self, forKey: .requiredFlags) {
            self.requiredFlags = decodedFlags
        } else if let rawFlags = try? container.decodeIfPresent([String].self, forKey: .requiredFlags) {
            self.requiredFlags = Set(rawFlags.compactMap(SelectionTrackFlag.init(rawValue:)))
        } else {
            self.requiredFlags = []
        }
        self.codecQuery = try? container.decodeIfPresent(String.self, forKey: .codecQuery)
        self.namePattern = try? container.decodeIfPresent(String.self, forKey: .namePattern)
        self.isRegex = (try? container.decodeIfPresent(Bool.self, forKey: .isRegex)) ?? false
    }

    /// `true` when at least one non-empty match criterion is configured.
    public var hasAnyCriterion: Bool {
        if trackType != nil { return true }
        if !requiredFlags.isEmpty { return true }
        if let language, !language.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if let codecQuery, !codecQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if let namePattern, !namePattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return false
    }

    /// Returns `true` when `track` satisfies every configured criterion of this rule.
    /// An empty rule (no criteria) matches nothing.
    public func matches(_ track: MKVTrack) -> Bool {
        guard hasAnyCriterion else { return false }

        if let trackType, track.type != trackType {
            return false
        }

        if let language = trimmedNonEmpty(language), !Self.matchesLanguage(track, query: language) {
            return false
        }

        if !requiredFlags.isEmpty, !requiredFlags.allSatisfy({ $0.isSet(on: track) }) {
            return false
        }

        if let codecQuery = trimmedNonEmpty(codecQuery), !Self.matchesCodec(track, query: codecQuery) {
            return false
        }

        if let namePattern = trimmedNonEmpty(namePattern),
           !Self.matchesTrackName(track, pattern: namePattern, isRegex: isRegex) {
            return false
        }

        return true
    }

    // MARK: - Normalized Matching Helpers

    /// Matches `query` against `track`'s language across ISO 639-1, ISO 639-2/B, ISO 639-2/T, and BCP 47 forms.
    /// Queries with a region/script subtag (e.g. `pt-BR`, `zh-Hans`) require a matching BCP 47 tag;
    /// base language queries (e.g. `en`, `eng`, `fr`, `fre`, `fra`) match any region/script variant of that language.
    public static func matchesLanguage(_ track: MKVTrack, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let lowered = trimmed.lowercased()
        if lowered == "und" {
            return track.normalizedLanguageCode == "und"
        }

        // Subtag-qualified query (e.g., "pt-BR", "zh-Hans", "en_GB")
        if trimmed.contains("-") || trimmed.contains("_") {
            let queryBCP47 = Locale.identifier(.bcp47, from: trimmed).lowercased()
            let candidates = [track.languageIETF, track.language]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.lowercased() != "und" }
            for candidate in candidates {
                let candidateBCP47 = Locale.identifier(.bcp47, from: candidate).lowercased()
                if candidateBCP47 == queryBCP47 || candidate.lowercased() == lowered {
                    return true
                }
            }
            return false
        }

        guard let queryKey = canonicalLanguageKey(trimmed) else {
            return false
        }

        let trackCandidates = [track.language, track.languageIETF]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.lowercased() != "und" }

        for candidate in trackCandidates {
            if candidate.lowercased() == lowered {
                return true
            }
            if let candidateKey = canonicalLanguageKey(candidate), candidateKey == queryKey {
                return true
            }
        }
        return false
    }

    /// Matches `query` against a track's normalized codec label, Matroska `codecID`, or display codec name.
    public static func matchesCodec(_ track: MKVTrack, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let loweredQuery = trimmed.lowercased()
        let trackNormalized = track.normalizedCodecLabel.lowercased()
        let trackCodecID = track.codecID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let trackDisplay = track.codecDisplay.lowercased()

        if loweredQuery == trackNormalized || loweredQuery == trackCodecID || loweredQuery == trackDisplay {
            return true
        }

        // Match equivalent Matroska codec IDs (e.g. "S_ASS" <-> "S_TEXT/ASS", "A_AAC/MPEG4/LC" <-> "A_AAC").
        if let queryNormalized = MKVTrack.canonicalCodecLabel(forCodecID: trimmed)?.lowercased(),
           queryNormalized == trackNormalized {
            return true
        }

        // Punctuation-folded comparison for labels like "EAC3" vs "E-AC-3", "AC3" vs "AC-3", "VC1" vs "VC-1".
        let foldedQuery = foldAlphanumerics(loweredQuery)
        if !foldedQuery.isEmpty && foldedQuery == foldAlphanumerics(trackNormalized) {
            return true
        }

        return false
    }

    /// Matches `pattern` against `track.trackName` (case-insensitive substring by default,
    /// or `NSRegularExpression` when `isRegex` is `true`). Invalid regex patterns never crash and return `false`.
    public static func matchesTrackName(
        _ track: MKVTrack,
        pattern: String,
        isRegex: Bool = false
    ) -> Bool {
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPattern.isEmpty else { return false }

        guard let rawName = track.trackName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty else {
            return false
        }

        if isRegex {
            guard let regex = try? NSRegularExpression(pattern: trimmedPattern, options: [.caseInsensitive]) else {
                return false
            }
            let fullRange = NSRange(rawName.startIndex..<rawName.endIndex, in: rawName)
            return regex.firstMatch(in: rawName, options: [], range: fullRange) != nil
        }

        return rawName.range(of: trimmedPattern, options: .caseInsensitive) != nil
    }

    /// Returns `true` when `pattern` is non-empty and (when `isRegex` is `true`) compiles as a valid regular expression.
    public static func isValidNamePattern(_ pattern: String, isRegex: Bool) -> Bool {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard isRegex else { return true }
        return (try? NSRegularExpression(pattern: trimmed, options: [.caseInsensitive])) != nil
    }

    private func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func canonicalLanguageKey(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "und" else { return nil }
        let canonical = Locale.identifier(.icu, from: trimmed)
        if let alpha2 = Locale.LanguageCode(canonical).identifier(.alpha2)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !alpha2.isEmpty {
            return alpha2.lowercased() == "und" ? nil : alpha2.lowercased()
        }
        return trimmed.lowercased()
    }

    private static func foldAlphanumerics(_ text: String) -> String {
        String(text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }
}

/// A saved, reusable track and metadata selection preset (v1.2.0).
public struct SelectionPreset: Identifiable, Equatable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var rules: [SelectionRule]
    public var selectAttachments: Bool
    public var selectChapters: Bool
    public var selectTags: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        rules: [SelectionRule] = [],
        selectAttachments: Bool = false,
        selectChapters: Bool = false,
        selectTags: Bool = false
    ) {
        self.id = id
        self.name = name
        self.rules = rules
        self.selectAttachments = selectAttachments
        self.selectChapters = selectChapters
        self.selectTags = selectTags
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case rules
        case selectAttachments
        case selectChapters
        case selectTags
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decode(String.self, forKey: .name)
        self.rules = (try? container.decodeIfPresent([SelectionRule].self, forKey: .rules)) ?? []
        self.selectAttachments = (try? container.decodeIfPresent(Bool.self, forKey: .selectAttachments)) ?? false
        self.selectChapters = (try? container.decodeIfPresent(Bool.self, forKey: .selectChapters)) ?? false
        self.selectTags = (try? container.decodeIfPresent(Bool.self, forKey: .selectTags)) ?? false
    }

    /// Returns `true` when `track` satisfies at least one rule in `rules`.
    public func matches(_ track: MKVTrack) -> Bool {
        rules.contains { $0.matches(track) }
    }

    /// Returns a copy of `file` with its track, attachment, chapter, and tag checkboxes set by this preset.
    public func applied(to file: MKVFile) -> MKVFile {
        var updated = file
        for idx in updated.tracks.indices {
            updated.tracks[idx].isSelected = matches(updated.tracks[idx])
        }
        for idx in updated.attachments.indices {
            updated.attachments[idx].isSelected = selectAttachments
        }
        updated.extractChapters = updated.hasChapters && selectChapters
        updated.extractTags = updated.hasTags && selectTags
        updated.extractCuesheet = false
        return updated
    }
}
