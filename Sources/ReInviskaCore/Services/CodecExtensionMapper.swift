import Foundation

/// Resolved output mapping for a Matroska track `codec_id`.
public struct CodecMapping: Equatable, Hashable, Sendable {
    public let fileExtension: String
    public let companionExtensions: [String]
    public let requiresRawMode: Bool

    public init(
        fileExtension: String,
        companionExtensions: [String] = [],
        requiresRawMode: Bool = false
    ) {
        self.fileExtension = fileExtension
        self.companionExtensions = companionExtensions
        self.requiresRawMode = requiresRawMode
    }
}

public enum CodecExtensionMapper: Sendable {
    private static let vfwCodecID = "V_MS/VFW/FOURCC"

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
        "V_VC1": "vc1",

        // Audio
        "A_TRUEHD": "thd",
        "A_MLP": "mlp",
        "A_EAC3": "eac3",
        "A_AC3": "ac3",
        "A_DTS": "dts",
        "A_OPUS": "opus",
        "A_FLAC": "flac",
        "A_AAC": "aac",
        "A_ALAC": "caf",
        "A_VORBIS": "ogg",
        "A_MPEG/L3": "mp3",
        "A_MPEG/L2": "mp2",
        "A_MPEG/L1": "mp1",
        "A_PCM/INT/LIT": "wav",
        "A_PCM/INT/BIG": "wav",
        "A_PCM/FLOAT/IEEE": "wav",
        "A_TTA1": "tta",
        "A_WAVPACK4": "wv",

        // Subtitles
        "S_TEXT/UTF8": "srt",
        "S_TEXT/ASCII": "srt",
        "S_TEXT/ASS": "ass",
        "S_ASS": "ass",
        "S_TEXT/SSA": "ssa",
        "S_SSA": "ssa",
        "S_HDMV/PGS": "sup",
        "S_HDMV/TEXTST": "textst",
        "S_TEXT/WEBVTT": "vtt",
        "S_VOBSUB": "sub",
        "S_DVBSUB": "dvbsub",
        "S_TEXT/USF": "usf",
        "S_KATE": "ogg"
    ]

    private static let prefixMappings: [(prefix: String, ext: String)] = [
        ("V_REAL/", "rm"),
        ("A_DTS/", "dts"),
        ("A_AAC/", "aac"),
        ("A_REAL/", "rm")
    ]

    /// Maps a Matroska `codec_id` (case-insensitive) and optional VFW `BITMAPINFOHEADER` FourCC /
    /// `codec_private_data` hex payload to its full output mapping (`fileExtension`, `companionExtensions`,
    /// and `requiresRawMode`). Unknown or empty codec IDs map to `bin` with `requiresRawMode = true`.
    public static func mapping(
        for codecID: String,
        codecPrivateData: String? = nil,
        vfwFourCC: String? = nil
    ) -> CodecMapping {
        let normalized = codecID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !normalized.isEmpty else {
            return CodecMapping(fileExtension: "bin", requiresRawMode: true)
        }

        if normalized == vfwCodecID {
            let trimmedFourCC = vfwFourCC?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedFourCC = (trimmedFourCC?.isEmpty == false ? trimmedFourCC : nil)
                ?? extractVFWFourCC(from: codecPrivateData)
            if resolvedFourCC?.uppercased() == "WVC1" {
                return CodecMapping(fileExtension: "vc1")
            }
            return CodecMapping(fileExtension: "avi")
        }

        if let exact = exactMappings[normalized] {
            return CodecMapping(
                fileExtension: exact,
                companionExtensions: companionExtensions(forExtension: exact),
                requiresRawMode: false
            )
        }

        for entry in prefixMappings
        where normalized.hasPrefix(entry.prefix) && normalized.count > entry.prefix.count {
            return CodecMapping(
                fileExtension: entry.ext,
                companionExtensions: companionExtensions(forExtension: entry.ext),
                requiresRawMode: false
            )
        }

        return CodecMapping(fileExtension: "bin", requiresRawMode: true)
    }

    /// Maps a parsed `MKVTrack` (using its `codecID`, `codecPrivateData`, and `vfwFourCC`).
    public static func mapping(for track: MKVTrack) -> CodecMapping {
        mapping(
            for: track.codecID,
            codecPrivateData: track.codecPrivateData,
            vfwFourCC: track.vfwFourCC
        )
    }

    /// Maps a Matroska `codec_id` to its output file extension, falling back to `"bin"`.
    public static func fileExtension(for codecID: String) -> String {
        mapping(for: codecID).fileExtension
    }

    /// Maps a Matroska `codec_id` with VFW `codec_private_data` / `vfwFourCC` inspection.
    public static func fileExtension(
        for codecID: String,
        codecPrivateData: String?,
        vfwFourCC: String? = nil
    ) -> String {
        mapping(for: codecID, codecPrivateData: codecPrivateData, vfwFourCC: vfwFourCC).fileExtension
    }

    /// Maps an `MKVTrack` to its output file extension, inspecting VFW FourCC when applicable.
    public static func fileExtension(for track: MKVTrack) -> String {
        mapping(for: track).fileExtension
    }

    /// Returns `true` when `codecID` is unrecognized and must be extracted with `mkvextract --raw`.
    public static func requiresRawMode(for codecID: String) -> Bool {
        mapping(for: codecID).requiresRawMode
    }

    /// Returns implicit sidecar extensions written by `mkvextract` alongside `fileExtension`
    /// (for example, `"sub"` → `["idx"]` for VobSub).
    public static func companionExtensions(forExtension fileExtension: String) -> [String] {
        var normalized = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.hasPrefix(".") {
            normalized.removeFirst()
        }
        switch normalized {
        case "sub":
            return ["idx"]
        default:
            return []
        }
    }

    /// Returns implicit sidecar extensions written by `mkvextract` for `codecID`
    /// (for example, `"S_VOBSUB"` → `["idx"]`).
    public static func companionExtensions(forCodecID codecID: String) -> [String] {
        mapping(for: codecID).companionExtensions
    }

    /// Extracts the 4-character ASCII `BITMAPINFOHEADER.biCompression` FourCC from bytes `16..19`
    /// (hex characters `32..<40`) of a `codec_private_data` hex string.
    public static func extractVFWFourCC(from codecPrivateData: String?) -> String? {
        guard let raw = codecPrivateData else { return nil }
        let hex = String(raw.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
        guard hex.count >= 40, hex.count.isMultiple(of: 2) else { return nil }

        let bytes = Array(hex.utf8)
        // Validate every hex digit up through byte 19 (and the full payload) so malformed strings return nil.
        guard bytes.allSatisfy(isASCIIHexDigit) else { return nil }

        var fourCCBytes: [UInt8] = []
        fourCCBytes.reserveCapacity(4)
        for byteOffset in 16..<20 {
            let hiIdx = byteOffset * 2
            guard let hi = hexNibble(bytes[hiIdx]),
                  let lo = hexNibble(bytes[hiIdx + 1]) else {
                return nil
            }
            let value = (hi << 4) | lo
            // Require printable ASCII (0x20...0x7E) for a valid FourCC code.
            guard (0x20...0x7E).contains(value) else { return nil }
            fourCCBytes.append(value)
        }

        return String(decoding: fourCCBytes, as: UTF8.self)
    }

    /// Extracts a VFW FourCC from `codecPrivateData` only when `codecID` is `V_MS/VFW/FOURCC`.
    public static func extractVFWFourCC(from codecPrivateData: String?, forCodecID codecID: String) -> String? {
        guard codecID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == vfwCodecID else {
            return nil
        }
        return extractVFWFourCC(from: codecPrivateData)
    }

    private static func isASCIIHexDigit(_ byte: UInt8) -> Bool {
        hexNibble(byte) != nil
    }

    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: byte - 0x30          // '0'...'9'
        case 0x41...0x46: byte - 0x41 + 10     // 'A'...'F'
        case 0x61...0x66: byte - 0x61 + 10     // 'a'...'f'
        default: nil
        }
    }
}
