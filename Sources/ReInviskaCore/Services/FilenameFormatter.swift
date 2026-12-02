import Foundation

public enum FilenameFormatter: Sendable {
    private static let slashScalar = UnicodeScalar(0x2F)!      // "/"
    private static let colonScalar = UnicodeScalar(0x3A)!      // ":"
    private static let backslashScalar = UnicodeScalar(0x5C)!  // "\\"
    private static let underscoreScalar = UnicodeScalar(0x5F)! // "_"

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
        if cleaned.hasPrefix(".") {
            let stripped = cleaned.drop(while: { $0 == "." })
            return stripped.isEmpty ? fallback : "_\(stripped)"
        }
        return cleaned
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

    /// Inviska v11 format:
    /// `<baseName>_track<id>[_<sanitizedName>][.<lang>].<ext>`
    /// Language code always sits immediately before `.<ext>` and is omitted when `und` or empty.
    public static func trackFilename(
        baseName: String,
        track: MKVTrack,
        preferences: ExtractionPreferences
    ) -> String {
        let safeBase = safeBaseName(baseName)
        let ext = CodecExtensionMapper.fileExtension(for: track.codecID)

        var stem = "\(safeBase)_track\(track.id)"

        if preferences.includeTrackNameInFilenames,
           let rawTrackName = track.trackName {
            let safeTrackName = sanitize(rawTrackName)
            if !safeTrackName.isEmpty {
                stem += "_\(safeTrackName)"
            }
        }

        if let lang = resolvedLanguageCode(for: track, format: preferences.languageCodeFormat) {
            return "\(stem).\(lang).\(ext)"
        }

        return "\(stem).\(ext)"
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
        if sanitized.hasPrefix(".") {
            let stripped = sanitized.drop(while: { $0 == "." })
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
                  !name.hasPrefix("."),
                  !name.unicodeScalars.contains(slashScalar),
                  !name.unicodeScalars.contains(UnicodeScalar(0x00)!) else {
                return false
            }
            return standardized.deletingLastPathComponent() == expectedDir
        }

        if !fileName.isEmpty,
           !fileName.hasPrefix("."),
           fileName != ".",
           fileName != "..",
           !fileName.unicodeScalars.contains(slashScalar),
           !fileName.unicodeScalars.contains(backslashScalar),
           !fileName.unicodeScalars.contains(UnicodeScalar(0x00)!) {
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
        let standardizedTarget = targetURL.standardizedFileURL
        let canonicalOriginal = standardizedTarget.path
        if !fileExists(standardizedTarget) && !reservedPaths.contains(canonicalOriginal) {
            reservedPaths.insert(canonicalOriginal)
            return standardizedTarget
        }

        let directory = standardizedTarget.deletingLastPathComponent()
        let ext = standardizedTarget.pathExtension
        let stem = standardizedTarget.deletingPathExtension().lastPathComponent

        var counter = 1
        while true {
            let candidateName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName, isDirectory: false).standardizedFileURL
            let canonicalCandidate = candidateURL.path
            if !fileExists(candidateURL) && !reservedPaths.contains(canonicalCandidate) {
                reservedPaths.insert(canonicalCandidate)
                return candidateURL
            }
            counter += 1
        }
    }
}
