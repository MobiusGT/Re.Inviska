import Foundation

public enum FilenameFormatter: Sendable {
    private static let slashScalar = UnicodeScalar(0x2F)!      // "/"
    private static let colonScalar = UnicodeScalar(0x3A)!      // ":"
    private static let backslashScalar = UnicodeScalar(0x5C)!  // "\\"
    private static let underscoreScalar = UnicodeScalar(0x5F)! // "_"
    private static let dotScalar = UnicodeScalar(0x2E)!        // "."

    /// Sanitizes filename components at the Unicode scalar level so combining marks
    /// (e.g., U+034F, U+0301, U+FE0F) cannot hide ASCII `/`, `:`, or `\\`, while
    /// preserving legitimate Unicode filenames (CJK, accented characters, brackets, spaces).
    public static func sanitize(_ component: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(component.unicodeScalars.count)

        for scalar in component.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) {
                continue
            }
            if scalar == slashScalar || scalar == colonScalar || scalar == backslashScalar {
                scalars.append(underscoreScalar)
            } else {
                scalars.append(scalar)
            }
        }

        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sanitizes a filename stem/base name and prevents empty, `.`, `..`, or leading dotfiles.
    public static func safeBaseName(_ baseName: String, fallback: String = "output") -> String {
        let cleaned = sanitize(baseName)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return fallback
        }
        if hasLeadingDot(cleaned) {
            let stripped = droppingLeadingDots(cleaned)
            return stripped.isEmpty ? fallback : "_\(stripped)"
        }
        return cleaned
    }

    /// Scalar-level leading-dot check: `String.hasPrefix(".")` compares grapheme clusters, so a dot
    /// followed by a combining mark (`".\u{034F}zshrc"`) would slip past it as a hidden file.
    public static func hasLeadingDot(_ name: String) -> Bool {
        name.unicodeScalars.first == dotScalar
    }

    private static func droppingLeadingDots(_ name: String) -> String {
        String(String.UnicodeScalarView(name.unicodeScalars.drop(while: { $0 == dotScalar })))
    }

    /// Converts an ISO 639-2/B, ISO 639-2/T, ISO 639-1, or BCP 47 language code to a 2-letter
    /// ISO 639-1 code using Foundation's `Locale.LanguageCode` (no manual lookup table).
    /// Returns `nil` for empty or `"und"` inputs; falls back to the sanitized raw input when
    /// Foundation has no alpha-2 mapping (e.g., 3-letter-only ISO codes or unmapped custom tags).
    public static func iso639_1Code(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.lowercased() != "und" else {
            return nil
        }

        // Canonicalize via ICU first so ISO 639-2/B bibliographic codes (fre, ger, chi, dut, ...)
        // resolve to their ISO 639-1/T equivalents before querying Locale.LanguageCode alpha2.
        let canonical = Locale.identifier(.icu, from: trimmed)
        if let alpha2 = Locale.LanguageCode(canonical).identifier(.alpha2)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !alpha2.isEmpty {
            if alpha2.lowercased() == "und" {
                return nil
            }
            let sanitized = sanitize(alpha2.lowercased())
            return sanitized.isEmpty ? nil : sanitized
        }

        let fallback = sanitize(trimmed)
        return fallback.isEmpty ? nil : fallback
    }

    public static func resolvedLanguageCode(
        for track: MKVTrack,
        format: LanguageCodeFormat
    ) -> String? {
        switch format {
        case .iso639_2:
            guard let raw = track.language?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  raw.lowercased() != "und" else {
                return nil
            }
            let sanitized = sanitize(raw)
            return sanitized.isEmpty ? nil : sanitized

        case .iso639_1:
            for candidate in [track.language, track.languageIETF] {
                if let resolved = candidate.flatMap(iso639_1Code(from:)) {
                    return resolved
                }
            }
            return nil

        case .bcp47:
            let candidate: String?
            if let ietf = track.languageIETF?.trimmingCharacters(in: .whitespacesAndNewlines), !ietf.isEmpty {
                candidate = ietf
            } else {
                candidate = track.language
            }
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  raw.lowercased() != "und" else {
                return nil
            }
            let sanitized = sanitize(raw)
            return sanitized.isEmpty ? nil : sanitized
        }
    }

    /// Suffix appended after the language code for forced tracks when `appendForcedTag` is on.
    public static let forcedTag = "forced"
    /// Suffix appended in Media Server mode for commentary tracks when `includeCommentaryTag` is on.
    public static let commentaryTag = "commentary"
    /// Suffix appended in Media Server mode for default tracks when `includeDefaultTag` is on.
    public static let defaultTag = "default"

    /// Resolves the Media Server SDH/HI tag (`sdh`, `cc`, or `hi`).
    /// Critical guard: `.hi` is only emitted when a non-empty language code is also present
    /// (bare `.hi` means Hindi in Jellyfin/Plex); otherwise it falls back to `.sdh`.
    public static func resolvedMediaServerSDHTag(
        for track: MKVTrack,
        preferences: ExtractionPreferences,
        resolvedLanguage: String?
    ) -> String? {
        guard preferences.includeSDHTag && track.isHearingImpaired else {
            return nil
        }
        if preferences.sdhTagStyle == .hi {
            let hasLanguage = resolvedLanguage.map { !$0.isEmpty } ?? false
            return hasLanguage ? MediaServerSDHTagStyle.hi.rawValue : MediaServerSDHTagStyle.sdh.rawValue
        }
        return preferences.sdhTagStyle.rawValue
    }

    /// Track output filename for `preferences.filenameStyle`:
    /// - `.inviskaClassic` (Inviska v11): `<baseName>_track<id>[_<trackName>][_<disambiguator>][.<lang>][.forced].<ext>`
    /// - `.mediaServer`: `<baseName>[_<trackName>][_<disambiguator>][.<lang>][.sdh|.cc|.hi][.commentary][.forced][.default].<ext>`
    /// - `.customTemplate`: user-defined token template rendered via `renderCustomTemplate(...)`
    ///
    /// The language code is omitted when `und` or empty. `disambiguator` is set by
    /// `MKVExtractRunner.resolvePlan` when two tracks in one file would otherwise share a name.
    public static func trackFilename(
        baseName: String,
        track: MKVTrack,
        preferences: ExtractionPreferences,
        disambiguator: String? = nil
    ) -> String {
        switch preferences.filenameStyle {
        case .inviskaClassic:
            return inviskaClassicTrackFilename(
                baseName: baseName,
                track: track,
                preferences: preferences,
                disambiguator: disambiguator
            )
        case .mediaServer:
            return mediaServerTrackFilename(
                baseName: baseName,
                track: track,
                preferences: preferences,
                disambiguator: disambiguator
            )
        case .customTemplate:
            return renderCustomTemplate(
                template: preferences.customFilenameTemplate,
                baseName: baseName,
                track: track,
                preferences: preferences,
                disambiguator: disambiguator
            )
        }
    }

    /// Shared by extraction planning and live previews, including opt-in conversions and wrapping.
    public static func effectiveTrackExtension(
        for track: MKVTrack,
        preferences: ExtractionPreferences
    ) -> String {
        let rawExt = CodecExtensionMapper.fileExtension(for: track)
        if track.type == .subtitles,
           let converted = SubtitleConverter.targetExtension(
               forSourceExtension: rawExt,
               conversionFormat: preferences.subtitleConversionFormat
           ) {
            return converted
        }
        return StreamContainerWrapper.targetExtension(
            forCodecID: track.codecID, enabled: preferences.wrapRawStreamsInPlayableContainer
        ) ?? rawExt
    }

    private static func inviskaClassicTrackFilename(
        baseName: String,
        track: MKVTrack,
        preferences: ExtractionPreferences,
        disambiguator: String?
    ) -> String {
        let safeBase = safeBaseName(baseName)
        let ext = effectiveTrackExtension(for: track, preferences: preferences)

        var stem = "\(safeBase)_track\(track.id)"
        if preferences.includeTrackNameInFilenames,
           let rawTrackName = track.trackName {
            let safeTrackName = sanitize(rawTrackName)
            if !safeTrackName.isEmpty {
                stem += "_\(safeTrackName)"
            }
        }
        if let disambiguator {
            let safeDisambiguator = sanitize(disambiguator)
            if !safeDisambiguator.isEmpty {
                stem += "_\(safeDisambiguator)"
            }
        }

        var components = [stem]
        if let lang = resolvedLanguageCode(for: track, format: preferences.languageCodeFormat) {
            components.append(lang)
        }
        if preferences.appendForcedTag && track.isForced {
            components.append(forcedTag)
        }
        components.append(ext)
        return components.joined(separator: ".")
    }

    private static func mediaServerTrackFilename(
        baseName: String,
        track: MKVTrack,
        preferences: ExtractionPreferences,
        disambiguator: String?
    ) -> String {
        let safeBase = safeBaseName(baseName)
        let ext = effectiveTrackExtension(for: track, preferences: preferences)

        var stem = safeBase
        if preferences.includeTrackNameInFilenames,
           let rawTrackName = track.trackName {
            let safeTrackName = sanitize(rawTrackName)
            if !safeTrackName.isEmpty {
                stem += "_\(safeTrackName)"
            }
        }
        if let disambiguator {
            let safeDisambiguator = sanitize(disambiguator)
            if !safeDisambiguator.isEmpty {
                stem += "_\(safeDisambiguator)"
            }
        }

        let lang = resolvedLanguageCode(for: track, format: preferences.languageCodeFormat)
        var components = [stem]
        if let lang {
            components.append(lang)
        }
        if let sdhTag = resolvedMediaServerSDHTag(for: track, preferences: preferences, resolvedLanguage: lang) {
            components.append(sdhTag)
        }
        if preferences.includeCommentaryTag && track.isCommentary {
            components.append(commentaryTag)
        }
        if preferences.appendForcedTag && track.isForced {
            components.append(forcedTag)
        }
        if preferences.includeDefaultTag && track.isDefault {
            components.append(defaultTag)
        }
        components.append(ext)
        return components.joined(separator: ".")
    }

    // MARK: - Custom Filename Template Engine (v1.2.0)

    private static let templateSeparators: Set<Character> = ["_", ".", "-", " "]
    private static let templateContainmentDirectory = URL(
        fileURLWithPath: "/reinviska-template-containment",
        isDirectory: true
    )

    private enum TemplateToken: String {
        case base
        case id
        case type
        case typeIndex
        case lang
        case name
        case codec
        case forced
        case sdh
        case commentary
        case `default`
        case ext
    }

    private enum TemplateSegment {
        case literal(String)
        case token(TemplateToken)
    }

    private enum TemplateAtom {
        case value(String, isExt: Bool)
        case anchor(String)
        case separator(String)
        case emptyConditional

        var renderedText: String {
            switch self {
            case .value(let text, _), .anchor(let text), .separator(let text):
                text
            case .emptyConditional:
                ""
            }
        }

        var isExtValue: Bool {
            if case .value(_, let isExt) = self { return isExt }
            return false
        }

        var isNonExtContent: Bool {
            switch self {
            case .value(_, let isExt):
                !isExt
            case .anchor:
                true
            case .separator, .emptyConditional:
                false
            }
        }

        var isWhitespaceOnlySeparator: Bool {
            if case .separator(let text) = self {
                return text.allSatisfy(\.isWhitespace)
            }
            return false
        }
    }

    /// Renders a custom filename template containing tokens (`{base}`, `{id}`, `{type}`, `{typeIndex}`,
    /// `{lang}`, `{name}`, `{codec}`, `{forced}`, `{sdh}`, `{commentary}`, `{default}`, `{ext}`),
    /// collapsing redundant separators around empty conditional tokens without mangling `{base}`,
    /// auto-appending `.<ext>` only when `{ext}` is omitted, and enforcing `sanitize` + `containedOutputURL`.
    public static func renderCustomTemplate(
        template: String,
        baseName: String,
        track: MKVTrack,
        preferences: ExtractionPreferences,
        disambiguator: String? = nil
    ) -> String {
        let safeBase = safeBaseName(baseName)
        let rawExt = sanitize(effectiveTrackExtension(for: track, preferences: preferences))
        let ext = rawExt.isEmpty ? "bin" : rawExt
        let safeDisambiguator = disambiguator.map(sanitize).flatMap { $0.isEmpty ? nil : $0 }

        let segments = parseTemplate(template)
        let lang = resolvedLanguageCode(for: track, format: preferences.languageCodeFormat)
        let trackName = track.trackName.map(sanitize).flatMap { $0.isEmpty ? nil : $0 }
        let cleanCodec = sanitize(track.normalizedCodecLabel)

        var atoms: [TemplateAtom] = []
        atoms.reserveCapacity(segments.count * 2)

        for segment in segments {
            switch segment {
            case .literal(let rawLiteral):
                appendLiteralAtoms(sanitizeTemplateLiteral(rawLiteral), to: &atoms)
            case .token(let token):
                switch token {
                case .base:
                    atoms.append(.value(safeBase, isExt: false))
                case .id:
                    atoms.append(.value("\(track.id)", isExt: false))
                case .type:
                    atoms.append(.value(track.type.rawValue, isExt: false))
                case .typeIndex:
                    atoms.append(.value("\(track.typeIndex)", isExt: false))
                case .codec:
                    atoms.append(cleanCodec.isEmpty ? .emptyConditional : .value(cleanCodec, isExt: false))
                case .ext:
                    atoms.append(.value(ext, isExt: true))
                case .lang:
                    atoms.append(lang.map { .value($0, isExt: false) } ?? .emptyConditional)
                case .name:
                    atoms.append(trackName.map { .value($0, isExt: false) } ?? .emptyConditional)
                case .forced:
                    atoms.append(track.isForced ? .value(forcedTag, isExt: false) : .emptyConditional)
                case .sdh:
                    atoms.append(
                        track.isHearingImpaired
                            ? .value(MediaServerSDHTagStyle.sdh.rawValue, isExt: false)
                            : .emptyConditional
                    )
                case .commentary:
                    atoms.append(track.isCommentary ? .value(commentaryTag, isExt: false) : .emptyConditional)
                case .default:
                    atoms.append(track.isDefault ? .value(defaultTag, isExt: false) : .emptyConditional)
                }
            }
        }

        var collapsed = collapseTemplateAtoms(atoms)
        let hasExtAtom = collapsed.contains(where: \.isExtValue)

        let candidate: String
        if !hasExtAtom {
            // Avoid double dot (e.g. `Movie..srt`) if a template ends with a literal dot separator and omits `{ext}`.
            if case .separator(let trailingSep) = collapsed.last {
                let trimmedDots = String(trailingSep.reversed().drop(while: { $0 == "." }).reversed())
                if trimmedDots.isEmpty {
                    collapsed.removeLast()
                } else if trimmedDots != trailingSep {
                    collapsed[collapsed.count - 1] = .separator(trimmedDots)
                }
            }
            var stem = sanitize(collapsed.map(\.renderedText).joined())
            if stem.isEmpty {
                stem = safeBase
            }
            if let safeDisambiguator {
                stem += "_\(safeDisambiguator)"
            }
            candidate = "\(stem).\(ext)"
        } else {
            let hasNonExtContent = collapsed.contains(where: \.isNonExtContent)
            if !hasNonExtContent {
                var stem = safeBase
                if let safeDisambiguator {
                    stem += "_\(safeDisambiguator)"
                }
                candidate = "\(stem).\(ext)"
            } else {
                // Trim trailing whitespace-only separators so we can detect trailing `{ext}`.
                while let last = collapsed.last, last.isWhitespaceOnlySeparator {
                    collapsed.removeLast()
                }
                if let last = collapsed.last, last.isExtValue {
                    if let safeDisambiguator,
                       let insertAfterIndex = collapsed.dropLast().lastIndex(where: \.isNonExtContent) {
                        collapsed.insert(.value("_\(safeDisambiguator)", isExt: false), at: insertAfterIndex + 1)
                    }
                    candidate = collapsed.map(\.renderedText).joined()
                } else {
                    var rendered = sanitize(collapsed.map(\.renderedText).joined())
                    if let safeDisambiguator {
                        rendered += "_\(safeDisambiguator)"
                    }
                    candidate = rendered
                }
            }
        }

        let fallbackStem = safeDisambiguator.map { "\(safeBase)_\($0)" } ?? "\(safeBase)_track\(track.id)"
        let fallbackName = "\(fallbackStem).\(ext)"
        let cleaned = sanitize(candidate)

        let dotSafe: String
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            dotSafe = fallbackName
        } else if hasLeadingDot(cleaned) {
            let stripped = droppingLeadingDots(cleaned)
            dotSafe = stripped.isEmpty ? fallbackName : "_\(stripped)"
        } else {
            dotSafe = cleaned
        }

        // A template may place {ext} inside its stem. A wrapped file still needs a playable suffix, and
        // mkvextract replaces the last extension of paired outputs (VobSub), so those must end in `ext` too.
        let needsExtensionSuffix = !CodecExtensionMapper.mapping(for: track).companionExtensions.isEmpty
            || StreamContainerWrapper.targetExtension(
                forCodecID: track.codecID, enabled: preferences.wrapRawStreamsInPlayableContainer
            ) != nil
        let suffix = needsExtensionSuffix && !dotSafe.hasSuffix(".\(ext)") ? ".\(ext)" : ""
        return containedOutputURL(
            in: templateContainmentDirectory,
            fileName: dotSafe + suffix,
            fallbackFileName: fallbackName
        ).lastPathComponent
    }

    private static func parseTemplate(_ template: String) -> [TemplateSegment] {
        var segments: [TemplateSegment] = []
        var literalBuffer = ""
        var index = template.startIndex

        while index < template.endIndex {
            if template[index] == "{" {
                let afterOpen = template.index(after: index)
                var scan = afterOpen
                var closingIndex: String.Index?
                while scan < template.endIndex {
                    let ch = template[scan]
                    if ch == "}" {
                        closingIndex = scan
                        break
                    }
                    if ch == "{" {
                        break
                    }
                    scan = template.index(after: scan)
                }

                if let close = closingIndex,
                   let token = TemplateToken(rawValue: String(template[afterOpen..<close])) {
                    if !literalBuffer.isEmpty {
                        segments.append(.literal(literalBuffer))
                        literalBuffer = ""
                    }
                    segments.append(.token(token))
                    index = template.index(after: close)
                    continue
                }
            }

            literalBuffer.append(template[index])
            index = template.index(after: index)
        }

        if !literalBuffer.isEmpty {
            segments.append(.literal(literalBuffer))
        }
        return segments
    }

    /// Sanitizes template literal text at the scalar level while keeping spaces intact so
    /// separators like `" - "` survive until final assembly.
    private static func sanitizeTemplateLiteral(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for scalar in raw.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) {
                continue
            }
            if scalar == slashScalar || scalar == colonScalar || scalar == backslashScalar {
                scalars.append(underscoreScalar)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private static func appendLiteralAtoms(_ text: String, to atoms: inout [TemplateAtom]) {
        guard !text.isEmpty else { return }
        var current = ""
        var currentIsSep: Bool?

        for ch in text {
            let isSep = templateSeparators.contains(ch)
            if let active = currentIsSep, active != isSep {
                atoms.append(active ? .separator(current) : .anchor(current))
                current = ""
            }
            current.append(ch)
            currentIsSep = isSep
        }

        if let active = currentIsSep, !current.isEmpty {
            atoms.append(active ? .separator(current) : .anchor(current))
        }
    }

    private static func collapseTemplateAtoms(_ atoms: [TemplateAtom]) -> [TemplateAtom] {
        var result: [TemplateAtom] = []
        result.reserveCapacity(atoms.count)

        var i = 0
        while i < atoms.count {
            switch atoms[i] {
            case .value, .anchor:
                result.append(atoms[i])
                i += 1
            case .separator, .emptyConditional:
                var j = i
                var hasEmpty = false
                while j < atoms.count {
                    switch atoms[j] {
                    case .separator:
                        j += 1
                    case .emptyConditional:
                        hasEmpty = true
                        j += 1
                    case .value, .anchor:
                        break
                    }
                    if j < atoms.count {
                        if case .value = atoms[j] { break }
                        if case .anchor = atoms[j] { break }
                    }
                }

                let run = atoms[i..<j]
                if !hasEmpty {
                    result.append(contentsOf: run)
                } else {
                    let hasLeftAnchor = !result.isEmpty
                    let hasRightAnchor = j < atoms.count
                    if hasLeftAnchor && hasRightAnchor {
                        // Prefer the separator after the last empty conditional (introducing the surviving right token);
                        // fall back to the separator before the first empty conditional if none follows.
                        var afterText = ""
                        if let lastEmptyIdx = run.lastIndex(where: {
                            if case .emptyConditional = $0 { return true }
                            return false
                        }) {
                            var cursor = run.index(after: lastEmptyIdx)
                            while cursor < run.endIndex {
                                if case .separator(let sep) = run[cursor] {
                                    afterText += sep
                                }
                                cursor = run.index(after: cursor)
                            }
                        }

                        if !afterText.isEmpty {
                            result.append(.separator(collapseConsecutiveSeparators(afterText)))
                        } else {
                            var beforeText = ""
                            for atom in run {
                                if case .emptyConditional = atom { break }
                                if case .separator(let sep) = atom {
                                    beforeText += sep
                                }
                            }
                            if !beforeText.isEmpty {
                                result.append(.separator(collapseConsecutiveSeparators(beforeText)))
                            }
                        }
                    }
                }
                i = j
            }
        }

        return result
    }

    private static func collapseConsecutiveSeparators(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        var previous: Character?
        for ch in text {
            if ch == previous && templateSeparators.contains(ch) {
                continue
            }
            output.append(ch)
            previous = ch
        }
        return output
    }

    // MARK: - Settings Live Preview Helpers

    /// Representative sample tracks for Settings filename previews.
    public static let previewBaseName = "Episode_01"

    /// Default/forced subtitle sample track (`Episode_01_track3.eng.forced.ass` with defaults).
    public static let previewTrack = MKVTrack(
        id: 3,
        type: .subtitles,
        typeIndex: 2,
        codec: "SubStationAlpha",
        codecID: "S_TEXT/ASS",
        trackName: "Signs & Songs",
        language: "eng",
        languageIETF: "en-US",
        isDefault: true,
        isForced: true
    )

    /// Hearing-impaired (SDH) subtitle sample track for Media Server & Custom Template previews.
    public static let previewSDHTrack = MKVTrack(
        id: 4,
        type: .subtitles,
        typeIndex: 3,
        codec: "SubRip/SRT",
        codecID: "S_TEXT/UTF8",
        trackName: "English SDH",
        language: "eng",
        languageIETF: "en-US",
        isHearingImpaired: true
    )

    /// Commentary audio sample track for Media Server & Custom Template previews.
    public static let previewCommentaryTrack = MKVTrack(
        id: 2,
        type: .audio,
        typeIndex: 2,
        codec: "AAC",
        codecID: "A_AAC",
        trackName: "Director Commentary",
        language: "eng",
        languageIETF: "en-US",
        isCommentary: true
    )

    /// Representative forced subtitle filename for the Settings live preview
    /// (`Episode_01_track3.eng.forced.ass` with default preferences).
    public static func previewTrackFilename(preferences: ExtractionPreferences) -> String {
        previewTrackFilename(preferences: preferences, track: previewTrack)
    }

    /// Live preview filename for an explicit sample track (e.g., `previewSDHTrack`, `previewCommentaryTrack`).
    public static func previewTrackFilename(
        preferences: ExtractionPreferences,
        track: MKVTrack
    ) -> String {
        trackFilename(baseName: previewBaseName, track: track, preferences: preferences)
    }

    /// `previewTrackFilename(preferences:)` prefixed with the per-file subfolder
    /// (`Episode_01/…`) when `createSubfolderPerFile` is on.
    public static func previewRelativeOutputPath(preferences: ExtractionPreferences) -> String {
        previewRelativeOutputPath(preferences: preferences, track: previewTrack)
    }

    /// `previewTrackFilename(preferences:track:)` prefixed with the per-file subfolder when enabled.
    public static func previewRelativeOutputPath(
        preferences: ExtractionPreferences,
        track: MKVTrack
    ) -> String {
        let fileName = previewTrackFilename(preferences: preferences, track: track)
        guard preferences.createSubfolderPerFile else { return fileName }
        return "\(safeBaseName(previewBaseName))/\(fileName)"
    }

    /// Directory that receives every output of one source file: `outputDirectory` itself, or
    /// `<outputDirectory>/<safeBaseName(baseName)>/` when `createSubfolderPerFile` is on.
    /// The folder name goes through Unicode scalar sanitization, dotfile neutralization, and
    /// `containedOutputURL`, so it is always a direct child of `outputDirectory`.
    public static func perFileOutputDirectory(
        outputDirectory: URL,
        baseName: String,
        preferences: ExtractionPreferences
    ) -> URL {
        let baseDir = URL(fileURLWithPath: outputDirectory.path, isDirectory: true).standardizedFileURL
        guard preferences.createSubfolderPerFile else { return baseDir }

        let contained = containedOutputURL(
            in: baseDir,
            fileName: safeBaseName(baseName),
            fallbackFileName: "output"
        )
        return URL(fileURLWithPath: contained.path, isDirectory: true).standardizedFileURL
    }

    public static func chaptersFilename(baseName: String, format: ChapterFormat) -> String {
        "\(safeBaseName(baseName))_chapters.\(format.fileExtension)"
    }

    /// Format-aware chapter filename honoring `exportFormat` when set to a non-XML conversion target
    /// while keeping legacy `ChapterFormat` (`.xml` / `.ogmSimple`) behavior intact when `exportFormat == .xml`.
    public static func chaptersFilename(
        baseName: String,
        format: ChapterFormat,
        exportFormat: ChapterExportFormat
    ) -> String {
        if exportFormat != .xml {
            return chaptersFilename(baseName: baseName, exportFormat: exportFormat)
        }
        return chaptersFilename(baseName: baseName, format: format)
    }

    /// Chapter filename for a `ChapterExportFormat` (`.xml`, `.ffmetadata`, `.txt`, `.json`, `.cue`).
    public static func chaptersFilename(
        baseName: String,
        exportFormat: ChapterExportFormat
    ) -> String {
        "\(safeBaseName(baseName))_chapters.\(ChapterConverter.fileExtension(for: exportFormat))"
    }

    public static func tagsFilename(baseName: String) -> String {
        "\(safeBaseName(baseName))_tags.xml"
    }

    public static func cuesheetFilename(baseName: String) -> String {
        "\(safeBaseName(baseName))_cuesheet.cue"
    }

    public static func timecodesFilename(baseName: String, trackID: Int) -> String {
        "\(safeBaseName(baseName))_track\(trackID)_timestamps.txt"
    }

    public static func cuesFilename(baseName: String, trackID: Int) -> String {
        "\(safeBaseName(baseName))_track\(trackID)_cues.cue"
    }

    public static func attachmentFilename(for attachment: MKVAttachment) -> String {
        let sanitized = sanitize(attachment.fileName)
        if sanitized.isEmpty || sanitized == "." || sanitized == ".." {
            return "attachment_\(attachment.id)"
        }
        if hasLeadingDot(sanitized) {
            let stripped = droppingLeadingDots(sanitized)
            if stripped.isEmpty {
                return "attachment_\(attachment.id)"
            }
            return "_\(stripped)"
        }
        return sanitized
    }

    /// Verifies that joining `fileName` onto `directory` produces a single direct child strictly
    /// inside `directory` (no traversal, no hidden dotfiles, no embedded `/` or null bytes).
    /// Falls back to a safe generated filename in `directory` if containment fails.
    public static func containedOutputURL(
        in directory: URL,
        fileName: String,
        fallbackFileName: String
    ) -> URL {
        let expectedDir = URL(fileURLWithPath: directory.path, isDirectory: true).standardizedFileURL

        func isValidSingleChild(_ candidate: URL, expectedName: String) -> Bool {
            let standardized = candidate.standardizedFileURL
            let name = standardized.lastPathComponent
            guard !name.isEmpty,
                  name == expectedName,
                  name != ".",
                  name != "..",
                  !hasLeadingDot(name),
                  !name.unicodeScalars.contains(slashScalar),
                  !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                return false
            }
            return standardized.deletingLastPathComponent() == expectedDir
        }

        if !fileName.isEmpty,
           !hasLeadingDot(fileName),
           fileName != ".",
           fileName != "..",
           !fileName.unicodeScalars.contains(slashScalar),
           !fileName.unicodeScalars.contains(backslashScalar),
           !fileName.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            let primary = expectedDir.appendingPathComponent(fileName, isDirectory: false)
            if isValidSingleChild(primary, expectedName: fileName) {
                return primary.standardizedFileURL
            }
        }

        let fallback = safeBaseName(fallbackFileName, fallback: "output")
        return expectedDir.appendingPathComponent(fallback, isDirectory: false).standardizedFileURL
    }

    public static func attachmentOutputURL(
        outputDirectory: URL,
        attachment: MKVAttachment,
        extractToFontsFolder: Bool
    ) -> URL {
        let baseDir = URL(fileURLWithPath: outputDirectory.path, isDirectory: true).standardizedFileURL
        let targetDir = extractToFontsFolder
            ? baseDir.appendingPathComponent("Fonts", isDirectory: true)
            : baseDir
        return containedOutputURL(
            in: targetDir,
            fileName: attachmentFilename(for: attachment),
            fallbackFileName: "attachment_\(attachment.id)"
        )
    }

    /// Returns a collision-free output URL by appending ` (1)`, ` (2)`, ... before the extension
    /// when `targetURL` already exists on disk or is already in `reservedPaths`.
    public static func uniqueOutputURL(
        for targetURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        reservedPaths: inout Set<String>
    ) -> URL {
        let unique = uniqueOutputURL(for: targetURL) { fileExists($0) || reservedPaths.contains($0.path) }
        reservedPaths.insert(unique.path)
        return unique
    }

    static func uniqueOutputURL(for targetURL: URL, isTaken: (URL) -> Bool) -> URL {
        let standardizedTarget = targetURL.standardizedFileURL
        if !isTaken(standardizedTarget) {
            return standardizedTarget
        }

        let directory = standardizedTarget.deletingLastPathComponent()
        let ext = standardizedTarget.pathExtension
        let stem = standardizedTarget.deletingPathExtension().lastPathComponent

        var counter = 1
        while true {
            let candidateName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName, isDirectory: false).standardizedFileURL
            if !isTaken(candidateURL) {
                return candidateURL
            }
            counter += 1
        }
    }
}
