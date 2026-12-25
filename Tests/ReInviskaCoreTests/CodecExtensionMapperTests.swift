import ReInviskaCore
import Testing

@Suite("CodecExtensionMapper")
struct CodecExtensionMapperTests {
    struct CodecCase: Sendable, CustomTestStringConvertible {
        let codecID: String
        let expectedExtension: String
        let expectedCompanions: [String]
        let expectedRaw: Bool

        init(
            _ codecID: String,
            _ expectedExtension: String,
            companions: [String] = [],
            raw: Bool = false
        ) {
            self.codecID = codecID
            self.expectedExtension = expectedExtension
            self.expectedCompanions = companions
            self.expectedRaw = raw
        }

        var testDescription: String { "\(codecID) -> .\(expectedExtension)" }
    }

    @Test(
        "Maps every documented video codec accurately",
        arguments: [
            CodecCase("V_MPEG4/ISO/AVC", "h264"),
            CodecCase("V_MPEGH/ISO/HEVC", "h265"),
            CodecCase("V_AV1", "ivf"),
            CodecCase("V_VP8", "ivf"),
            CodecCase("V_VP9", "ivf"),
            CodecCase("V_MPEG1", "mpg"),
            CodecCase("V_MPEG2", "mpg"),
            CodecCase("V_THEORA", "ogg"),
            CodecCase("V_REAL/RV10", "rm"),
            CodecCase("V_REAL/RV20", "rm"),
            CodecCase("V_REAL/RV30", "rm"),
            CodecCase("V_REAL/RV40", "rm"),
            CodecCase("V_VC1", "vc1"),
            CodecCase("V_MS/VFW/FOURCC", "avi")
        ]
    )
    func videoCodecs(testCase: CodecCase) {
        let mapping = CodecExtensionMapper.mapping(for: testCase.codecID)
        #expect(mapping.fileExtension == testCase.expectedExtension)
        #expect(mapping.companionExtensions == testCase.expectedCompanions)
        #expect(mapping.requiresRawMode == testCase.expectedRaw)
        #expect(CodecExtensionMapper.fileExtension(for: testCase.codecID) == testCase.expectedExtension)
    }

    @Test(
        "Maps every documented audio codec accurately",
        arguments: [
            CodecCase("A_TRUEHD", "thd"),
            CodecCase("A_MLP", "mlp"),
            CodecCase("A_EAC3", "eac3"),
            CodecCase("A_AC3", "ac3"),
            CodecCase("A_DTS", "dts"),
            CodecCase("A_DTS/EXPRESS", "dts"),
            CodecCase("A_DTS/LOSSLESS", "dts"),
            CodecCase("A_OPUS", "opus"),
            CodecCase("A_FLAC", "flac"),
            CodecCase("A_AAC", "aac"),
            CodecCase("A_AAC/MPEG4/LC", "aac"),
            CodecCase("A_AAC/MPEG2/LC/SBR", "aac"),
            CodecCase("A_ALAC", "caf"),
            CodecCase("A_VORBIS", "ogg"),
            CodecCase("A_MPEG/L3", "mp3"),
            CodecCase("A_MPEG/L2", "mp2"),
            CodecCase("A_MPEG/L1", "mp1"),
            CodecCase("A_PCM/INT/LIT", "wav"),
            CodecCase("A_PCM/INT/BIG", "wav"),
            CodecCase("A_PCM/FLOAT/IEEE", "wav"),
            CodecCase("A_TTA1", "tta"),
            CodecCase("A_WAVPACK4", "wv"),
            CodecCase("A_REAL/14_4", "rm"),
            CodecCase("A_REAL/28_8", "rm"),
            CodecCase("A_REAL/COOK", "rm"),
            CodecCase("A_REAL/SIPR", "rm"),
            CodecCase("A_REAL/ATRC", "rm"),
            CodecCase("A_REAL/RALF", "rm")
        ]
    )
    func audioCodecs(testCase: CodecCase) {
        let mapping = CodecExtensionMapper.mapping(for: testCase.codecID)
        #expect(mapping.fileExtension == testCase.expectedExtension)
        #expect(mapping.companionExtensions == testCase.expectedCompanions)
        #expect(mapping.requiresRawMode == testCase.expectedRaw)
        #expect(CodecExtensionMapper.fileExtension(for: testCase.codecID) == testCase.expectedExtension)
    }

    @Test(
        "Maps every documented subtitle codec accurately",
        arguments: [
            CodecCase("S_TEXT/UTF8", "srt"),
            CodecCase("S_TEXT/ASCII", "srt"),
            CodecCase("S_TEXT/ASS", "ass"),
            CodecCase("S_ASS", "ass"),
            CodecCase("S_TEXT/SSA", "ssa"),
            CodecCase("S_SSA", "ssa"),
            CodecCase("S_HDMV/PGS", "sup"),
            CodecCase("S_HDMV/TEXTST", "textst"),
            CodecCase("S_TEXT/WEBVTT", "vtt"),
            CodecCase("S_VOBSUB", "sub", companions: ["idx"]),
            CodecCase("S_DVBSUB", "dvbsub"),
            CodecCase("S_TEXT/USF", "usf"),
            CodecCase("S_KATE", "ogg")
        ]
    )
    func subtitleCodecs(testCase: CodecCase) {
        let mapping = CodecExtensionMapper.mapping(for: testCase.codecID)
        #expect(mapping.fileExtension == testCase.expectedExtension)
        #expect(mapping.companionExtensions == testCase.expectedCompanions)
        #expect(mapping.requiresRawMode == testCase.expectedRaw)
        #expect(CodecExtensionMapper.fileExtension(for: testCase.codecID) == testCase.expectedExtension)
    }

    @Test(
        "Case-insensitive normalization and unknown raw .bin fallback",
        arguments: [
            CodecCase("  v_mpegh/iso/hevc  ", "h265"),
            CodecCase("a_truehd", "thd"),
            CodecCase("a_mlp", "mlp"),
            CodecCase("a_pcm/float/ieee", "wav"),
            CodecCase("a_real/cook", "rm"),
            CodecCase("s_hdmv/textst", "textst"),
            CodecCase("s_text/ascii", "srt"),
            CodecCase("s_ass", "ass"),
            CodecCase("s_ssa", "ssa"),
            CodecCase("s_text/webvtt", "vtt"),
            CodecCase("a_aac/mpeg4/sbr", "aac"),
            CodecCase("v_real/rv20", "rm"),
            CodecCase("v_vc1", "vc1"),
            CodecCase("s_vobsub", "sub", companions: ["idx"]),
            CodecCase("X_CUSTOM/UNKNOWN", "bin", raw: true),
            CodecCase("A_REAL/", "bin", raw: true),
            CodecCase("V_REAL/", "bin", raw: true),
            CodecCase("A_AAC/", "bin", raw: true),
            CodecCase("A_DTS/", "bin", raw: true),
            CodecCase("", "bin", raw: true),
            CodecCase("   ", "bin", raw: true)
        ]
    )
    func caseInsensitivityAndFallback(testCase: CodecCase) {
        let mapping = CodecExtensionMapper.mapping(for: testCase.codecID)
        #expect(mapping.fileExtension == testCase.expectedExtension)
        #expect(mapping.companionExtensions == testCase.expectedCompanions)
        #expect(mapping.requiresRawMode == testCase.expectedRaw)
        #expect(CodecExtensionMapper.requiresRawMode(for: testCase.codecID) == testCase.expectedRaw)
    }

    struct VFWFourCCCase: Sendable, CustomTestStringConvertible {
        let label: String
        let codecPrivateData: String?
        let explicitFourCC: String?
        let expectedFourCC: String?
        let expectedExtension: String

        var testDescription: String { "\(label) -> .\(expectedExtension)" }
    }

    /// Builds a minimal 40-byte Windows BITMAPINFOHEADER hex payload with `fourCCHex` at bytes 16..19.
    private static func bitmapInfoHeaderHex(fourCCHex: String) -> String {
        // biSize=40, biWidth=1920, biHeight=1080, biPlanes=1, biBitCount=24 (16 bytes = 32 hex chars)
        let prefix = "28000000800700003804000001001800"
        let suffix = String(repeating: "00", count: 20)
        return prefix + fourCCHex + suffix
    }

    @Test(
        "Inspects V_MS/VFW/FOURCC BITMAPINFOHEADER FourCC for WVC1 vs non-VC-1",
        arguments: [
            VFWFourCCCase(
                label: "WVC1 uppercase hex",
                codecPrivateData: bitmapInfoHeaderHex(fourCCHex: "57564331"),
                explicitFourCC: nil,
                expectedFourCC: "WVC1",
                expectedExtension: "vc1"
            ),
            VFWFourCCCase(
                label: "wvc1 lowercase ASCII hex",
                codecPrivateData: bitmapInfoHeaderHex(fourCCHex: "77766331"),
                explicitFourCC: nil,
                expectedFourCC: "wvc1",
                expectedExtension: "vc1"
            ),
            VFWFourCCCase(
                label: "WVC1 with whitespace in hex",
                codecPrivateData: "28000000 80070000 38040000 01001800 57564331 00000000",
                explicitFourCC: nil,
                expectedFourCC: "WVC1",
                expectedExtension: "vc1"
            ),
            VFWFourCCCase(
                label: "DIVX FourCC maps to avi",
                codecPrivateData: bitmapInfoHeaderHex(fourCCHex: "44495658"),
                explicitFourCC: nil,
                expectedFourCC: "DIVX",
                expectedExtension: "avi"
            ),
            VFWFourCCCase(
                label: "XVID FourCC maps to avi",
                codecPrivateData: bitmapInfoHeaderHex(fourCCHex: "58564944"),
                explicitFourCC: nil,
                expectedFourCC: "XVID",
                expectedExtension: "avi"
            ),
            VFWFourCCCase(
                label: "Non-printable BI_RGB FourCC maps to avi",
                codecPrivateData: bitmapInfoHeaderHex(fourCCHex: "00000000"),
                explicitFourCC: nil,
                expectedFourCC: nil,
                expectedExtension: "avi"
            ),
            VFWFourCCCase(
                label: "Truncated codec_private_data maps to avi",
                codecPrivateData: "280000008007000057564331",
                explicitFourCC: nil,
                expectedFourCC: nil,
                expectedExtension: "avi"
            ),
            VFWFourCCCase(
                label: "Malformed non-hex payload maps to avi",
                codecPrivateData: String(repeating: "ZZ", count: 24),
                explicitFourCC: nil,
                expectedFourCC: nil,
                expectedExtension: "avi"
            ),
            VFWFourCCCase(
                label: "Explicit vfwFourCC lowercase wvc1",
                codecPrivateData: nil,
                explicitFourCC: "wvc1",
                expectedFourCC: nil,
                expectedExtension: "vc1"
            ),
            VFWFourCCCase(
                label: "Explicit vfwFourCC MJPG",
                codecPrivateData: nil,
                explicitFourCC: "MJPG",
                expectedFourCC: nil,
                expectedExtension: "avi"
            )
        ]
    )
    func vfwFourCCDetection(testCase: VFWFourCCCase) {
        #expect(CodecExtensionMapper.extractVFWFourCC(from: testCase.codecPrivateData) == testCase.expectedFourCC)
        let mapping = CodecExtensionMapper.mapping(
            for: "V_MS/VFW/FOURCC",
            codecPrivateData: testCase.codecPrivateData,
            vfwFourCC: testCase.explicitFourCC
        )
        #expect(mapping.fileExtension == testCase.expectedExtension)
        #expect(mapping.requiresRawMode == false)
        #expect(
            CodecExtensionMapper.fileExtension(
                for: "V_MS/VFW/FOURCC",
                codecPrivateData: testCase.codecPrivateData,
                vfwFourCC: testCase.explicitFourCC
            ) == testCase.expectedExtension
        )

        let track = MKVTrack(
            id: 0,
            type: .video,
            typeIndex: 1,
            codec: "VFW",
            codecID: "V_MS/VFW/FOURCC",
            codecPrivateData: testCase.codecPrivateData,
            vfwFourCC: testCase.explicitFourCC
        )
        #expect(CodecExtensionMapper.fileExtension(for: track) == testCase.expectedExtension)
    }

    @Test("Does not interpret non-VFW codec_private_data as a VFW FourCC")
    func nonVFWCodecPrivateDataIgnored() {
        let wvc1Hex = Self.bitmapInfoHeaderHex(fourCCHex: "57564331")
        #expect(CodecExtensionMapper.extractVFWFourCC(from: wvc1Hex, forCodecID: "V_MPEGH/ISO/HEVC") == nil)
        let track = MKVTrack(
            id: 0,
            type: .video,
            typeIndex: 1,
            codec: "HEVC",
            codecID: "V_MPEGH/ISO/HEVC",
            codecPrivateData: wvc1Hex
        )
        #expect(track.vfwFourCC == nil)
        #expect(CodecExtensionMapper.fileExtension(for: track) == "h265")
    }

    @Test(
        "Maps companion extensions by extension and codec ID",
        arguments: [
            ("sub", ["idx"]),
            (".sub", ["idx"]),
            ("SUB", ["idx"]),
            (" .Sub ", ["idx"]),
            ("srt", []),
            ("ass", []),
            ("sup", []),
            ("idx", []),
            ("bin", []),
            ("", [])
        ]
    )
    func companionExtensionsByExtension(ext: String, expected: [String]) {
        #expect(CodecExtensionMapper.companionExtensions(forExtension: ext) == expected)
    }

    @Test(
        "Maps companion extensions by codec ID",
        arguments: [
            ("S_VOBSUB", ["idx"]),
            ("  s_vobsub  ", ["idx"]),
            ("S_TEXT/UTF8", []),
            ("S_HDMV/PGS", []),
            ("S_HDMV/TEXTST", []),
            ("X_UNKNOWN", [])
        ]
    )
    func companionExtensionsByCodecID(codecID: String, expected: [String]) {
        #expect(CodecExtensionMapper.companionExtensions(forCodecID: codecID) == expected)
    }
}
