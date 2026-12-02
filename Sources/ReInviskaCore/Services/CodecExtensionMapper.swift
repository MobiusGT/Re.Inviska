import Foundation

public enum CodecExtensionMapper: Sendable {
    private static let exactMappings: [String: String] = [
        // Video
        "V_MPEG4/ISO/AVC": "h264",
        "V_MPEGH/ISO/HEVC": "h265",
        "V_AV1": "ivf",
        "V_VP8": "ivf",
        "V_VP9": "ivf",
        "V_MPEG1": "mpg",
        "V_MPEG2": "mpg",
        "V_THEORA": "ogg",
        "V_MS/VFW/FOURCC": "avi",

        // Audio
        "A_TRUEHD": "thd",
        "A_EAC3": "eac3",
        "A_AC3": "ac3",
        "A_DTS": "dts",
        "A_OPUS": "opus",
        "A_FLAC": "flac",
        "A_AAC": "aac",
        "A_MPEG/L3": "mp3",
        "A_MPEG/L2": "mp2",
        "A_VORBIS": "ogg",
        "A_PCM/INT/LIT": "wav",
        "A_PCM/INT/BIG": "wav",
        "A_TTA1": "tta",
        "A_WAVPACK4": "wv",
        "A_ALAC": "caf",

        // Subtitles
        "S_TEXT/UTF8": "srt",
        "S_TEXT/ASS": "ass",
        "S_TEXT/SSA": "ssa",
        "S_TEXT/WEBVTT": "vtt",
        "S_TEXT/USF": "usf",
        "S_HDMV/PGS": "sup",
        "S_VOBSUB": "sub",
        "S_DVBSUB": "dvbsub",
        "S_KATE": "ogg"
    ]

    private static let prefixMappings: [(prefix: String, ext: String)] = [
        ("V_REAL/", "rm"),
        ("A_DTS/", "dts"),
        ("A_AAC", "aac")
    ]

    /// Maps a Matroska codec_id (case-insensitive exact match, then prefix match) to a file extension.
    /// Always falls back to `"bin"` (never `"unknown"`).
    public static func fileExtension(for codecID: String) -> String {
        let normalized = codecID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else {
            return "bin"
        }

        if let exact = exactMappings[normalized] {
            return exact
        }

        for entry in prefixMappings where normalized.hasPrefix(entry.prefix) {
            return entry.ext
        }

        return "bin"
    }
}
