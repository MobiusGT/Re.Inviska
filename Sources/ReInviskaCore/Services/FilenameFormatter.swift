import Foundation

public enum FilenameFormatter: Sendable {
    /// Sanitizes filename components by replacing `/` and `:` with `_` and stripping control characters.
    public static func sanitize(_ component: String) -> String {
        let strippedControls = component.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
        }
        let cleaned = String(String.UnicodeScalarView(strippedControls))
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
        let safeBase = sanitize(baseName)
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
        "\(sanitize(baseName))_chapters.\(format.fileExtension)"
    }

    public static func tagsFilename(baseName: String) -> String {
        "\(sanitize(baseName))_tags.xml"
    }

    public static func cuesheetFilename(baseName: String) -> String {
        "\(sanitize(baseName))_cuesheet.cue"
    }

    public static func timecodesFilename(baseName: String, trackID: Int) -> String {
        "\(sanitize(baseName))_track\(trackID)_timestamps.txt"
    }

    public static func cuesFilename(baseName: String, trackID: Int) -> String {
        "\(sanitize(baseName))_track\(trackID)_cues.cue"
    }

    public static func attachmentFilename(for attachment: MKVAttachment) -> String {
        let sanitized = sanitize(attachment.fileName)
        if sanitized.isEmpty || sanitized == "." || sanitized == ".." {
            return "attachment_\(attachment.id)"
        }
        return sanitized
    }

    public static func attachmentOutputURL(
        outputDirectory: URL,
        attachment: MKVAttachment,
        extractToFontsFolder: Bool
    ) -> URL {
        let targetDir = extractToFontsFolder
            ? outputDirectory.appendingPathComponent("Fonts", isDirectory: true)
            : outputDirectory
        return targetDir.appendingPathComponent(attachmentFilename(for: attachment), isDirectory: false)
    }

    /// Returns a collision-free output URL by appending ` (1)`, ` (2)`, ... before the extension
    /// when `targetURL` already exists on disk or is already in `reservedPaths`.
    public static func uniqueOutputURL(
        for targetURL: URL,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        reservedPaths: inout Set<String>
    ) -> URL {
        let canonicalOriginal = targetURL.standardizedFileURL.path
        if !fileExists(targetURL) && !reservedPaths.contains(canonicalOriginal) {
            reservedPaths.insert(canonicalOriginal)
            return targetURL
        }

        let directory = targetURL.deletingLastPathComponent()
        let ext = targetURL.pathExtension
        let stem = targetURL.deletingPathExtension().lastPathComponent

        var counter = 1
        while true {
            let candidateName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName, isDirectory: false)
            let canonicalCandidate = candidateURL.standardizedFileURL.path
            if !fileExists(candidateURL) && !reservedPaths.contains(canonicalCandidate) {
                reservedPaths.insert(canonicalCandidate)
                return candidateURL
            }
            counter += 1
        }
    }
}
