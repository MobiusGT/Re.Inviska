import Foundation
import ReInviskaCore
import Testing

@Suite("ASSFontAnalyzer")
struct ASSFontAnalyzerTests {
    @Test("Parses [V4+ Styles] and [V4 Styles], stripping @ vertical prefixes and ignoring unused styles")
    func stylesAndVerticalPrefix() {
        let assV4Plus = """
        [Script Info]
        Title: Test

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic
        Style: Default,Open Sans,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0
        Style: VerticalSign,@MS Gothic,36,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,-1,0
        Style: UnusedStyle,Comic Sans MS,30,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Hello, world!
        Dialogue: 0,0:00:04.00,0:00:06.00,VerticalSign,,0,0,0,,縦書きサイン
        Comment: 0,0:00:07.00,0:00:09.00,UnusedStyle,,0,0,0,,This comment must be ignored
        """

        #expect(ASSFontAnalyzer.usedFontNames(inAssText: assV4Plus) == ["MS Gothic", "Open Sans"])

        // Legacy SSA [V4 Styles] with reordered Format columns
        let ssaV4 = """
        [V4 Styles]
        Format: Fontname, Name, Fontsize
        Style: @Yu Mincho, MainDialogue, 24
        Style: Ignored Font, Unused, 20

        [Events]
        Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: Marked=0,0:00:01.00,0:00:02.00,*MainDialogue,,0,0,0,,Line with leading asterisk style
        """

        #expect(ASSFontAnalyzer.usedFontNames(inAssText: ssaV4) == ["Yu Mincho"])
    }

    @Test("Handles \\fn overrides, bare \\fn reset, \\r and \\rStyle resets, and inline comments")
    func overrideTagsAndResets() {
        let ass = """
        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: Default,BaseFont,48
        Style: Title,TitleFont,64
        Style: Sign,SignFont,40

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\\fnOverrideFont}Custom{\\fn}Back to base
        Dialogue: 0,0:00:02.00,0:00:03.00,Default,,0,0,0,,{\\fn@VerticalOverride\\b1}Vertical{\\rTitle}ResetToTitle{\\r}ResetToBase
        Dialogue: 0,0:00:03.00,0:00:04.00,Sign,,0,0,0,,{\\fnUnusedBecauseNoVisibleText}{\\fnKeptFont}Visible
        Dialogue: 0,0:00:04.00,0:00:05.00,Default,,0,0,0,,{fnFakeTagInComment}Only comment
        Dialogue: 0,0:00:05.00,0:00:06.00,Default,,0,0,0,,{\\t(0,500,\\fnTransformFont)}Animated
        Dialogue: 0,0:00:06.00,0:00:07.00,Default,,0,0,0,,{\\fnMyFont (Pro)}Balanced Parens
        Dialogue: 0,0:00:07.00,0:00:08.00,UnknownStyle,,0,0,0,,Falls back to Default
        Dialogue: 0,0:00:08.00,0:00:09.00,Default,,0,0,0,,{\\fnOnlyEscapes}\\N\\n\\h\u{20}\u{20}
        """

        let used = ASSFontAnalyzer.usedFontNames(inAssText: ass)
        #expect(used == [
            "BaseFont",
            "KeptFont",
            "MyFont (Pro)",
            "OverrideFont",
            "TitleFont",
            "TransformFont",
            "VerticalOverride"
        ])
    }

    @Test("Excludes vector drawing commands under \\p1..\\pN while preserving \\p0 text and ignoring \\pos/\\pbo")
    func vectorDrawingModeExclusion() {
        let ass = """
        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: Default,BodyFont,48
        Style: DrawOnly,VectorOnlyFont,48

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,DrawOnly,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100 0 100
        Dialogue: 0,0:00:02.00,0:00:03.00,DrawOnly,,0,0,0,,{\\p2\\fnHiddenDrawFont}m 0 0 b 10 10 20 20 30 30{\\p0\\fnAfterDrawFont}Real Text
        Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,{\\pos(320,240)\\pbo-5}Positioned text must count
        """

        let used = ASSFontAnalyzer.usedFontNames(inAssText: ass)
        #expect(used == ["AfterDrawFont", "BodyFont"])
    }

    struct EncodingCase: Sendable, CustomTestStringConvertible {
        let label: String
        let bom: [UInt8]
        let encoding: String.Encoding
        let lineEnding: String
        var testDescription: String { label }
    }

    @Test(
        "Decodes UTF-8 and UTF-16 (LE/BE) ASS files with BOM and CRLF/CR line endings",
        arguments: [
            EncodingCase(label: "UTF-8 no BOM LF", bom: [], encoding: .utf8, lineEnding: "\n"),
            EncodingCase(label: "UTF-8 BOM CRLF", bom: [0xEF, 0xBB, 0xBF], encoding: .utf8, lineEnding: "\r\n"),
            EncodingCase(label: "UTF-16 LE BOM CRLF", bom: [0xFF, 0xFE], encoding: .utf16LittleEndian, lineEnding: "\r\n"),
            EncodingCase(label: "UTF-16 BE BOM CR", bom: [0xFE, 0xFF], encoding: .utf16BigEndian, lineEnding: "\r")
        ]
    )
    func encodingAndLineEndings(testCase: EncodingCase) throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-ass-enc-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let script = [
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize",
            "Style: Default,Noto Sans JP,44",
            "[Events]",
            "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text",
            "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,こんにちは {\\fnFira Code}code"
        ].joined(separator: testCase.lineEnding)

        var data = Data(testCase.bom)
        let body = try #require(script.data(using: testCase.encoding))
        data.append(body)

        let fileURL = workDir.appendingPathComponent("sample.ass")
        try data.write(to: fileURL)

        let used = try ASSFontAnalyzer.usedFontNames(at: fileURL)
        #expect(used == ["Fira Code", "Noto Sans JP"])
    }

    @Test("Inspects real macOS CoreText font descriptors read-only and falls back to filename stems for synthetic files")
    func coreTextAndFallbackFontInspection() throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-ass-ct-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        // 1. Synthetic unreadable font falls back to normalized filename stem (plus copy-number & underscore variants)
        let syntheticFont = workDir.appendingPathComponent("Open_Sans (1).ttf")
        try Data("NOT A REAL TRUETYPE BINARY".utf8).write(to: syntheticFont)

        let fallbackNames = ASSFontAnalyzer.attachedFontNames(
            fromAttachmentURLs: [syntheticFont],
            fallbackFilenames: ["Custom_Title.otf", "@VerticalFont.ttf"]
        )
        #expect(fallbackNames.contains("Open Sans"))
        #expect(fallbackNames.contains("Open_Sans"))
        #expect(fallbackNames.contains("Custom Title"))
        #expect(fallbackNames.contains("VerticalFont"))

        // 2. Real macOS system font copied into temp dir yields real CoreText family/display/PostScript names
        let systemFontCandidates = [
            "/System/Library/Fonts/Helvetica.ttc",
            "/System/Library/Fonts/Geneva.ttf",
            "/System/Library/Fonts/Supplemental/Arial.ttf",
            "/System/Library/Fonts/Monaco.ttf"
        ]
        if let realSystemFontPath = systemFontCandidates.first(where: { fm.fileExists(atPath: $0) }) {
            // Copy under an unrelated opaque filename to prove CoreText reads internal font tables, not the filename.
            let copiedURL = workDir.appendingPathComponent("opaque_attachment_01.ttc")
            try fm.copyItem(at: URL(fileURLWithPath: realSystemFontPath), to: copiedURL)

            let inspectedNames = ASSFontAnalyzer.attachedFontNames(fromAttachmentURLs: [copiedURL])
            #expect(!inspectedNames.isEmpty)
            #expect(!inspectedNames.contains("opaque_attachment_01"))

            let expectedFamily: String
            if realSystemFontPath.contains("Helvetica") {
                expectedFamily = "Helvetica"
            } else if realSystemFontPath.contains("Geneva") {
                expectedFamily = "Geneva"
            } else if realSystemFontPath.contains("Arial") {
                expectedFamily = "Arial"
            } else {
                expectedFamily = "Monaco"
            }
            #expect(inspectedNames.contains(expectedFamily))

            // Verify missingFontNames matches the real font case-insensitively and reports only missing ones
            let assURL = workDir.appendingPathComponent("episode.ass")
            let assText = """
            [V4+ Styles]
            Format: Name, Fontname, Fontsize
            Style: Default,\(expectedFamily.lowercased()),48
            Style: MissingA,Zebra Display,40
            Style: MissingB,Alpha Serif,40

            [Events]
            Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
            Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Matched via CoreText
            Dialogue: 0,0:00:02.00,0:00:03.00,MissingA,,0,0,0,,Missing 1
            Dialogue: 0,0:00:03.00,0:00:04.00,MissingB,,0,0,0,,Missing 2
            Dialogue: 0,0:00:04.00,0:00:05.00,MissingA,,0,0,0,,Duplicate missing 1
            """
            try assText.write(to: assURL, atomically: true, encoding: .utf8)

            let missing = try ASSFontAnalyzer.missingFontNames(
                forAssURLs: [assURL],
                availableFontNames: inspectedNames
            )
            #expect(missing == ["Alpha Serif", "Zebra Display"])
        }
    }
}
