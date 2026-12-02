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

    @Test("Blocks Unicode combining-mark slash traversal, absolute paths, dotfiles, and preserves legitimate Unicode")
    func unicodeTraversalDotfilesAndContainment() {
        let outDir = URL(fileURLWithPath: "/tmp/out", isDirectory: true)

        // 1. Combining-mark '/' bypasses (U+034F CGJ, U+0301 acute, U+FE0F VS-16)
        let cgjAttack = "../\u{034F}payload.ttf"
        let acuteAttack = "../\u{0301}escape.ttf"
        let vs16Attack = "../\u{FE0F}escape.ttf"
        let nullAttack = "font\0evil.ttf"
        let backslashAttack = "..\\evil.ttf"

        for payload in [cgjAttack, acuteAttack, vs16Attack, nullAttack, backslashAttack] {
            let sanitized = FilenameFormatter.sanitize(payload)
            #expect(!sanitized.unicodeScalars.contains("/"))
            #expect(!sanitized.unicodeScalars.contains("\\"))
            #expect(!sanitized.unicodeScalars.contains("\0"))

            let attachment = MKVAttachment(id: 7, fileName: payload)
            let url = FilenameFormatter.attachmentOutputURL(
                outputDirectory: outDir,
                attachment: attachment,
                extractToFontsFolder: true
            )
            #expect(url.standardizedFileURL.deletingLastPathComponent().path == "/tmp/out/Fonts")
            #expect(!url.lastPathComponent.hasPrefix("."))
            #expect(!url.lastPathComponent.unicodeScalars.contains("/"))
        }

        // 2. Leading dotfiles and special directory entries cannot overwrite hidden config files
        for dotName in [".zshrc", ".zshenv", "..hidden", ".", "..", "..."] {
            let att = MKVAttachment(id: 9, fileName: dotName)
            let resolved = FilenameFormatter.attachmentOutputURL(
                outputDirectory: outDir,
                attachment: att,
                extractToFontsFolder: false
            )
            #expect(resolved.standardizedFileURL.deletingLastPathComponent().path == "/tmp/out")
            #expect(!resolved.lastPathComponent.hasPrefix("."))
            #expect(resolved.lastPathComponent != "." && resolved.lastPathComponent != "..")
        }

        // 3. Direct containment check rejects raw absolute & traversal filenames and falls back safely
        let escapedAbsolute = FilenameFormatter.containedOutputURL(
            in: outDir,
            fileName: "/etc/passwd",
            fallbackFileName: "attachment_1"
        )
        #expect(escapedAbsolute.path == "/tmp/out/attachment_1")

        let escapedTraversal = FilenameFormatter.containedOutputURL(
            in: outDir,
            fileName: "../outside.txt",
            fallbackFileName: "attachment_2"
        )
        #expect(escapedTraversal.path == "/tmp/out/attachment_2")

        // 4. Legitimate Unicode filenames (Japanese, accented characters, brackets, spaces) stay intact
        let jpFont = MKVAttachment(id: 10, fileName: "[字幕] 進撃の巨人 Café (01) éüñ.otf")
        let jpURL = FilenameFormatter.attachmentOutputURL(
            outputDirectory: outDir,
            attachment: jpFont,
            extractToFontsFolder: true
        )
        #expect(jpURL.path == "/tmp/out/Fonts/[字幕] 進撃の巨人 Café (01) éüñ.otf")

        var prefs = ExtractionPreferences()
        prefs.includeTrackNameInFilenames = true
        let jpTrack = MKVTrack(
            id: 2,
            type: .subtitles,
            typeIndex: 1,
            codec: "ASS",
            codecID: "S_TEXT/ASS",
            trackName: "日本語 [Signs & Songs] é",
            language: "jpn"
        )
        #expect(
            FilenameFormatter.trackFilename(baseName: "[SubGroup] 映画 (2026)", track: jpTrack, preferences: prefs)
                == "[SubGroup] 映画 (2026)_track2_日本語 [Signs & Songs] é.jpn.ass"
        )
    }
}
