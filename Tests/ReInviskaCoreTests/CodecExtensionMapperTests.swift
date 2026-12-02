import ReInviskaCore
import Testing

@Suite("CodecExtensionMapper")
struct CodecExtensionMapperTests {
    @Test("Maps every video codec accurately")
    func videoCodecs() {
        #expect(CodecExtensionMapper.fileExtension(for: "V_MPEG4/ISO/AVC") == "h264")
        #expect(CodecExtensionMapper.fileExtension(for: "V_MPEGH/ISO/HEVC") == "h265")
        #expect(CodecExtensionMapper.fileExtension(for: "V_AV1") == "ivf")
        #expect(CodecExtensionMapper.fileExtension(for: "V_VP8") == "ivf")
        #expect(CodecExtensionMapper.fileExtension(for: "V_VP9") == "ivf")
        #expect(CodecExtensionMapper.fileExtension(for: "V_MPEG1") == "mpg")
        #expect(CodecExtensionMapper.fileExtension(for: "V_MPEG2") == "mpg")
        #expect(CodecExtensionMapper.fileExtension(for: "V_THEORA") == "ogg")
        #expect(CodecExtensionMapper.fileExtension(for: "V_MS/VFW/FOURCC") == "avi")
        #expect(CodecExtensionMapper.fileExtension(for: "V_REAL/RV40") == "rm")
        #expect(CodecExtensionMapper.fileExtension(for: "V_REAL/RV30") == "rm")
    }

    @Test("Maps every audio codec accurately")
    func audioCodecs() {
        #expect(CodecExtensionMapper.fileExtension(for: "A_TRUEHD") == "thd")
        #expect(CodecExtensionMapper.fileExtension(for: "A_EAC3") == "eac3")
        #expect(CodecExtensionMapper.fileExtension(for: "A_AC3") == "ac3")
        #expect(CodecExtensionMapper.fileExtension(for: "A_DTS") == "dts")
        #expect(CodecExtensionMapper.fileExtension(for: "A_DTS/EXPRESS") == "dts")
        #expect(CodecExtensionMapper.fileExtension(for: "A_DTS/LOSSLESS") == "dts")
        #expect(CodecExtensionMapper.fileExtension(for: "A_OPUS") == "opus")
        #expect(CodecExtensionMapper.fileExtension(for: "A_FLAC") == "flac")
        #expect(CodecExtensionMapper.fileExtension(for: "A_AAC") == "aac")
        #expect(CodecExtensionMapper.fileExtension(for: "A_AAC/MPEG4/LC") == "aac")
        #expect(CodecExtensionMapper.fileExtension(for: "A_AAC/MPEG2/LC/SBR") == "aac")
        #expect(CodecExtensionMapper.fileExtension(for: "A_MPEG/L3") == "mp3")
        #expect(CodecExtensionMapper.fileExtension(for: "A_MPEG/L2") == "mp2")
        #expect(CodecExtensionMapper.fileExtension(for: "A_VORBIS") == "ogg")
        #expect(CodecExtensionMapper.fileExtension(for: "A_PCM/INT/LIT") == "wav")
        #expect(CodecExtensionMapper.fileExtension(for: "A_PCM/INT/BIG") == "wav")
        #expect(CodecExtensionMapper.fileExtension(for: "A_TTA1") == "tta")
        #expect(CodecExtensionMapper.fileExtension(for: "A_WAVPACK4") == "wv")
        #expect(CodecExtensionMapper.fileExtension(for: "A_ALAC") == "caf")
    }

    @Test("Maps every subtitle codec accurately")
    func subtitleCodecs() {
        #expect(CodecExtensionMapper.fileExtension(for: "S_TEXT/UTF8") == "srt")
        #expect(CodecExtensionMapper.fileExtension(for: "S_TEXT/ASS") == "ass")
        #expect(CodecExtensionMapper.fileExtension(for: "S_TEXT/SSA") == "ssa")
        #expect(CodecExtensionMapper.fileExtension(for: "S_TEXT/WEBVTT") == "vtt")
        #expect(CodecExtensionMapper.fileExtension(for: "S_TEXT/USF") == "usf")
        #expect(CodecExtensionMapper.fileExtension(for: "S_HDMV/PGS") == "sup")
        #expect(CodecExtensionMapper.fileExtension(for: "S_VOBSUB") == "sub")
        #expect(CodecExtensionMapper.fileExtension(for: "S_DVBSUB") == "dvbsub")
        #expect(CodecExtensionMapper.fileExtension(for: "S_KATE") == "ogg")
    }

    @Test("Case-insensitive matching and bin fallback")
    func caseInsensitivityAndFallback() {
        #expect(CodecExtensionMapper.fileExtension(for: "  v_mpegh/iso/hevc  ") == "h265")
        #expect(CodecExtensionMapper.fileExtension(for: "a_truehd") == "thd")
        #expect(CodecExtensionMapper.fileExtension(for: "s_text/webvtt") == "vtt")
        #expect(CodecExtensionMapper.fileExtension(for: "a_aac/mpeg4/sbr") == "aac")
        #expect(CodecExtensionMapper.fileExtension(for: "v_real/rv20") == "rm")

        #expect(CodecExtensionMapper.fileExtension(for: "X_CUSTOM/UNKNOWN") == "bin")
        #expect(CodecExtensionMapper.fileExtension(for: "") == "bin")
        #expect(CodecExtensionMapper.fileExtension(for: "   ") == "bin")
    }
}
