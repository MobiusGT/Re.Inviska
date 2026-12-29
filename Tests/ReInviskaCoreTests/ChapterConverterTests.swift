import Foundation
import ReInviskaCore
import Testing

@Suite("ChapterConverter")
struct ChapterConverterTests {
    private static let sampleXMLShort = """
    <?xml version="1.0" encoding="UTF-8"?>
    <Chapters>
      <EditionEntry>
        <ChapterAtom>
          <ChapterTimeStart>00:05:12.500000000</ChapterTimeStart>
          <ChapterDisplay>
            <ChapterString>Act 1 = Opening; #1\\Special\nLine</ChapterString>
          </ChapterDisplay>
          <ChapterAtom>
            <ChapterTimeStart>00:12:00.000000000</ChapterTimeStart>
            <ChapterTimeEnd>00:15:30.250000000</ChapterTimeEnd>
            <ChapterDisplay>
              <ChapterString>Nested "Subchapter"</ChapterString>
            </ChapterDisplay>
          </ChapterAtom>
        </ChapterAtom>
        <ChapterAtom>
          <ChapterTimeStart>00:00:00.000000000</ChapterTimeStart>
          <ChapterDisplay>
            <ChapterString>Prologue &amp; Cold Open</ChapterString>
          </ChapterDisplay>
        </ChapterAtom>
        <ChapterAtom>
          <ChapterTimeStart>00:24:00.999000000</ChapterTimeStart>
          <ChapterDisplay>
            <ChapterString></ChapterString>
          </ChapterDisplay>
        </ChapterAtom>
      </EditionEntry>
    </Chapters>
    """

    @Test("Parses nested Matroska ChapterAtom elements in chronological order with exact nanosecond timestamps")
    func parsesNestedAtomsChronologically() throws {
        let chapters = try ChapterConverter.parseMatroskaXML(Self.sampleXMLShort)
        #expect(chapters.count == 4)
        #expect(chapters[0] == MatroskaChapter(startNanoseconds: 0, endNanoseconds: nil, title: "Prologue & Cold Open"))
        #expect(chapters[1].startNanoseconds == 312_500_000_000)
        #expect(chapters[1].endNanoseconds == nil)
        #expect(chapters[1].title == "Act 1 = Opening; #1\\Special\nLine")
        #expect(chapters[2] == MatroskaChapter(
            startNanoseconds: 720_000_000_000,
            endNanoseconds: 930_250_000_000,
            title: "Nested \"Subchapter\""
        ))
        #expect(chapters[3] == MatroskaChapter(
            startNanoseconds: 1_440_999_000_000,
            endNanoseconds: nil,
            title: ""
        ))
    }

    @Test("Converts Matroska XML to FFMETADATA with escaping and fallback END timestamps")
    func ffmetadataConversion() throws {
        let output = try ChapterConverter.convert(xmlString: Self.sampleXMLShort, to: .ffmetadata)
        #expect(output.hasPrefix(";FFMETADATA1\n"))
        #expect(output.contains("""
        [CHAPTER]
        TIMEBASE=1/1000000000
        START=0
        END=312500000000
        title=Prologue & Cold Open
        """))
        #expect(output.contains("""
        [CHAPTER]
        TIMEBASE=1/1000000000
        START=312500000000
        END=720000000000
        title=Act 1 \\= Opening\\; \\#1\\\\Special\\
        Line
        """))
        // Explicit ChapterTimeEnd preserved
        #expect(output.contains("""
        [CHAPTER]
        TIMEBASE=1/1000000000
        START=720000000000
        END=930250000000
        title=Nested "Subchapter"
        """))
        // Final chapter without ChapterTimeEnd falls back to START
        #expect(output.contains("""
        [CHAPTER]
        TIMEBASE=1/1000000000
        START=1440999000000
        END=1440999000000
        title=
        """))
    }

    @Test("Converts to YouTube timestamps in MM:SS (<1h) and H:MM:SS (>=1h) with default Chapter N fallback")
    func youtubeTimestampsShortAndLong() throws {
        let shortYT = try ChapterConverter.convert(xmlString: Self.sampleXMLShort, to: .youtubeTimestamps)
        #expect(shortYT == """
        00:00 Prologue & Cold Open
        05:12 Act 1 = Opening; #1\\Special Line
        12:00 Nested "Subchapter"
        24:00 Chapter 4

        """)

        let longChapters = [
            MatroskaChapter(startNanoseconds: 0, title: "Intro"),
            MatroskaChapter(startNanoseconds: 3_605_000_000_000, title: "Hour One"),
            MatroskaChapter(startNanoseconds: 36_610_000_000_000, title: "")
        ]
        let longYT = try ChapterConverter.render(longChapters, format: .youtubeTimestamps)
        #expect(longYT == """
        0:00:00 Intro
        1:00:05 Hour One
        10:10:10 Chapter 3

        """)
    }

    @Test("Converts to Podcasting 2.0 JSON (version 1.2.0) with sorted-keys pretty output")
    func podcastJSONConversion() throws {
        let jsonString = try ChapterConverter.convert(xmlString: Self.sampleXMLShort, to: .podcastJSON)
        let data = try #require(jsonString.data(using: .utf8))

        struct DecodedDoc: Decodable {
            struct Chapter: Decodable {
                let startTime: Double
                let title: String
            }
            let version: String
            let chapters: [Chapter]
        }

        let decoded = try JSONDecoder().decode(DecodedDoc.self, from: data)
        #expect(decoded.version == "1.2.0")
        #expect(decoded.chapters.count == 4)
        #expect(decoded.chapters[0].startTime == 0.0)
        #expect(decoded.chapters[0].title == "Prologue & Cold Open")
        #expect(decoded.chapters[1].startTime == 312.5)
        #expect(decoded.chapters[2].startTime == 720.0)
        #expect(decoded.chapters[3].title == "Chapter 4")

        // Deterministic sorted keys: "chapters" comes alphabetically before "version"
        let chaptersIdx = try #require(jsonString.range(of: "\"chapters\"")?.lowerBound)
        let versionIdx = try #require(jsonString.range(of: "\"version\"")?.lowerBound)
        #expect(chaptersIdx < versionIdx)
    }

    @Test("Converts to CUE sheet with 75fps frame math, carry clamping, long MM>99, and quote escaping")
    func cueSheetConversionAndFrameMath() throws {
        #expect(ChapterConverter.formatCUETimestamp(nanoseconds: 0) == "00:00:00")
        // 0.500s * 75 = 37.5 -> rounds cleanly to 38
        #expect(ChapterConverter.formatCUETimestamp(nanoseconds: 500_000_000) == "00:00:38")
        // 0.999s * 75 = 74.925 -> carries cleanly into 00:01:00 (never 00:00:75)
        #expect(ChapterConverter.formatCUETimestamp(nanoseconds: 999_000_000) == "00:01:00")
        // 2h 05m 30.200s -> 125:30:15 (MM exceeds 99 cleanly)
        #expect(ChapterConverter.formatCUETimestamp(nanoseconds: 7_530_200_000_000) == "125:30:15")

        let cue = try ChapterConverter.convert(
            xmlString: Self.sampleXMLShort,
            to: .cue,
            sourceFileName: "Director's \"Cut\"\\Film.mkv"
        )
        #expect(cue == """
        FILE "Director's \\"Cut\\"\\\\Film.mkv" WAVE
          TRACK 01 AUDIO
            TITLE "Prologue & Cold Open"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Act 1 = Opening; #1\\\\Special Line"
            INDEX 01 05:12:38
          TRACK 03 AUDIO
            TITLE "Nested \\"Subchapter\\""
            INDEX 01 12:00:00
          TRACK 04 AUDIO
            TITLE "Chapter 4"
            INDEX 01 24:01:00

        """)
    }

    @Test("Rejects malformed/empty XML cleanly and handles valid empty <Chapters/>")
    func malformedAndEmptyXMLHandling() throws {
        #expect(throws: ChapterConverterError.self) {
            _ = try ChapterConverter.parseMatroskaXML(Data())
        }
        #expect(throws: ChapterConverterError.self) {
            _ = try ChapterConverter.parseMatroskaXML("<Chapters><Unclosed>")
        }
        #expect(throws: ChapterConverterError.self) {
            _ = try ChapterConverter.parseMatroskaXML("<NotChapters><ChapterAtom/></NotChapters>")
        }

        let emptyChapters = try ChapterConverter.parseMatroskaXML("<Chapters><EditionEntry/></Chapters>")
        #expect(emptyChapters.isEmpty)
        #expect(try ChapterConverter.convert(xmlString: "<Chapters/>", to: .ffmetadata) == ";FFMETADATA1\n")
        #expect(try ChapterConverter.convert(xmlString: "<Chapters/>", to: .youtubeTimestamps) == "")
    }

    @Test(
        "FilenameFormatter.chaptersFilename selects the target export extension while preserving .xml/.ogmSimple defaults",
        arguments: [
            (ChapterFormat.xml, ChapterExportFormat.xml, "Episode_chapters.xml"),
            (ChapterFormat.ogmSimple, ChapterExportFormat.xml, "Episode_chapters.txt"),
            (ChapterFormat.xml, ChapterExportFormat.ffmetadata, "Episode_chapters.ffmetadata"),
            (ChapterFormat.ogmSimple, ChapterExportFormat.ffmetadata, "Episode_chapters.ffmetadata"),
            (ChapterFormat.xml, ChapterExportFormat.youtubeTimestamps, "Episode_chapters.txt"),
            (ChapterFormat.xml, ChapterExportFormat.podcastJSON, "Episode_chapters.json"),
            (ChapterFormat.xml, ChapterExportFormat.cue, "Episode_chapters.cue")
        ]
    )
    func chapterFilenameExtensions(
        legacyFormat: ChapterFormat,
        exportFormat: ChapterExportFormat,
        expected: String
    ) {
        #expect(
            FilenameFormatter.chaptersFilename(
                baseName: "Episode",
                format: legacyFormat,
                exportFormat: exportFormat
            ) == expected
        )
    }

    @Test("FFMETADATA escaping sees special characters fused with a combining mark", arguments: ["=", ";", "#", "\\"])
    func escapesFusedSpecialCharacters(_ special: String) {
        #expect(ChapterConverter.escapeFFMetadataValue("A\(special)\u{0301}B") == "A\\\(special)\u{0301}B")
    }
}
