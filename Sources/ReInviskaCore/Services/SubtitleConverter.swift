import Foundation

/// A single timed text subtitle cue with millisecond start/end bounds and normalized text.
public struct SubtitleCue: Equatable, Hashable, Sendable {
    public let startMilliseconds: Int
    public let endMilliseconds: Int
    public let text: String

    public init(
        startMilliseconds: Int,
        endMilliseconds: Int,
        text: String
    ) {
        self.startMilliseconds = startMilliseconds
        self.endMilliseconds = endMilliseconds
        self.text = text
    }
}

/// Supported text subtitle input formats for pure-Swift conversion.
public enum SubtitleSourceFormat: String, Equatable, Hashable, Sendable, CaseIterable {
    case srt
    case webVTT
    case ass
    case ssa

    public init?(fileExtension: String) {
        var normalized = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.hasPrefix(".") {
            normalized.removeFirst()
        }
        switch normalized {
        case "srt": self = .srt
        case "vtt": self = .webVTT
        case "ass": self = .ass
        case "ssa": self = .ssa
        default: return nil
        }
    }
}

public enum SubtitleConverterError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedSourceFormat(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSourceFormat(let ext):
            "Subtitle conversion is not supported for '.\(ext)' tracks."
        }
    }
}

/// Pure Foundation text subtitle parser and converter supporting SRT, WebVTT, ASS, and SSA.
public enum SubtitleConverter: Sendable {
    /// Returns the converted file extension (`"srt"` or `"vtt"`) when `sourceExtension` is a supported
    /// text subtitle format and differs from `conversionFormat`; returns `nil` (no conversion) for
    /// `.original`, non-text/bitmap formats (`sup`, `sub`, `dvbsub`, `textst`, `usf`, `ogg`, etc.),
    /// and same-format pairs (`srt` → `.srt`, `vtt` → `.webVTT`).
    public static func targetExtension(
        forSourceExtension sourceExtension: String,
        conversionFormat: SubtitleConversionFormat
    ) -> String? {
        guard conversionFormat != .original else { return nil }
        guard let source = SubtitleSourceFormat(fileExtension: sourceExtension) else {
            return nil
        }
        switch (source, conversionFormat) {
        case (.srt, .srt), (.webVTT, .webVTT):
            return nil
        case (_, .srt):
            return "srt"
        case (_, .webVTT):
            return "vtt"
        case (_, .original):
            return nil
        }
    }

    /// Returns the converted file extension for a track, restricting conversion strictly to subtitle tracks.
    public static func targetExtension(
        for track: MKVTrack,
        conversionFormat: SubtitleConversionFormat
    ) -> String? {
        guard track.type == .subtitles else { return nil }
        let sourceExt = CodecExtensionMapper.fileExtension(for: track)
        return targetExtension(forSourceExtension: sourceExt, conversionFormat: conversionFormat)
    }

    /// Converts raw subtitle file bytes (handling UTF-8 with/without BOM and UTF-16 LE/BE with BOM)
    /// from `sourceFormat` into `targetFormat`.
    public static func convert(
        data: Data,
        from sourceFormat: SubtitleSourceFormat,
        to targetFormat: SubtitleConversionFormat
    ) -> String {
        let decoded = ASSFontAnalyzer.decodeText(from: data)
        return convert(text: decoded, from: sourceFormat, to: targetFormat)
    }

    /// Converts subtitle text from `sourceFormat` into `targetFormat`.
    public static func convert(
        text: String,
        from sourceFormat: SubtitleSourceFormat,
        to targetFormat: SubtitleConversionFormat
    ) -> String {
        switch targetFormat {
        case .original:
            return ASSFontAnalyzer.normalizeLineEndings(ASSFontAnalyzer.strippingLeadingBOM(text))
        case .srt:
            let cues = parseCues(from: text, format: sourceFormat)
            return renderSRT(cues)
        case .webVTT:
            let cues = parseCues(from: text, format: sourceFormat)
            return renderWebVTT(cues)
        }
    }

    /// Parses subtitle text in `format` into normalized `SubtitleCue` entries.
    public static func parseCues(from text: String, format: SubtitleSourceFormat) -> [SubtitleCue] {
        switch format {
        case .srt:
            return parseSRT(text)
        case .webVTT:
            return parseWebVTT(text)
        case .ass, .ssa:
            return parseASS(text)
        }
    }

    // MARK: - SRT Parsing & Rendering

    /// Parses SubRip (`.srt`) text into `SubtitleCue` values, preserving multiline cue text.
    public static func parseSRT(_ text: String) -> [SubtitleCue] {
        let normalized = ASSFontAnalyzer.normalizeLineEndings(ASSFontAnalyzer.strippingLeadingBOM(text))
        let blocks = splitBlankLineBlocks(normalized)
        var cues: [SubtitleCue] = []
        cues.reserveCapacity(blocks.count)

        for block in blocks {
            guard let timingIdx = block.firstIndex(where: { $0.contains("-->") }),
                  let (startMs, endMs) = parseArrowTimingLine(block[timingIdx]) else {
                continue
            }
            let payloadLines = block[(timingIdx + 1)...]
            let body = payloadLines.joined(separator: "\n")
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            cues.append(SubtitleCue(startMilliseconds: startMs, endMilliseconds: endMs, text: body))
        }

        return cues
    }

    /// Renders cues to SubRip (`.srt`) format, renumbering `1, 2, 3...` with `HH:MM:SS,mmm` timestamps.
    public static func renderSRT(_ cues: [SubtitleCue]) -> String {
        guard !cues.isEmpty else { return "" }
        var blocks: [String] = []
        blocks.reserveCapacity(cues.count)

        for (index, cue) in cues.enumerated() {
            let start = formatTimestamp(milliseconds: cue.startMilliseconds, decimalSeparator: ",")
            let end = formatTimestamp(milliseconds: cue.endMilliseconds, decimalSeparator: ",")
            blocks.append("\(index + 1)\n\(start) --> \(end)\n\(cue.text)")
        }

        return blocks.joined(separator: "\n\n") + "\n"
    }

    // MARK: - WebVTT Parsing & Rendering

    /// Parses WebVTT (`.vtt`) text into `SubtitleCue` values:
    /// strips the `WEBVTT` header (with optional title/metadata), skips `NOTE`/`STYLE`/`REGION` blocks,
    /// strips inline cue settings, and expands `MM:SS.mmm` timestamps cleanly.
    public static func parseWebVTT(_ text: String) -> [SubtitleCue] {
        let normalized = ASSFontAnalyzer.normalizeLineEndings(ASSFontAnalyzer.strippingLeadingBOM(text))
        let blocks = splitBlankLineBlocks(normalized)
        var cues: [SubtitleCue] = []
        cues.reserveCapacity(blocks.count)

        for (blockIndex, block) in blocks.enumerated() {
            guard let firstLine = block.first else { continue }
            let trimmedFirst = firstLine.trimmingCharacters(in: .whitespaces)

            // Skip WEBVTT header block (including optional header title and key:value metadata lines).
            if blockIndex == 0 && (trimmedFirst == "WEBVTT" || trimmedFirst.hasPrefix("WEBVTT ") || trimmedFirst.hasPrefix("WEBVTT\t")) {
                continue
            }

            // Skip NOTE, STYLE, and REGION blocks.
            if isWebVTTIgnoredBlockHeader(trimmedFirst) {
                continue
            }

            guard let timingIdx = block.firstIndex(where: { $0.contains("-->") }),
                  let (startMs, endMs) = parseArrowTimingLine(block[timingIdx]) else {
                continue
            }

            let payloadLines = block[(timingIdx + 1)...]
            let body = payloadLines.joined(separator: "\n")
            guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                continue
            }
            cues.append(SubtitleCue(startMilliseconds: startMs, endMilliseconds: endMs, text: body))
        }

        return cues
    }

    /// Renders cues to WebVTT (`.vtt`) format with `WEBVTT\n\n` header and `HH:MM:SS.mmm` timestamps.
    public static func renderWebVTT(_ cues: [SubtitleCue]) -> String {
        guard !cues.isEmpty else { return "WEBVTT\n\n" }
        var blocks: [String] = []
        blocks.reserveCapacity(cues.count)

        for cue in cues {
            let start = formatTimestamp(milliseconds: cue.startMilliseconds, decimalSeparator: ".")
            let end = formatTimestamp(milliseconds: cue.endMilliseconds, decimalSeparator: ".")
            blocks.append("\(start) --> \(end)\n\(cue.text)")
        }

        return "WEBVTT\n\n" + blocks.joined(separator: "\n\n") + "\n"
    }

    // MARK: - ASS / SSA Parsing

    /// Parses ASS / SSA `[Events]` `Dialogue:` lines into chronologically sorted `SubtitleCue` entries
    /// (stable sort preserving source order for equal start times).
    /// Skips `Comment:` lines, skips `\p1`..`\pN` drawing content, strips `{...}` override blocks,
    /// converts `\N`/`\n` to `\n` and `\h` to space, and drops empty cues.
    public static func parseASS(_ text: String) -> [SubtitleCue] {
        let normalized = ASSFontAnalyzer.normalizeLineEndings(ASSFontAnalyzer.strippingLeadingBOM(text))
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)

        var inEvents = false
        var formatCount = 10
        var startIndex: Int? = 1
        var endIndex: Int? = 2
        var textIndex: Int? = 9

        var indexedCues: [(sourceOrder: Int, cue: SubtitleCue)] = []
        var nextOrder = 0

        for rawSubline in lines {
            let trimmed = String(rawSubline).trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix(";") else { continue }

            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                if trimmed.lowercased() == "[events]" {
                    inEvents = true
                    formatCount = 10
                    startIndex = 1
                    endIndex = 2
                    textIndex = 9
                } else {
                    inEvents = false
                }
                continue
            }

            guard inEvents else { continue }

            if let formatPayload = ASSFontAnalyzer.payloadAfterASCIIPrefix("Format:", in: trimmed) {
                let fields = formatPayload
                    .split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                formatCount = fields.count
                startIndex = fields.firstIndex(of: "start")
                endIndex = fields.firstIndex(of: "end")
                textIndex = fields.firstIndex(of: "text")
            } else if let dialoguePayload = ASSFontAnalyzer.payloadAfterASCIIPrefix("Dialogue:", in: trimmed) {
                guard let sIdx = startIndex, let eIdx = endIndex, let tIdx = textIndex else { continue }
                let splitLimit = formatCount > 0 ? max(formatCount - 1, 0) : max(sIdx, max(eIdx, tIdx))
                let fields = dialoguePayload.split(
                    separator: ",",
                    maxSplits: splitLimit,
                    omittingEmptySubsequences: false
                )
                guard fields.count > max(sIdx, max(eIdx, tIdx)) else { continue }

                guard let startMs = parseASSTimestamp(String(fields[sIdx])),
                      let endMs = parseASSTimestamp(String(fields[eIdx])) else {
                    continue
                }

                let cleanedText = cleanASSDialogueText(String(fields[tIdx]))
                guard !cleanedText.isEmpty else { continue }

                indexedCues.append((
                    sourceOrder: nextOrder,
                    cue: SubtitleCue(
                        startMilliseconds: startMs,
                        endMilliseconds: max(endMs, startMs),
                        text: cleanedText
                    )
                ))
                nextOrder += 1
            }
        }

        // Stable chronological sort preserving original order for equal start timestamps.
        return indexedCues
            .sorted { lhs, rhs in
                if lhs.cue.startMilliseconds != rhs.cue.startMilliseconds {
                    return lhs.cue.startMilliseconds < rhs.cue.startMilliseconds
                }
                return lhs.sourceOrder < rhs.sourceOrder
            }
            .map(\.cue)
    }

    // MARK: - Internal Helpers

    private static func splitBlankLineBlocks(_ text: String) -> [[String]] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [[String]] = []
        var current: [String] = []

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty {
                    blocks.append(current)
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty {
            blocks.append(current)
        }
        return blocks
    }

    private static func isWebVTTIgnoredBlockHeader(_ trimmedLine: String) -> Bool {
        for keyword in ["NOTE", "STYLE", "REGION"] {
            if trimmedLine == keyword
                || trimmedLine.hasPrefix("\(keyword) ")
                || trimmedLine.hasPrefix("\(keyword)\t") {
                return true
            }
        }
        return false
    }

    /// Parses an SRT or WebVTT timing line (`start --> end [settings...]`) into milliseconds.
    private static func parseArrowTimingLine(_ line: String) -> (Int, Int)? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let startToken = line[..<arrowRange.lowerBound].trimmingCharacters(in: .whitespaces)
        let rightSide = line[arrowRange.upperBound...].trimmingCharacters(in: .whitespaces)
        // Strip inline WebVTT cue settings (or trailing SRT coordinates) after the end timestamp.
        guard let endToken = rightSide.split(whereSeparator: \.isWhitespace).first.map(String.init),
              let startMs = parseSRTOrVTTTimestamp(startToken),
              let endMs = parseSRTOrVTTTimestamp(endToken) else {
            return nil
        }
        return (startMs, max(endMs, startMs))
    }

    /// Parses `HH:MM:SS,mmm`, `HH:MM:SS.mmm`, or WebVTT short form `MM:SS.mmm`.
    private static func parseSRTOrVTTTimestamp(_ raw: String) -> Int? {
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        let hours: Int
        let minutesStr: String
        let secondsPart: String

        if parts.count == 3 {
            guard let h = Int(parts[0]), h >= 0 else { return nil }
            hours = h
            minutesStr = String(parts[1])
            secondsPart = String(parts[2])
        } else if parts.count == 2 {
            hours = 0
            minutesStr = String(parts[0])
            secondsPart = String(parts[1])
        } else {
            return nil
        }

        guard let minutes = Int(minutesStr), minutes >= 0 else { return nil }
        let secParts = secondsPart.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "." || $0 == "," })
        guard secParts.count == 1 || secParts.count == 2,
              let seconds = Int(secParts[0]), seconds >= 0 else {
            return nil
        }

        let millis: Int
        if secParts.count == 2 {
            let frac = String(secParts[1])
            guard !frac.isEmpty, frac.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else {
                return nil
            }
            let truncated = String(frac.prefix(3))
            let padded = truncated + String(repeating: "0", count: max(0, 3 - truncated.count))
            guard let parsedMs = Int(padded) else { return nil }
            millis = parsedMs
        } else {
            millis = 0
        }

        return totalMilliseconds(hours: hours, minutes: minutes, seconds: seconds, millis: millis)
    }

    /// Parses ASS / SSA `H:MM:SS.cs` timestamps, converting centiseconds to milliseconds.
    private static func parseASSTimestamp(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let hours = Int(parts[0]), hours >= 0,
              let minutes = Int(parts[1]), minutes >= 0 else {
            return nil
        }

        let secParts = parts[2].split(omittingEmptySubsequences: false, whereSeparator: { $0 == "." || $0 == "," })
        guard secParts.count == 1 || secParts.count == 2,
              let seconds = Int(secParts[0]), seconds >= 0 else {
            return nil
        }

        let millis: Int
        if secParts.count == 2 {
            let frac = String(secParts[1])
            guard !frac.isEmpty, frac.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else {
                return nil
            }
            let truncated = String(frac.prefix(3))
            let padded = truncated + String(repeating: "0", count: max(0, 3 - truncated.count))
            guard let parsedMs = Int(padded) else { return nil }
            millis = parsedMs
        } else {
            millis = 0
        }

        return totalMilliseconds(hours: hours, minutes: minutes, seconds: seconds, millis: millis)
    }

    /// Rejects absurd components so the arithmetic cannot overflow on crafted timestamps.
    private static func totalMilliseconds(hours: Int, minutes: Int, seconds: Int, millis: Int) -> Int? {
        guard max(hours, minutes, seconds) <= 1_000_000 else { return nil }
        return ((hours * 3_600) + (minutes * 60) + seconds) * 1_000 + millis
    }

    /// Strips `{...}` override blocks and `\p1`..`\pN` drawing content, then translates ASS escapes
    /// (`\N` / `\n` → `\n`, `\h` → `" "`).
    private static func cleanASSDialogueText(_ text: String) -> String {
        var drawingMode = 0
        var visibleBuffer = ""
        visibleBuffer.reserveCapacity(text.count)

        var cursor = text.startIndex
        while cursor < text.endIndex {
            if let openBrace = text[cursor...].firstIndex(of: "{"),
               let closeBrace = text[text.index(after: openBrace)...].firstIndex(of: "}") {
                if drawingMode == 0 && cursor < openBrace {
                    visibleBuffer.append(contentsOf: text[cursor..<openBrace])
                }
                let block = text[text.index(after: openBrace)..<closeBrace]
                updateDrawingMode(from: block, drawingMode: &drawingMode)
                cursor = text.index(after: closeBrace)
            } else {
                if drawingMode == 0 {
                    visibleBuffer.append(contentsOf: text[cursor...])
                }
                break
            }
        }

        guard !visibleBuffer.isEmpty else { return "" }

        let translated = visibleBuffer
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")

        return translated.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func updateDrawingMode(from block: Substring, drawingMode: inout Int) {
        let parts = block.split(separator: "\\", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return }

        for rawTag in parts.dropFirst() {
            let tag = String(rawTag)
            guard tag.hasPrefix("p") else { continue }
            var param = String(tag.dropFirst(1)).trimmingCharacters(in: .whitespaces)
            while param.hasSuffix(")") && !param.contains("(") {
                param.removeLast()
                param = param.trimmingCharacters(in: .whitespaces)
            }
            if param.isEmpty {
                drawingMode = 0
            } else if isSignedASCIIInteger(param), let level = Int(param) {
                drawingMode = max(level, 0)
            }
        }
    }

    private static func isSignedASCIIInteger(_ value: String) -> Bool {
        var scalars = value.unicodeScalars[...]
        guard let first = scalars.first else { return false }
        if first == "+" || first == "-" {
            scalars = scalars.dropFirst()
        }
        guard !scalars.isEmpty else { return false }
        return scalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
    }

    private static func formatTimestamp(milliseconds: Int, decimalSeparator: String) -> String {
        let clamped = max(milliseconds, 0)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, seconds, decimalSeparator, millis)
    }
}
