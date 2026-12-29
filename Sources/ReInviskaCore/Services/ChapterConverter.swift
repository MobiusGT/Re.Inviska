import Foundation

/// A single Matroska chapter atom extracted from XML chapters.
public struct MatroskaChapter: Equatable, Hashable, Sendable {
    public let startNanoseconds: Int64
    public let endNanoseconds: Int64?
    public let title: String

    public init(
        startNanoseconds: Int64,
        endNanoseconds: Int64? = nil,
        title: String
    ) {
        self.startNanoseconds = startNanoseconds
        self.endNanoseconds = endNanoseconds
        self.title = title
    }

    public var startSeconds: Double {
        Double(startNanoseconds) / 1_000_000_000.0
    }
}

public enum ChapterConverterError: Error, LocalizedError, Equatable, Sendable {
    case invalidXML(String)
    case encodingFailed

    public var errorDescription: String? {
        switch self {
        case .invalidXML(let detail):
            "Invalid Matroska chapter XML: \(detail)"
        case .encodingFailed:
            "Failed to encode converted chapters as UTF-8."
        }
    }
}

/// Pure Foundation Matroska XML chapter parser and multi-format exporter
/// (`.xml`, `.ffmetadata`, `.youtubeTimestamps`, `.podcastJSON`, `.cue`).
public enum ChapterConverter: Sendable {
    /// Target output file extension for each `ChapterExportFormat`.
    public static func fileExtension(for format: ChapterExportFormat) -> String {
        switch format {
        case .xml: "xml"
        case .ffmetadata: "ffmetadata"
        case .youtubeTimestamps: "txt"
        case .podcastJSON: "json"
        case .cue: "cue"
        }
    }

    /// Parses Matroska XML chapter data into chronologically sorted `MatroskaChapter` entries,
    /// flattening nested `<ChapterAtom>` elements while preserving document order for equal start times.
    public static func parseMatroskaXML(_ data: Data) throws -> [MatroskaChapter] {
        guard !data.isEmpty else {
            throw ChapterConverterError.invalidXML("Input data is empty.")
        }

        let delegate = MatroskaChapterXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate

        let parsed = parser.parse()
        if !parsed {
            let reason = delegate.parseErrorMessage
                ?? parser.parserError?.localizedDescription
                ?? "XML parser failed."
            throw ChapterConverterError.invalidXML(reason)
        }
        guard delegate.sawChaptersRoot else {
            throw ChapterConverterError.invalidXML("Missing <Chapters> root element.")
        }

        return delegate.collectedAtoms
            .sorted { lhs, rhs in
                if lhs.chapter.startNanoseconds != rhs.chapter.startNanoseconds {
                    return lhs.chapter.startNanoseconds < rhs.chapter.startNanoseconds
                }
                return lhs.documentOrder < rhs.documentOrder
            }
            .map(\.chapter)
    }

    /// Parses a Matroska XML chapter string into chronologically sorted `MatroskaChapter` entries.
    public static func parseMatroskaXML(_ xmlString: String) throws -> [MatroskaChapter] {
        guard let data = xmlString.data(using: .utf8) else {
            throw ChapterConverterError.invalidXML("Unable to encode XML string as UTF-8.")
        }
        return try parseMatroskaXML(data)
    }

    /// Parses Matroska XML chapter data and renders it into `format`.
    public static func convert(
        xmlData: Data,
        to format: ChapterExportFormat,
        sourceFileName: String = "media.mkv"
    ) throws -> String {
        let chapters = try parseMatroskaXML(xmlData)
        if format == .xml {
            return ASSFontAnalyzer.decodeText(from: xmlData)
        }
        return try render(chapters, format: format, sourceFileName: sourceFileName)
    }

    /// Parses a Matroska XML chapter string and renders it into `format`.
    public static func convert(
        xmlString: String,
        to format: ChapterExportFormat,
        sourceFileName: String = "media.mkv"
    ) throws -> String {
        guard let data = xmlString.data(using: .utf8) else {
            throw ChapterConverterError.invalidXML("Unable to encode XML string as UTF-8.")
        }
        return try convert(xmlData: data, to: format, sourceFileName: sourceFileName)
    }

    /// Renders `chapters` (sorted chronologically) into the requested `ChapterExportFormat`.
    public static func render(
        _ chapters: [MatroskaChapter],
        format: ChapterExportFormat,
        sourceFileName: String = "media.mkv"
    ) throws -> String {
        let sorted = chapters
            .enumerated()
            .sorted { lhs, rhs in
                if lhs.element.startNanoseconds != rhs.element.startNanoseconds {
                    return lhs.element.startNanoseconds < rhs.element.startNanoseconds
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)

        switch format {
        case .xml:
            return renderMatroskaXML(sorted)
        case .ffmetadata:
            return renderFFMetadata(sorted)
        case .youtubeTimestamps:
            return renderYouTubeTimestamps(sorted)
        case .podcastJSON:
            return try renderPodcastJSON(sorted)
        case .cue:
            return renderCUE(sorted, sourceFileName: sourceFileName)
        }
    }

    /// Parses a Matroska timestamp (`HH:MM:SS` or `HH:MM:SS.nnnnnnnnn`, `.` or `,` separator)
    /// into exact integer nanoseconds without floating-point rounding drift.
    public static func parseMatroskaTimestamp(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }

        let hoursStr = String(parts[0])
        let minutesStr = String(parts[1])
        let secondsPart = String(parts[2])

        guard isASCIIUnsignedDigits(hoursStr),
              isASCIIUnsignedDigits(minutesStr),
              let hours = Int64(hoursStr),
              let minutes = Int64(minutesStr) else {
            return nil
        }

        let secParts = secondsPart.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "." || $0 == "," })
        guard secParts.count == 1 || secParts.count == 2 else { return nil }

        let wholeSecStr = String(secParts[0])
        guard isASCIIUnsignedDigits(wholeSecStr),
              let wholeSeconds = Int64(wholeSecStr) else {
            return nil
        }

        let nanos: Int64
        if secParts.count == 2 {
            let fracRaw = String(secParts[1])
            guard isASCIIUnsignedDigits(fracRaw) else { return nil }
            let truncated = String(fracRaw.prefix(9))
            let padded = truncated + String(repeating: "0", count: max(0, 9 - truncated.count))
            guard let parsedNanos = Int64(padded) else { return nil }
            nanos = parsedNanos
        } else {
            nanos = 0
        }

        let (hoursSec, hOverflow) = hours.multipliedReportingOverflow(by: 3_600)
        guard !hOverflow else { return nil }
        let (minSec, mOverflow) = minutes.multipliedReportingOverflow(by: 60)
        guard !mOverflow else { return nil }
        let (hmSec, s1Overflow) = hoursSec.addingReportingOverflow(minSec)
        guard !s1Overflow else { return nil }
        let (totalSec, s2Overflow) = hmSec.addingReportingOverflow(wholeSeconds)
        guard !s2Overflow else { return nil }
        let (secNanos, n1Overflow) = totalSec.multipliedReportingOverflow(by: 1_000_000_000)
        guard !n1Overflow else { return nil }
        let (totalNanos, n2Overflow) = secNanos.addingReportingOverflow(nanos)
        guard !n2Overflow else { return nil }

        return totalNanos
    }

    // MARK: - Format Renderers

    private static func renderFFMetadata(_ chapters: [MatroskaChapter]) -> String {
        var lines: [String] = [";FFMETADATA1"]
        for (index, chapter) in chapters.enumerated() {
            let start = max(chapter.startNanoseconds, 0)
            let end: Int64
            if let explicitEnd = chapter.endNanoseconds, explicitEnd >= start {
                end = explicitEnd
            } else if index + 1 < chapters.count {
                end = max(chapters[index + 1].startNanoseconds, start)
            } else {
                end = start
            }

            lines.append("")
            lines.append("[CHAPTER]")
            lines.append("TIMEBASE=1/1000000000")
            lines.append("START=\(start)")
            lines.append("END=\(end)")
            lines.append("title=\(escapeFFMetadataValue(chapter.title))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Escapes `\`, `=`, `;`, `#`, and newlines per the FFmpeg ffmetadata specification.
    public static func escapeFFMetadataValue(_ raw: String) -> String {
        let normalized = ASSFontAnalyzer.normalizeLineEndings(raw)
        // Scalar level: a combining mark must not hide a special character from the escaper.
        var escaped = String.UnicodeScalarView()
        for scalar in normalized.unicodeScalars {
            if "\\=;#\n".unicodeScalars.contains(scalar) {
                escaped.append("\\")
            }
            escaped.append(scalar)
        }
        return String(escaped)
    }

    private static func renderYouTubeTimestamps(_ chapters: [MatroskaChapter]) -> String {
        guard !chapters.isEmpty else { return "" }
        let maxStartNanos = chapters.map { max($0.startNanoseconds, 0) }.max() ?? 0
        let useHours = maxStartNanos >= 3_600_000_000_000

        var lines: [String] = []
        lines.reserveCapacity(chapters.count)

        for (index, chapter) in chapters.enumerated() {
            let totalSeconds = max(chapter.startNanoseconds, 0) / 1_000_000_000
            let timestamp: String
            if useHours {
                let hours = totalSeconds / 3_600
                let minutes = (totalSeconds % 3_600) / 60
                let seconds = totalSeconds % 60
                timestamp = String(format: "%lld:%02lld:%02lld", hours, minutes, seconds)
            } else {
                let minutes = totalSeconds / 60
                let seconds = totalSeconds % 60
                timestamp = String(format: "%02lld:%02lld", minutes, seconds)
            }

            let singleLineTitle = chapter.title
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = singleLineTitle.isEmpty ? "Chapter \(index + 1)" : singleLineTitle
            lines.append("\(timestamp) \(resolvedTitle)")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    private struct PodcastChaptersDocument: Encodable {
        let version: String
        let chapters: [PodcastChapterEntry]
    }

    private struct PodcastChapterEntry: Encodable {
        let startTime: Double
        let title: String
    }

    private static func renderPodcastJSON(_ chapters: [MatroskaChapter]) throws -> String {
        let entries = chapters.enumerated().map { index, chapter -> PodcastChapterEntry in
            let trimmed = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = trimmed.isEmpty ? "Chapter \(index + 1)" : trimmed
            let startSeconds = Double(max(chapter.startNanoseconds, 0)) / 1_000_000_000.0
            return PodcastChapterEntry(startTime: startSeconds, title: resolvedTitle)
        }

        let document = PodcastChaptersDocument(version: "1.2.0", chapters: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(document)
        guard let string = String(data: data, encoding: .utf8) else {
            throw ChapterConverterError.encodingFailed
        }
        return string + "\n"
    }

    private static func renderCUE(_ chapters: [MatroskaChapter], sourceFileName: String) -> String {
        let safeSource = escapeCUEQuoted(sourceFileName.isEmpty ? "media.mkv" : sourceFileName)
        var lines: [String] = ["FILE \"\(safeSource)\" WAVE"]

        for (index, chapter) in chapters.enumerated() {
            let trackNumber = String(format: "%02d", index + 1)
            let trimmedTitle = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle = trimmedTitle.isEmpty ? "Chapter \(index + 1)" : trimmedTitle
            let escapedTitle = escapeCUEQuoted(resolvedTitle)
            let indexTime = formatCUETimestamp(nanoseconds: chapter.startNanoseconds)

            lines.append("  TRACK \(trackNumber) AUDIO")
            lines.append("    TITLE \"\(escapedTitle)\"")
            lines.append("    INDEX 01 \(indexTime)")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    /// Formats nanoseconds into CUE `MM:SS:FF` at 75 frames/sec with clean rounding/carry
    /// (frames always stay within `00...74`; `MM` may exceed 99 for long files).
    public static func formatCUETimestamp(nanoseconds: Int64) -> String {
        let clamped = max(nanoseconds, 0)
        let wholeSeconds = clamped / 1_000_000_000
        let remainderNanos = clamped % 1_000_000_000
        // Round to nearest 1/75s frame using exact integer arithmetic without Int64 overflow.
        let roundedExtraFrames = (remainderNanos * 75 + 500_000_000) / 1_000_000_000
        let totalFrames = wholeSeconds * 75 + roundedExtraFrames

        let frames = totalFrames % 75
        let totalSeconds = totalFrames / 75
        let seconds = totalSeconds % 60
        let minutes = totalSeconds / 60
        return String(format: "%02lld:%02lld:%02lld", minutes, seconds, frames)
    }

    private static func escapeCUEQuoted(_ value: String) -> String {
        let singleLine = value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return singleLine
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func renderMatroskaXML(_ chapters: [MatroskaChapter]) -> String {
        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<Chapters>",
            "  <EditionEntry>"
        ]
        for chapter in chapters {
            lines.append("    <ChapterAtom>")
            lines.append("      <ChapterTimeStart>\(formatMatroskaTimestamp(chapter.startNanoseconds))</ChapterTimeStart>")
            if let end = chapter.endNanoseconds {
                lines.append("      <ChapterTimeEnd>\(formatMatroskaTimestamp(end))</ChapterTimeEnd>")
            }
            lines.append("      <ChapterDisplay>")
            lines.append("        <ChapterString>\(escapeXMLText(chapter.title))</ChapterString>")
            lines.append("      </ChapterDisplay>")
            lines.append("    </ChapterAtom>")
        }
        lines.append("  </EditionEntry>")
        lines.append("</Chapters>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func formatMatroskaTimestamp(_ nanoseconds: Int64) -> String {
        let clamped = max(nanoseconds, 0)
        let totalSeconds = clamped / 1_000_000_000
        let nanos = clamped % 1_000_000_000
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        return String(format: "%02lld:%02lld:%02lld.%09lld", hours, minutes, seconds, nanos)
    }

    private static func escapeXMLText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func isASCIIUnsignedDigits(_ value: String) -> Bool {
        !value.isEmpty && value.unicodeScalars.allSatisfy { $0.value >= 0x30 && $0.value <= 0x39 }
    }
}

// MARK: - Private XMLParser Delegate

private final class MatroskaChapterXMLDelegate: NSObject, XMLParserDelegate {
    struct CollectedAtom {
        let documentOrder: Int
        let chapter: MatroskaChapter
    }

    private struct AtomBuilder {
        let documentOrder: Int
        var startTimeRaw: String?
        var endTimeRaw: String?
        var title: String?
        var inDisplay: Bool = false
        var currentDisplayTitle: String?
    }

    var sawChaptersRoot = false
    var collectedAtoms: [CollectedAtom] = []
    var parseErrorMessage: String?

    private var nextDocumentOrder = 0
    private var atomStack: [AtomBuilder] = []
    private var activeElementName: String?
    private var textBuffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "Chapters" {
            sawChaptersRoot = true
        } else if elementName == "ChapterAtom" {
            atomStack.append(AtomBuilder(documentOrder: nextDocumentOrder))
            nextDocumentOrder += 1
        } else if elementName == "ChapterDisplay", !atomStack.isEmpty {
            atomStack[atomStack.count - 1].inDisplay = true
            atomStack[atomStack.count - 1].currentDisplayTitle = nil
        }

        if elementName == "ChapterTimeStart"
            || elementName == "ChapterTimeEnd"
            || elementName == "ChapterString" {
            activeElementName = elementName
            textBuffer = ""
        } else {
            activeElementName = nil
            textBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if activeElementName != nil {
            textBuffer.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if !atomStack.isEmpty {
            let topIndex = atomStack.count - 1
            switch elementName {
            case "ChapterTimeStart":
                if activeElementName == "ChapterTimeStart" {
                    atomStack[topIndex].startTimeRaw = textBuffer
                }
            case "ChapterTimeEnd":
                if activeElementName == "ChapterTimeEnd" {
                    atomStack[topIndex].endTimeRaw = textBuffer
                }
            case "ChapterString":
                if activeElementName == "ChapterString", atomStack[topIndex].inDisplay {
                    atomStack[topIndex].currentDisplayTitle = textBuffer
                }
            case "ChapterDisplay":
                if let displayTitle = atomStack[topIndex].currentDisplayTitle {
                    let trimmed = displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    if atomStack[topIndex].title == nil || (atomStack[topIndex].title?.isEmpty == true && !trimmed.isEmpty) {
                        atomStack[topIndex].title = displayTitle
                    }
                }
                atomStack[topIndex].inDisplay = false
                atomStack[topIndex].currentDisplayTitle = nil
            case "ChapterAtom":
                let finished = atomStack.removeLast()
                if let startRaw = finished.startTimeRaw,
                   let startNanos = ChapterConverter.parseMatroskaTimestamp(startRaw) {
                    let endNanos = finished.endTimeRaw.flatMap(ChapterConverter.parseMatroskaTimestamp)
                    let chapter = MatroskaChapter(
                        startNanoseconds: startNanos,
                        endNanoseconds: endNanos,
                        title: finished.title ?? ""
                    )
                    collectedAtoms.append(CollectedAtom(documentOrder: finished.documentOrder, chapter: chapter))
                }
            default:
                break
            }
        }

        if activeElementName == elementName {
            activeElementName = nil
            textBuffer = ""
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
        parseErrorMessage = parseError.localizedDescription
    }
}
