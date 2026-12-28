import Foundation

enum TrackDisplay {
    struct Badge: Identifiable {
        enum Kind {
            case language, codec, resolution, frameRate, channels, sampleRate, bitRate, duration
            case defaultTrack, forced, sdh, commentary, original
        }
        let id: Kind
        let title: String
        var isFlag: Bool {
            switch id {
            case .defaultTrack, .forced, .sdh, .commentary, .original: true
            default: false
            }
        }
    }

    static func language(_ track: MKVTrack, locale: Locale = .current) -> String? {
        for candidate in [track.language, track.languageIETF] {
            guard let code = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !code.isEmpty, code.lowercased().split(separator: "-").first != "und" else { continue }
            let lookup = FilenameFormatter.iso639_1Code(from: code) ?? code
            return locale.localizedString(forLanguageCode: lookup) ?? code
        }
        return nil
    }

    /// Keep selection presets and Batch Extract independent of display abbreviations.
    static func codec(_ track: MKVTrack) -> String {
        let label = track.normalizedCodecLabel
        switch label.uppercased() {
        case "HEVC", "H.265", "HEVC/H.265/MPEG-H": return "H.265"
        case "AVC", "H.264", "AVC/H.264/MPEG-4", "MPEG-4P10/AVC/H.264": return "H.264"
        case "E-AC-3", "EAC3": return "EAC3"
        case "AC-3", "AC3": return "AC3"
        case "TRUEHD", "TRUEHD ATMOS": return track.codec.localizedCaseInsensitiveContains("Atmos") ? "TrueHD Atmos" : "TrueHD"
        case "DTS", "DTS-HD", "DTS-HD MASTER AUDIO":
            return track.codec.localizedCaseInsensitiveContains("DTS-HD Master Audio") ? "DTS-HD MA" : label
        case "SUBRIP/SRT", "SUBRIP": return "SRT"
        case "HDMV PGS": return "PGS"
        case "SUBSTATIONALPHA": return "ASS"
        case "WEBVTT": return "VTT"
        default: return label
        }
    }

    static func resolution(_ dimensions: String) -> String? {
        let parts = dimensions.split(omittingEmptySubsequences: false) { "xX×".contains($0) }
        guard parts.count == 2, let width = Int(parts[0]), let height = Int(parts[1]),
              width > 0, height > 0 else { return nil }
        switch (width, height) {
        case (3800..., ...2160), (_, 2150...2170): return "UHD"
        case (2560, 1440): return "1440p"
        case (1920, ...1080), (_, 1070...1090): return "1080p"
        case (1280, ...720): return "720p"
        case (720, 576): return "576p"
        case (720, 480), (640, 480): return "480p"
        default: return "\(width)×\(height)"
        }
    }

    static func badges(_ track: MKVTrack, density: TrackDisplayDensity, locale: Locale = .current) -> [Badge] {
        var result: [Badge] = []
        func add(_ kind: Badge.Kind, _ text: String?) {
            if let text, !text.isEmpty { result.append(Badge(id: kind, title: text)) }
        }
        func number(_ value: Double, digits: Int = 2) -> String {
            value.formatted(.number.locale(locale).precision(.fractionLength(0...digits)))
        }

        add(.language, language(track, locale: locale))
        add(.codec, codec(track))
        if density == .detailed {
            add(.resolution, track.pixelDimensions.flatMap(resolution))
            if track.type == .video, let ns = track.defaultDuration, ns > 0 {
                add(.frameRate, "\(number(1e9 / Double(ns))) fps")
            }
            if let channels = track.audioChannels, channels > 0 {
                let layout = switch channels {
                case 8: "7.1"
                case 6: "5.1"
                case 2: "2.0"
                case 1: "1.0"
                default: "\(channels) ch"
                }
                add(.channels, layout)
            }
            if let hz = track.audioSamplingFrequency, hz > 0 {
                add(.sampleRate, "\(number(Double(hz) / 1000, digits: 3)) kHz")
            }
            if let bps = track.tagBPS, bps > 0 {
                add(.bitRate, bps >= 1_000_000
                    ? "\(number(Double(bps) / 1e6, digits: 1)) Mb/s"
                    : "\(number(Double(bps) / 1000)) kb/s")
            }
            if let duration = track.tagDuration?.split(separator: ".").first {
                add(.duration, String(duration))
            }
        }
        if track.isDefault { add(.defaultTrack, localized("Default")) }
        if track.isForced { add(.forced, localized("Forced")) }
        if track.isHearingImpaired { add(.sdh, "SDH") }
        if track.isCommentary { add(.commentary, localized("Commentary")) }
        if density == .detailed && track.isOriginal { add(.original, localized("Original")) }
        return result
    }

    /// Filter copies so matches in collapsed files are visible without changing
    /// disclosure or selection in the extraction model.
    static func filteredFiles(
        _ files: [MKVFile], query: String, collapsed: Set<UUID> = [], locale: Locale = .current
    ) -> [MKVFile] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return files }
        func matches(_ text: String) -> Bool {
            text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
        }
        return files.compactMap { file in
            var result = file
            if !matches(file.fileName) {
                result.tracks = file.tracks.filter { track in
                    matches(track.trackName ?? "") || matches(track.codecDisplay) || matches(track.codecID)
                        || matches(track.normalizedCodecLabel) || matches(track.languageIETF ?? "")
                        || matches(track.displayLanguage) || matches(codec(track))
                        || matches(language(track, locale: locale) ?? "")
                }
                guard !result.tracks.isEmpty else { return nil }
                result.chaptersCount = 0
                result.hasTags = false
                result.hasCuesheet = false
                result.attachments = []
            }
            result.isExpanded = !collapsed.contains(file.id)
            return result
        }
    }
}
