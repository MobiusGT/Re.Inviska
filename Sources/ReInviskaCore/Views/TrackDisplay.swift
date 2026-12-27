import Foundation

enum TrackDisplay {
    static func language(_ track: MKVTrack, locale: Locale = .current) -> String {
        let raw = track.displayLanguage
        let fallback = track.languageIETF?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let code = raw.lowercased() == "und" && !fallback.isEmpty ? fallback : raw
        guard let lookup = FilenameFormatter.iso639_1Code(from: code),
              let name = locale.localizedString(forLanguageCode: lookup),
              name.caseInsensitiveCompare(code) != .orderedSame else { return code }
        return "\(code) (\(name))"
    }

    static func metadata(_ track: MKVTrack, locale: Locale = .current) -> String {
        func number(_ value: Double) -> String {
            value.formatted(.number.locale(locale).precision(.fractionLength(0...3)))
        }
        var parts: [String] = []
        if let channels = track.audioChannels, channels > 0 { parts.append("\(channels) ch") }
        if let hz = track.audioSamplingFrequency, hz > 0 { parts.append("\(number(Double(hz) / 1000)) kHz") }
        if let size = track.pixelDimensions, !size.isEmpty { parts.append(size.replacing("x", with: "×")) }
        if track.type == .video, let ns = track.defaultDuration, ns > 0 {
            parts.append("\(number(1e9 / Double(ns))) fps")
        }
        if let bps = track.tagBPS, bps > 0 {
            parts.append(bps >= 1_000_000
                         ? "\(number(Double(bps) / 1e6)) Mb/s"
                         : "\(number(Double(bps) / 1000)) kb/s")
        }
        if let duration = track.tagDuration?.split(separator: ".").first {
            parts.append(String(duration))
        }
        return parts.joined(separator: " · ")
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
                        || matches(language(track, locale: locale))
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
