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

    public static func resolvedLanguageCode(
        for track: MKVTrack,
        format: LanguageCodeFormat
    ) -> String? {
        let candidate: String?
        switch format {
        case .iso639_2:
            candidate = track.language
        case .bcp47:
            if let ietf = track.languageIETF?.trimmingCharacters(in: .whitespacesAndNewlines), !ietf.isEmpty {
                candidate = ietf
            } else {
                candidate = track.language
            }
        }

        guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        if raw.lowercased() == "und" {
            return nil
        }

        let sanitized = sanitize(raw)
        return sanitized.isEmpty ? nil : sanitized
    }

    /// Suffix appended after the language code for forced tracks when `appendForcedTag` is on.
    public static let forcedTag = "forced"

    /// Track output filename for `preferences.filenameStyle`:
    /// - `.inviskaClassic` (Inviska v11): `<baseName>_track<id>[_<trackName>][_<disambiguator>][.<lang>][.forced].<ext>`
    /// - `.mediaServer`: `<baseName>[_<trackName>][_<disambiguator>][.<lang>][.forced].<ext>`
    ///
    /// The language code is omitted when `und` or empty; `.forced` is added only when
    /// `appendForcedTag` is on and the track is forced, and always sits right before `.<ext>`.
    /// `disambiguator` is set by `MKVExtractRunner.resolvePlan` when two tracks in one file
    /// would otherwise share a name.
    public static func trackFilename(
        baseName: String,
        track: MKVTrack,
        preferences: ExtractionPreferences,
        disambiguator: String? = nil
    ) -> String {
        let safeBase = safeBaseName(baseName)
        let ext = CodecExtensionMapper.fileExtension(for: track)

        var stem: String
        switch preferences.filenameStyle {
        case .inviskaClassic:
            stem = "\(safeBase)_track\(track.id)"
        case .mediaServer:
            stem = safeBase
        }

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

    /// Representative forced subtitle filename for the Settings live preview
    /// (`Episode_01_track3.eng.forced.ass` with default preferences).
    public static func previewTrackFilename(preferences: ExtractionPreferences) -> String {
        trackFilename(baseName: previewBaseName, track: previewTrack, preferences: preferences)
    }

    /// `previewTrackFilename(preferences:)` prefixed with the per-file subfolder
    /// (`Episode_01/…`) when `createSubfolderPerFile` is on.
    public static func previewRelativeOutputPath(preferences: ExtractionPreferences) -> String {
        let fileName = previewTrackFilename(preferences: preferences)
        guard preferences.createSubfolderPerFile else { return fileName }
        return "\(safeBaseName(previewBaseName))/\(fileName)"
    }

    private static let previewBaseName = "Episode_01"

    private static let previewTrack = MKVTrack(
        id: 3,
        type: .subtitles,
        typeIndex: 2,
        codec: "SubStationAlpha",
        codecID: "S_TEXT/ASS",
        trackName: "Signs & Songs",
        language: "eng",
        languageIETF: "en-US",
        isForced: true
    )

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
