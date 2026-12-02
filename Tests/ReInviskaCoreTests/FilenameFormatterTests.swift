import Foundation
import ReInviskaCore
import Testing

@Suite("FilenameFormatter")
struct FilenameFormatterTests {
    @Test("Track filenames place language immediately before extension")
    func trackFilenameStandard() {
        let prefs = ExtractionPreferences()

        let srtTrack = MKVTrack(
            id: 3,
            type: .subtitles,
            typeIndex: 1,
            codec: "SubRip/SRT",
            codecID: "S_TEXT/UTF8",
            trackName: "English SDH",
            language: "eng",
            languageIETF: "en-US"
        )
        #expect(
            FilenameFormatter.trackFilename(baseName: "Movie", track: srtTrack, preferences: prefs)
                == "Movie_track3.eng.srt"
        )

        let trueHDTrack = MKVTrack(
            id: 2,
            type: .audio,
            typeIndex: 2,
            codec: "TrueHD",
            codecID: "A_TRUEHD",
            language: "eng",
            languageIETF: "en"
        )
        #expect(
            FilenameFormatter.trackFilename(baseName: "Movie", track: trueHDTrack, preferences: prefs)
                == "Movie_track2.eng.thd"
        )
    }

    @Test("Includes sanitized track name before language code when enabled")
    func trackFilenameWithTrackNameAndSanitization() {
        var prefs = ExtractionPreferences()
        prefs.includeTrackNameInFilenames = true

        let track = MKVTrack(
            id: 4,
            type: .subtitles,
            typeIndex: 2,
            codec: "SubStationAlpha",
            codecID: "S_TEXT/ASS",
            trackName: "Commentary: Director/Cast",
            language: "eng",
            languageIETF: "en-US"
        )

        #expect(
            FilenameFormatter.trackFilename(baseName: "Film: Part/1", track: track, preferences: prefs)
                == "Film_ Part_1_track4_Commentary_ Director_Cast.eng.ass"
        )
    }

    @Test("Omits und and empty language codes")
    func omitsUndAndEmptyLanguage() {
        let prefs = ExtractionPreferences()

        let undTrack = MKVTrack(
            id: 0,
            type: .video,
            typeIndex: 1,
            codec: "HEVC",
            codecID: "V_MPEGH/ISO/HEVC",
            language: "und"
        )
        #expect(
            FilenameFormatter.trackFilename(baseName: "Movie", track: undTrack, preferences: prefs)
                == "Movie_track0.h265"
        )

        let emptyLangTrack = MKVTrack(
            id: 1,
            type: .audio,
            typeIndex: 1,
            codec: "Opus",
            codecID: "A_OPUS",
            language: ""
        )
        #expect(
            FilenameFormatter.trackFilename(baseName: "Movie", track: emptyLangTrack, preferences: prefs)
                == "Movie_track1.opus"
        )
    }

    @Test("Respects BCP 47 IETF language preference with ISO 639-2 fallback")
    func bcp47LanguageFormat() {
        var prefs = ExtractionPreferences()
        prefs.languageCodeFormat = .bcp47

        let ietfTrack = MKVTrack(
            id: 1,
            type: .audio,
            typeIndex: 1,
            codec: "Opus",
            codecID: "A_OPUS",
            language: "eng",
            languageIETF: "en-US"
        )
        #expect(
            FilenameFormatter.trackFilename(baseName: "Clip", track: ietfTrack, preferences: prefs)
                == "Clip_track1.en-US.opus"
        )

        let fallbackTrack = MKVTrack(
            id: 2,
            type: .audio,
            typeIndex: 2,
            codec: "FLAC",
            codecID: "A_FLAC",
            language: "jpn",
            languageIETF: nil
        )
        #expect(
            FilenameFormatter.trackFilename(baseName: "Clip", track: fallbackTrack, preferences: prefs)
                == "Clip_track2.jpn.flac"
        )
    }

    @Test("Formats metadata, timecodes, cues, and attachment paths")
    func metadataAndAttachments() {
        #expect(FilenameFormatter.chaptersFilename(baseName: "Show", format: .xml) == "Show_chapters.xml")
        #expect(FilenameFormatter.chaptersFilename(baseName: "Show", format: .ogmSimple) == "Show_chapters.txt")
        #expect(FilenameFormatter.tagsFilename(baseName: "Show") == "Show_tags.xml")
        #expect(FilenameFormatter.cuesheetFilename(baseName: "Show") == "Show_cuesheet.cue")
        #expect(FilenameFormatter.timecodesFilename(baseName: "Show", trackID: 2) == "Show_track2_timestamps.txt")
        #expect(FilenameFormatter.cuesFilename(baseName: "Show", trackID: 2) == "Show_track2_cues.cue")

        let outDir = URL(fileURLWithPath: "/tmp/out", isDirectory: true)
        let font = MKVAttachment(id: 1, fileName: "MyFont:Bold/Regular.ttf")

        let rootURL = FilenameFormatter.attachmentOutputURL(
            outputDirectory: outDir,
            attachment: font,
            extractToFontsFolder: false
        )
        #expect(rootURL.path == "/tmp/out/MyFont_Bold_Regular.ttf")

        let fontsURL = FilenameFormatter.attachmentOutputURL(
            outputDirectory: outDir,
            attachment: font,
            extractToFontsFolder: true
        )
        #expect(fontsURL.path == "/tmp/out/Fonts/MyFont_Bold_Regular.ttf")
    }

    @Test("Generates collision-free unique URLs for Auto-rename mode")
    func uniqueOutputURLAutoRename() {
        let existing: Set<String> = [
            "/tmp/out/Movie_track3.eng.srt",
            "/tmp/out/Movie_track3.eng (1).srt",
            "/tmp/out/README"
        ]
        var reserved: Set<String> = []

        let first = FilenameFormatter.uniqueOutputURL(
            for: URL(fileURLWithPath: "/tmp/out/Movie_track3.eng.srt"),
            fileExists: { existing.contains($0.path) },
            reservedPaths: &reserved
        )
        #expect(first.path == "/tmp/out/Movie_track3.eng (2).srt")

        // Second item requesting the same base path within the same plan increments further via reservedPaths
        let second = FilenameFormatter.uniqueOutputURL(
            for: URL(fileURLWithPath: "/tmp/out/Movie_track3.eng.srt"),
            fileExists: { existing.contains($0.path) },
            reservedPaths: &reserved
        )
        #expect(second.path == "/tmp/out/Movie_track3.eng (3).srt")

        // Extensionless filename
        let noExt = FilenameFormatter.uniqueOutputURL(
            for: URL(fileURLWithPath: "/tmp/out/README"),
            fileExists: { existing.contains($0.path) },
            reservedPaths: &reserved
        )
        #expect(noExt.path == "/tmp/out/README (1)")
    }
}
