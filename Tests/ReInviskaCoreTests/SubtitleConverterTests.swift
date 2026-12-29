import Foundation
import ReInviskaCore
import Testing

@Suite("SubtitleConverter")
struct SubtitleConverterTests {
    @Test(
        "targetExtension converts only supported text formats when target differs and skips bitmap/same-format tracks",
        arguments: [
            ("srt", SubtitleConversionFormat.original, nil),
            ("srt", .srt, nil),
            ("srt", .webVTT, "vtt"),
            ("vtt", .original, nil),
            ("vtt", .webVTT, nil),
            ("vtt", .srt, "srt"),
            ("ass", .srt, "srt"),
            ("ass", .webVTT, "vtt"),
            ("SSA", .srt, "srt"),
            (".ssa", .webVTT, "vtt"),
            // Bitmap & non-text subtitle formats must never convert
            ("sup", .srt, nil),
            ("sup", .webVTT, nil),
            ("sub", .srt, nil),
            ("sub", .webVTT, nil),
            ("dvbsub", .srt, nil),
            ("textst", .srt, nil),
            ("usf", .webVTT, nil),
            ("ogg", .srt, nil),
            ("h264", .srt, nil)
        ] as [(String, SubtitleConversionFormat, String?)]
    )
    func targetExtensionMatrix(
        sourceExt: String,
        format: SubtitleConversionFormat,
        expected: String?
    ) {
        #expect(
            SubtitleConverter.targetExtension(forSourceExtension: sourceExt, conversionFormat: format)
                == expected
        )
    }

    @Test("Converts SRT to WebVTT with WEBVTT header, dot decimals, BOM/CRLF handling, and multiline text")
    func srtToWebVTT() {
        let srt = "\u{FEFF}1\r\n00:00:01,250 --> 00:00:03,500\r\nFirst line\r\nSecond line\r\n\r\n2\r\n01:02:03,004 --> 01:02:05,900\r\nFinal cue\r\n"
        let vtt = SubtitleConverter.convert(text: srt, from: .srt, to: .webVTT)

        #expect(vtt == """
        WEBVTT

        00:00:01.250 --> 00:00:03.500
        First line
        Second line

        01:02:03.004 --> 01:02:05.900
        Final cue

        """)
    }

    @Test("Converts WebVTT to SRT: strips header/NOTE/STYLE/REGION/cue settings, expands MM:SS.mmm, and renumbers")
    func webVTTToSRT() {
        let vtt = """
        WEBVTT - Episode 1
        Kind: captions
        Language: en

        STYLE
        ::cue {
          color: yellow;
        }

        REGION
        id:top
        width:50%

        NOTE This is a single-line comment

        NOTE
        Multi-line comment block
        that must be skipped completely

        intro-cue
        01:02.345 --> 01:05.678 align:start position:10% line:80%
        Hello WebVTT
        Second line

        01:02:03.400 --> 01:02:06.050 size:60%
        Long timestamp cue
        """

        let srt = SubtitleConverter.convert(text: vtt, from: .webVTT, to: .srt)
        #expect(srt == """
        1
        00:01:02,345 --> 00:01:05,678
        Hello WebVTT
        Second line

        2
        01:02:03,400 --> 01:02:06,050
        Long timestamp cue

        """)
    }

    @Test("Converts ASS/SSA to SRT and WebVTT: strips tags/drawing, translates \\N/\\h, skips Comments/empty, stable sorts")
    func assToSRTAndWebVTT() throws {
        let ass = """
        [Script Info]
        ScriptType: v4.00+

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:00.50,0:00:01.00,Default,,0,0,0,,Comment line ignored
        Dialogue: 0,0:00:05.05,0:00:07.20,Default,,0,0,0,,{\\an8\\pos(320,50)}Later line\\NSecond\\hline
        Dialogue: 0,0:00:01.25,0:00:03.00,Default,,0,0,0,,{\\fnArial\\b1}First at 1.25s, with comma
        Dialogue: 0,0:00:01.25,0:00:03.50,Default,,0,0,0,,Second at same 1.25s\\n(order preserved)
        Dialogue: 0,0:00:02.00,0:00:04.00,Default,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100 0 100{\\p0}
        Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,{\\pos(10,10)}{\\fnEmptyOnly}\u{20}\u{20}
        Dialogue: 0,0:00:04.00,0:00:04.50,Default,,0,0,0,,Before {\\p1}m 0 0 l 10 10{\\p0}After
        """

        // Encode as UTF-16 LE with BOM to verify BOM-aware Data conversion path too
        var utf16LE = Data([0xFF, 0xFE])
        utf16LE.append(try #require(ass.data(using: .utf16LittleEndian)))

        let srt = SubtitleConverter.convert(data: utf16LE, from: .ass, to: .srt)
        #expect(srt == """
        1
        00:00:01,250 --> 00:00:03,000
        First at 1.25s, with comma

        2
        00:00:01,250 --> 00:00:03,500
        Second at same 1.25s
        (order preserved)

        3
        00:00:04,000 --> 00:00:04,500
        Before After

        4
        00:00:05,050 --> 00:00:07,200
        Later line
        Second line

        """)

        let vtt = SubtitleConverter.convert(text: ass, from: .ssa, to: .webVTT)
        #expect(vtt == """
        WEBVTT

        00:00:01.250 --> 00:00:03.000
        First at 1.25s, with comma

        00:00:01.250 --> 00:00:03.500
        Second at same 1.25s
        (order preserved)

        00:00:04.000 --> 00:00:04.500
        Before After

        00:00:05.050 --> 00:00:07.200
        Later line
        Second line

        """)
    }

    @Test("Tracks with bitmap subtitle codecs return nil from targetExtension(for:conversionFormat:)")
    func bitmapTracksNotConverted() {
        let pgs = MKVTrack(id: 3, type: .subtitles, typeIndex: 1, codec: "HDMV PGS", codecID: "S_HDMV/PGS", language: "eng")
        let vobsub = MKVTrack(id: 4, type: .subtitles, typeIndex: 2, codec: "VobSub", codecID: "S_VOBSUB", language: "eng")
        let dvb = MKVTrack(id: 5, type: .subtitles, typeIndex: 3, codec: "DVB", codecID: "S_DVBSUB", language: "eng")
        let audio = MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS", language: "jpn")

        for track in [pgs, vobsub, dvb, audio] {
            #expect(SubtitleConverter.targetExtension(for: track, conversionFormat: .srt) == nil)
            #expect(SubtitleConverter.targetExtension(for: track, conversionFormat: .webVTT) == nil)
        }
    }

    @Test("Oversized timestamps drop only their own cue instead of overflowing", arguments: [
        "9223372036854775807:00:00", "00:9223372036854775807:00", "00:00:9223372036854775807"
    ])
    func oversizedTimestamps(_ time: String) {
        let srt = "1\n\(time),000 --> \(time),500\nBad\n\n2\n00:00:01,000 --> 00:00:02,000\nGood\n"
        #expect(SubtitleConverter.parseSRT(srt).map(\.text) == ["Good"])

        let ass = """
        [Events]
        Format: Start, End, Text
        Dialogue: \(time).00,\(time).50,Bad
        Dialogue: 0:00:01.00,0:00:02.00,Good
        """
        #expect(SubtitleConverter.parseASS(ass).map(\.text) == ["Good"])
    }
}
