import CoreText
import Foundation

/// Clean-room ASS / SSA font-usage parser and read-only CoreText attachment font inspector.
/// Implements `docs/reference/ass-font-usage.md` without installing or registering any system fonts.
public enum ASSFontAnalyzer: Sendable {
    /// Parses ASS / SSA script text and returns deterministically sorted, case-insensitively
    /// deduplicated font family names actually rendered by non-empty `Dialogue:` lines.
    public static func usedFontNames(inAssText text: String) -> [String] {
        let normalizedText = normalizeLineEndings(strippingLeadingBOM(text))
        let lines = normalizedText.split(separator: "\n", omittingEmptySubsequences: false)

        enum Section {
            case other
            case styles
            case events
        }

        var currentSection: Section = .other
        var styleFormatCount = 0
        var styleNameIndex: Int?
        var styleFontNameIndex: Int?
        var stylesByLowerName: [String: String] = [:]

        // Standard ASS v4+ [Events] column defaults if a Format: line is omitted.
        var eventFormatCount = 10
        var eventStyleIndex: Int? = 3
        var eventTextIndex: Int? = 9

        var usedByKey: [String: String] = [:]

        for rawSubline in lines {
            let line = String(rawSubline)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix(";") else { continue }

            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                let sectionName = trimmed.lowercased()
                if sectionName == "[v4+ styles]" || sectionName == "[v4 styles]" {
                    currentSection = .styles
                    styleFormatCount = 0
                    styleNameIndex = nil
                    styleFontNameIndex = nil
                } else if sectionName == "[events]" {
                    currentSection = .events
                    eventFormatCount = 10
                    eventStyleIndex = 3
                    eventTextIndex = 9
                } else {
                    currentSection = .other
                }
                continue
            }

            switch currentSection {
            case .styles:
                if let formatPayload = payloadAfterASCIIPrefix("Format:", in: trimmed) {
                    let fields = formatPayload
                        .split(separator: ",", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    styleFormatCount = fields.count
                    styleNameIndex = fields.firstIndex(of: "name")
                    styleFontNameIndex = fields.firstIndex(of: "fontname")
                } else if let stylePayload = payloadAfterASCIIPrefix("Style:", in: trimmed) {
                    let nameIdx = styleNameIndex ?? 0
                    let fontIdx = styleFontNameIndex ?? 1
                    let splitLimit = styleFormatCount > 0 ? max(styleFormatCount - 1, 0) : max(nameIdx, fontIdx) + 1
                    let fields = stylePayload.split(
                        separator: ",",
                        maxSplits: splitLimit,
                        omittingEmptySubsequences: false
                    )
                    guard fields.count > max(nameIdx, fontIdx) else { continue }
                    let styleKey = String(fields[nameIdx]).trimmingCharacters(in: .whitespaces).lowercased()
                    let fontFamily = normalizeDisplayFontName(String(fields[fontIdx]))
                    if !styleKey.isEmpty, !fontFamily.isEmpty {
                        stylesByLowerName[styleKey] = fontFamily
                    }
                }

            case .events:
                if let formatPayload = payloadAfterASCIIPrefix("Format:", in: trimmed) {
                    let fields = formatPayload
                        .split(separator: ",", omittingEmptySubsequences: false)
                        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    eventFormatCount = fields.count
                    eventStyleIndex = fields.firstIndex(of: "style")
                    eventTextIndex = fields.firstIndex(of: "text")
                } else if let dialoguePayload = payloadAfterASCIIPrefix("Dialogue:", in: trimmed) {
                    guard let styleIdx = eventStyleIndex, let textIdx = eventTextIndex else { continue }
                    let splitLimit = eventFormatCount > 0 ? max(eventFormatCount - 1, 0) : max(styleIdx, textIdx)
                    let fields = dialoguePayload.split(
                        separator: ",",
                        maxSplits: splitLimit,
                        omittingEmptySubsequences: false
                    )
                    guard fields.count > max(styleIdx, textIdx) else { continue }

                    let rawStyle = String(fields[styleIdx]).trimmingCharacters(in: .whitespaces)
                    let strippedStyle = rawStyle.hasPrefix("*")
                        ? String(rawStyle.dropFirst()).trimmingCharacters(in: .whitespaces)
                        : rawStyle
                    let baseFont = stylesByLowerName[strippedStyle.lowercased()]
                        ?? stylesByLowerName["default"]
                        ?? ""

                    walkDialogueText(
                        String(fields[textIdx]),
                        baseFont: baseFont,
                        stylesByLowerName: stylesByLowerName,
                        usedByKey: &usedByKey
                    )
                }

            case .other:
                continue
            }
        }

        return sortFontNames(Array(usedByKey.values))
    }

    /// Reads and decodes an ASS / SSA file (UTF-8 with/without BOM or UTF-16 LE/BE with BOM)
    /// and returns deterministically sorted, deduplicated used font family names.
    public static func usedFontNames(at url: URL) throws -> [String] {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return usedFontNames(inAssText: decodeText(from: data))
    }

    /// Inspects attached font binaries using read-only CoreText (`CTFontManagerCreateFontDescriptorsFromData`)
    /// without registering or installing any fonts, collecting family, display, and PostScript names.
    /// Falls back to normalized filename stems when a file is unreadable as a CoreText font binary
    /// and incorporates any additional unextracted attachment filenames passed in `fallbackFilenames`.
    public static func attachedFontNames(
        fromAttachmentURLs urls: [URL],
        fallbackFilenames: [String] = []
    ) -> Set<String> {
        var names: Set<String> = []

        for url in urls {
            let descriptorNames = readCoreTextFontNames(at: url)
            if !descriptorNames.isEmpty {
                names.formUnion(descriptorNames)
            } else {
                names.formUnion(fallbackFontNames(fromFileName: url.lastPathComponent))
            }
        }

        for fileName in fallbackFilenames {
            names.formUnion(fallbackFontNames(fromFileName: fileName))
        }

        return names
    }

    /// Compares fonts used across `assURLs` against `availableFontNames` case-insensitively
    /// and returns deterministically sorted, deduplicated missing font family names.
    public static func missingFontNames(
        forAssURLs assURLs: [URL],
        availableFontNames: Set<String>
    ) throws -> [String] {
        var usedByKey: [String: String] = [:]
        for url in assURLs {
            let used = try usedFontNames(at: url)
            for font in used {
                let key = normalizeFontKey(font)
                if !key.isEmpty, usedByKey[key] == nil {
                    usedByKey[key] = font
                }
            }
        }
        return missingFontNames(usedFonts: Array(usedByKey.values), availableFontNames: availableFontNames)
    }

    /// Compares already-extracted `usedFonts` against `availableFontNames` case-insensitively
    /// and returns deterministically sorted, deduplicated missing font family names.
    public static func missingFontNames(
        usedFonts: [String],
        availableFontNames: Set<String>
    ) -> [String] {
        let normalizedAvailable = Set(availableFontNames.map(normalizeFontKey).filter { !$0.isEmpty })
        var missingByKey: [String: String] = [:]

        for font in usedFonts {
            let display = normalizeDisplayFontName(font)
            let key = normalizeFontKey(display)
            guard !key.isEmpty else { continue }
            if !normalizedAvailable.contains(key), missingByKey[key] == nil {
                missingByKey[key] = display
            }
        }

        return sortFontNames(Array(missingByKey.values))
    }

    /// Normalizes a font family name for case-insensitive comparison (trimmed, leading `@` stripped, lowercased).
    public static func normalizeFontKey(_ name: String) -> String {
        normalizeDisplayFontName(name).lowercased()
    }

    // MARK: - Shared Text Decoding Helpers

    /// Decodes UTF-8 (with or without BOM) and UTF-16 (LE/BE with BOM) text payloads,
    /// falling back to Windows-1252 / lossy UTF-8, and normalizing `\r\n` and `\r` to `\n`.
    internal static func decodeText(from data: Data) -> String {
        guard !data.isEmpty else { return "" }
        let header = [UInt8](data.prefix(3))
        let decoded: String

        if header.count >= 3, header[0] == 0xEF, header[1] == 0xBB, header[2] == 0xBF {
            let body = data.dropFirst(3)
            decoded = String(data: body, encoding: .utf8) ?? String(decoding: body, as: UTF8.self)
        } else if header.count >= 2, header[0] == 0xFF, header[1] == 0xFE {
            let body = data.dropFirst(2)
            decoded = String(data: body, encoding: .utf16LittleEndian) ?? String(decoding: data, as: UTF8.self)
        } else if header.count >= 2, header[0] == 0xFE, header[1] == 0xFF {
            let body = data.dropFirst(2)
            decoded = String(data: body, encoding: .utf16BigEndian) ?? String(decoding: data, as: UTF8.self)
        } else if let utf8 = String(data: data, encoding: .utf8) {
            decoded = utf8
        } else if let cp1252 = String(data: data, encoding: .windowsCP1252) {
            decoded = cp1252
        } else {
            decoded = String(decoding: data, as: UTF8.self)
        }

        return normalizeLineEndings(strippingLeadingBOM(decoded))
    }

    internal static func strippingLeadingBOM(_ text: String) -> String {
        guard text.unicodeScalars.first == UnicodeScalar(0xFEFF) else { return text }
        return String(text.unicodeScalars.dropFirst())
    }

    internal static func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    internal static func payloadAfterASCIIPrefix(_ prefix: String, in line: String) -> String? {
        let prefixScalars = prefix.unicodeScalars
        let lineScalars = line.unicodeScalars
        guard lineScalars.count >= prefixScalars.count else { return nil }

        var cursor = lineScalars.startIndex
        for pScalar in prefixScalars {
            let lScalar = lineScalars[cursor]
            let lowerL = (lScalar.value >= 0x41 && lScalar.value <= 0x5A)
                ? UnicodeScalar(lScalar.value + 32)!
                : lScalar
            let lowerP = (pScalar.value >= 0x41 && pScalar.value <= 0x5A)
                ? UnicodeScalar(pScalar.value + 32)!
                : pScalar
            guard lowerL == lowerP else { return nil }
            cursor = lineScalars.index(after: cursor)
        }
        return String(lineScalars[cursor...])
    }

    // MARK: - ASS Dialogue & Override Tag Walking

    private static func walkDialogueText(
        _ text: String,
        baseFont: String,
        stylesByLowerName: [String: String],
        usedByKey: inout [String: String]
    ) {
        var activeFont = baseFont
        var drawingMode = 0
        var cursor = text.startIndex

        while cursor < text.endIndex {
            if let openBrace = text[cursor...].firstIndex(of: "{"),
               let closeBrace = text[text.index(after: openBrace)...].firstIndex(of: "}") {
                if cursor < openBrace {
                    recordPlainSegment(
                        text[cursor..<openBrace],
                        activeFont: activeFont,
                        drawingMode: drawingMode,
                        usedByKey: &usedByKey
                    )
                }

                let blockInterior = text[text.index(after: openBrace)..<closeBrace]
                applyOverrideBlock(
                    blockInterior,
                    baseFont: baseFont,
                    stylesByLowerName: stylesByLowerName,
                    activeFont: &activeFont,
                    drawingMode: &drawingMode
                )
                cursor = text.index(after: closeBrace)
            } else {
                recordPlainSegment(
                    text[cursor...],
                    activeFont: activeFont,
                    drawingMode: drawingMode,
                    usedByKey: &usedByKey
                )
                break
            }
        }
    }

    private static func applyOverrideBlock(
        _ block: Substring,
        baseFont: String,
        stylesByLowerName: [String: String],
        activeFont: inout String,
        drawingMode: inout Int
    ) {
        // Text before the first backslash inside `{...}` is an ASS inline comment, not a tag.
        let parts = block.split(separator: "\\", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return }

        for rawTag in parts.dropFirst() {
            let tag = String(rawTag)
            guard !tag.isEmpty else { continue }

            if tag.hasPrefix("fn") {
                let rawName = stripUnbalancedTrailingParens(String(tag.dropFirst(2)))
                let fontName = normalizeDisplayFontName(rawName)
                activeFont = fontName.isEmpty ? baseFont : fontName
            } else if tag.hasPrefix("r") {
                let rawStyle = stripUnbalancedTrailingParens(String(tag.dropFirst(1)))
                    .trimmingCharacters(in: .whitespaces)
                let strippedStyle = rawStyle.hasPrefix("*")
                    ? String(rawStyle.dropFirst()).trimmingCharacters(in: .whitespaces)
                    : rawStyle
                if strippedStyle.isEmpty {
                    activeFont = baseFont
                } else {
                    activeFont = stylesByLowerName[strippedStyle.lowercased()] ?? baseFont
                }
            } else if tag.hasPrefix("p") {
                let rawParam = stripUnbalancedTrailingParens(String(tag.dropFirst(1)))
                    .trimmingCharacters(in: .whitespaces)
                if rawParam.isEmpty {
                    drawingMode = 0
                } else if isSignedASCIIInteger(rawParam), let level = Int(rawParam) {
                    drawingMode = max(level, 0)
                }
            }
        }
    }

    private static func recordPlainSegment(
        _ segment: Substring,
        activeFont: String,
        drawingMode: Int,
        usedByKey: inout [String: String]
    ) {
        guard drawingMode == 0, !activeFont.isEmpty, !segment.isEmpty else { return }
        let stripped = String(segment)
            .replacingOccurrences(of: "\\N", with: "")
            .replacingOccurrences(of: "\\n", with: "")
            .replacingOccurrences(of: "\\h", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !stripped.isEmpty else { return }
        let key = normalizeFontKey(activeFont)
        if !key.isEmpty, usedByKey[key] == nil {
            usedByKey[key] = activeFont
        }
    }

    /// Removes unmatched trailing `)` characters caused by splitting inside `\t(..., \fnFont)`.
    /// Balanced parentheses inside real font names (e.g., `MyFont (Pro)`) are preserved intact.
    private static func stripUnbalancedTrailingParens(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespaces)
        var openCount = result.count { $0 == "(" }
        var closeCount = result.count { $0 == ")" }
        while closeCount > openCount, result.hasSuffix(")") {
            result.removeLast()
            closeCount -= 1
            result = result.trimmingCharacters(in: .whitespaces)
            openCount = result.count { $0 == "(" }
            closeCount = result.count { $0 == ")" }
        }
        return result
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

    private static func normalizeDisplayFontName(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("@") {
            trimmed.removeFirst()
            trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func sortFontNames(_ names: [String]) -> [String] {
        names.sorted { lhs, rhs in
            let order = lhs.localizedCaseInsensitiveCompare(rhs)
            return order == .orderedSame ? lhs < rhs : order == .orderedAscending
        }
    }

    // MARK: - Read-Only CoreText Inspection & Fallback Stem Normalization

    private static func readCoreTextFontNames(at url: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              !data.isEmpty,
              let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
              !descriptors.isEmpty else {
            return []
        }

        var result: Set<String> = []
        let attributes: [CFString] = [
            kCTFontFamilyNameAttribute,
            kCTFontDisplayNameAttribute,
            kCTFontNameAttribute
        ]

        for descriptor in descriptors {
            for attr in attributes {
                if let raw = CTFontDescriptorCopyAttribute(descriptor, attr) as? String {
                    let cleaned = normalizeDisplayFontName(raw)
                    if !cleaned.isEmpty {
                        result.insert(cleaned)
                    }
                }
            }
        }
        return result
    }

    private static func fallbackFontNames(fromFileName fileName: String) -> Set<String> {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let nsName = trimmed as NSString
        let ext = nsName.pathExtension.lowercased()
        let stem: String
        if !ext.isEmpty, FontDeduplicator.fontExtensions.contains(ext) {
            stem = nsName.deletingPathExtension
        } else {
            stem = trimmed
        }

        let normalizedStem = normalizeDisplayFontName(stem)
        guard !normalizedStem.isEmpty else { return [] }

        var candidates: Set<String> = [normalizedStem]

        // Strip trailing auto-rename suffix ` (N)` if present (e.g., `TestFont (1)` -> `TestFont`).
        let withoutCopySuffix = stripTrailingCopyNumber(normalizedStem)
        if !withoutCopySuffix.isEmpty {
            candidates.insert(withoutCopySuffix)
        }

        // Add underscore-to-space normalized variants (`Open_Sans` -> `Open Sans`).
        for candidate in Array(candidates) where candidate.contains("_") {
            let spaced = candidate.replacingOccurrences(of: "_", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !spaced.isEmpty {
                candidates.insert(spaced)
            }
        }

        return candidates
    }

    private static func stripTrailingCopyNumber(_ stem: String) -> String {
        guard stem.hasSuffix(")"),
              let openParen = stem.lastIndex(of: "("),
              openParen > stem.startIndex else {
            return stem
        }
        let beforeParen = stem.index(before: openParen)
        guard stem[beforeParen] == " " else { return stem }
        let digits = stem[stem.index(after: openParen)..<stem.index(before: stem.endIndex)]
        guard !digits.isEmpty, digits.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else {
            return stem
        }
        return String(stem[..<beforeParen]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
