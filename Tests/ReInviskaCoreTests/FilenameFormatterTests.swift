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

// MARK: - v1.1.0 Preferences, Forced Tag, Filename Styles & Per-File Subfolders

extension FilenameFormatterTests {
    @Suite("v1.1.0 preference defaults & backward compatibility")
    struct PreferencesCompatibility {
        @Test("New preferences default to v1.0.0-compatible values")
        func newDefaults() {
            let prefs = ExtractionPreferences()
            #expect(prefs.createSubfolderPerFile == false)
            #expect(prefs.appendForcedTag == true)
            #expect(prefs.filenameStyle == .inviskaClassic)
            #expect(prefs.checkForAppUpdatesOnLaunch == true)
            #expect(prefs.appearance == .system)
            #expect(prefs.accentColor == .system)
            #expect(AppAccentColor.teal.brandHex == "#5E9A8E")
            #expect(AppAccentColor.allCases.filter { $0.brandHex != nil } == [.teal])
        }

        @Test("FilenameStyle raw values round-trip", arguments: FilenameStyle.allCases)
        func filenameStyleRoundTrip(style: FilenameStyle) throws {
            #expect(FilenameStyle(rawValue: style.rawValue) == style)
            let decoded = try JSONDecoder().decode(ExtractionPreferences.self, from: json(["filenameStyle": style.rawValue]))
            #expect(decoded.filenameStyle == style)
        }

        @Test("AppAppearance raw values round-trip", arguments: AppAppearance.allCases)
        func appearanceRoundTrip(appearance: AppAppearance) throws {
            #expect(AppAppearance(rawValue: appearance.rawValue) == appearance)
            let decoded = try JSONDecoder().decode(ExtractionPreferences.self, from: json(["appearance": appearance.rawValue]))
            #expect(decoded.appearance == appearance)
        }

        @Test("AppAccentColor raw values round-trip", arguments: AppAccentColor.allCases)
        func accentColorRoundTrip(accent: AppAccentColor) throws {
            #expect(AppAccentColor(rawValue: accent.rawValue) == accent)
            let decoded = try JSONDecoder().decode(ExtractionPreferences.self, from: json(["accentColor": accent.rawValue]))
            #expect(decoded.accentColor == accent)
        }

        @Test("Decodes a v1.0.0 JSON payload, keeping old values and defaulting new ones")
        func decodesLegacyPayload() throws {
            let legacy = json([
                "autoExpandFiles": false,
                "rememberOutputDirectory": false,
                "detectTagsAndCuesheets": true,
                "chapterFormat": "ogmSimple",
                "extractAttachmentsToFontsFolder": false,
                "existingFileBehavior": "skip",
                "languageCodeFormat": "bcp47",
                "includeTrackNameInFilenames": true
            ])
            let decoded = try JSONDecoder().decode(ExtractionPreferences.self, from: legacy)
            #expect(decoded == ExtractionPreferences(
                autoExpandFiles: false,
                rememberOutputDirectory: false,
                detectTagsAndCuesheets: true,
                chapterFormat: .ogmSimple,
                extractAttachmentsToFontsFolder: false,
                existingFileBehavior: .skip,
                languageCodeFormat: .bcp47,
                includeTrackNameInFilenames: true
            ))
        }

        @Test(
            "Unknown raw values and mistyped fields fall back to defaults instead of throwing",
            arguments: [
                ["filenameStyle": "plexOnly"],
                ["appearance": "sepia"],
                ["accentColor": 42],
                ["appendForcedTag": "yes"],
                ["chapterFormat": "webvtt"],
                [:]
            ] as [[String: any Sendable]]
        )
        func lenientDecoding(payload: [String: any Sendable]) throws {
            let decoded = try JSONDecoder().decode(ExtractionPreferences.self, from: json(payload))
            #expect(decoded == ExtractionPreferences())
        }

        @Test("Encodes and decodes every field losslessly")
        func codableRoundTrip() throws {
            let custom = ExtractionPreferences(
                autoExpandFiles: false,
                chapterFormat: .ogmSimple,
                existingFileBehavior: .overwrite,
                languageCodeFormat: .bcp47,
                includeTrackNameInFilenames: true,
                createSubfolderPerFile: true,
                appendForcedTag: false,
                filenameStyle: .mediaServer,
                checkForAppUpdatesOnLaunch: false,
                appearance: .dark,
                accentColor: .teal
            )
            let data = try JSONEncoder().encode(custom)
            #expect(try JSONDecoder().decode(ExtractionPreferences.self, from: data) == custom)
        }

        @Test(
            "v1.0.0 UserDefaults key raw values are frozen",
            arguments: zip(
                [
                    UserDefaultsKey.autoExpandFiles,
                    UserDefaultsKey.rememberOutputDirectory,
                    UserDefaultsKey.detectTagsAndCuesheets,
                    UserDefaultsKey.chapterFormat,
                    UserDefaultsKey.extractAttachmentsToFontsFolder,
                    UserDefaultsKey.existingFileBehavior,
                    UserDefaultsKey.languageCodeFormat,
                    UserDefaultsKey.includeTrackNameInFilenames,
                    UserDefaultsKey.outputDirectoryPath,
                    UserDefaultsKey.customToolsDirectoryPath
                ],
                [
                    "preferences.autoExpandFiles",
                    "preferences.rememberOutputDirectory",
                    "preferences.detectTagsAndCuesheets",
                    "preferences.chapterFormat",
                    "preferences.extractAttachmentsToFontsFolder",
                    "preferences.existingFileBehavior",
                    "preferences.languageCodeFormat",
                    "preferences.includeTrackNameInFilenames",
                    "state.outputDirectoryPath",
                    "tools.customDirectoryPath"
                ]
            )
        )
        func legacyKeysFrozen(key: String, expected: String) {
            #expect(key == expected)
        }

        @Test("All UserDefaults keys, including the 1B update-checker keys, are unique")
        func keysAreUnique() {
            let keys = [
                UserDefaultsKey.autoExpandFiles, UserDefaultsKey.rememberOutputDirectory,
                UserDefaultsKey.detectTagsAndCuesheets, UserDefaultsKey.chapterFormat,
                UserDefaultsKey.extractAttachmentsToFontsFolder, UserDefaultsKey.existingFileBehavior,
                UserDefaultsKey.languageCodeFormat, UserDefaultsKey.includeTrackNameInFilenames,
                UserDefaultsKey.outputDirectoryPath, UserDefaultsKey.customToolsDirectoryPath,
                UserDefaultsKey.createSubfolderPerFile, UserDefaultsKey.appendForcedTag,
                UserDefaultsKey.filenameStyle, UserDefaultsKey.checkForAppUpdatesOnLaunch,
                UserDefaultsKey.appearance, UserDefaultsKey.accentColor,
                UserDefaultsKey.lastAppUpdateCheckDate, UserDefaultsKey.dismissedAppUpdateVersion
            ]
            #expect(Set(keys).count == keys.count)
            #expect(UserDefaultsKey.lastAppUpdateCheckDate == "state.lastAppUpdateCheckDate")
            #expect(UserDefaultsKey.dismissedAppUpdateVersion == "state.dismissedAppUpdateVersion")
        }

        @Test(
            "Loads a v1.0.0 UserDefaults domain and round-trips v1.1.0 values",
            arguments: [
                LegacyDefaultsCase(name: "fresh install", stored: [:], expected: ExtractionPreferences()),
                LegacyDefaultsCase(
                    name: "customized v1.0.0 install",
                    stored: [
                        "preferences.autoExpandFiles": false,
                        "preferences.chapterFormat": "ogmSimple",
                        "preferences.existingFileBehavior": "overwrite",
                        "preferences.languageCodeFormat": "bcp47",
                        "preferences.includeTrackNameInFilenames": true
                    ],
                    expected: ExtractionPreferences(
                        autoExpandFiles: false,
                        chapterFormat: .ogmSimple,
                        existingFileBehavior: .overwrite,
                        languageCodeFormat: .bcp47,
                        includeTrackNameInFilenames: true
                    )
                ),
                LegacyDefaultsCase(
                    name: "corrupt raw values",
                    stored: [
                        "preferences.chapterFormat": "webvtt",
                        "preferences.filenameStyle": "plexOnly",
                        "preferences.appearance": "sepia"
                    ],
                    expected: ExtractionPreferences()
                )
            ]
        )
        func userDefaultsCompatibility(testCase: LegacyDefaultsCase) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let defaults = scratch.defaults

            for (key, value) in testCase.stored {
                defaults.set(value, forKey: key)
            }
            #expect(ExtractionPreferences.load(from: defaults) == testCase.expected)

            var updated = testCase.expected
            updated.createSubfolderPerFile = true
            updated.appendForcedTag = false
            updated.filenameStyle = .mediaServer
            updated.checkForAppUpdatesOnLaunch = false
            updated.appearance = .light
            updated.accentColor = .graphite
            updated.persist(to: defaults)
            #expect(defaults.string(forKey: UserDefaultsKey.filenameStyle) == "mediaServer")
            #expect(ExtractionPreferences.load(from: defaults) == updated)
        }

        private func json(_ object: [String: any Sendable]) -> Data {
            (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        }
    }

    struct LegacyDefaultsCase: Sendable, CustomTestStringConvertible {
        let name: String
        let stored: [String: any Sendable]
        let expected: ExtractionPreferences
        var testDescription: String { name }
    }

    @Suite("v1.1.0 forced tag placement & filename styles")
    struct ForcedTagAndStyles {
        struct Case: Sendable, CustomTestStringConvertible {
            var style: FilenameStyle = .inviskaClassic
            var languageFormat: LanguageCodeFormat = .iso639_2
            var language: String? = "eng"
            var languageIETF: String? = "en-US"
            var isForced = true
            var appendForcedTag = true
            var includeTrackName = false
            let expected: String
            var testDescription: String { expected }
        }

        @Test(
            "Places .forced after the language code and right before the extension",
            arguments: [
                // .inviskaClassic
                Case(expected: "Episode_01_track3.eng.forced.ass"),
                Case(languageFormat: .bcp47, expected: "Episode_01_track3.en-US.forced.ass"),
                Case(language: "und", languageIETF: nil, expected: "Episode_01_track3.forced.ass"),
                Case(languageFormat: .bcp47, language: "und", languageIETF: "und", expected: "Episode_01_track3.forced.ass"),
                Case(language: "", languageIETF: nil, expected: "Episode_01_track3.forced.ass"),
                Case(isForced: false, expected: "Episode_01_track3.eng.ass"),
                Case(appendForcedTag: false, expected: "Episode_01_track3.eng.ass"),
                Case(includeTrackName: true, expected: "Episode_01_track3_Signs & Songs.eng.forced.ass"),
                // .mediaServer
                Case(style: .mediaServer, expected: "Episode_01.eng.forced.ass"),
                Case(style: .mediaServer, languageFormat: .bcp47, expected: "Episode_01.en-US.forced.ass"),
                Case(style: .mediaServer, language: "und", languageIETF: nil, expected: "Episode_01.forced.ass"),
                Case(style: .mediaServer, language: "", languageIETF: nil, expected: "Episode_01.forced.ass"),
                Case(style: .mediaServer, isForced: false, expected: "Episode_01.eng.ass"),
                Case(style: .mediaServer, appendForcedTag: false, expected: "Episode_01.eng.ass"),
                Case(style: .mediaServer, includeTrackName: true, expected: "Episode_01_Signs & Songs.eng.forced.ass")
            ]
        )
        func forcedTagPlacement(testCase: Case) {
            var prefs = ExtractionPreferences()
            prefs.filenameStyle = testCase.style
            prefs.languageCodeFormat = testCase.languageFormat
            prefs.appendForcedTag = testCase.appendForcedTag
            prefs.includeTrackNameInFilenames = testCase.includeTrackName

            let track = MKVTrack(
                id: 3,
                type: .subtitles,
                typeIndex: 2,
                codec: "SubStationAlpha",
                codecID: "S_TEXT/ASS",
                trackName: "Signs & Songs",
                language: testCase.language,
                languageIETF: testCase.languageIETF,
                isForced: testCase.isForced
            )
            #expect(FilenameFormatter.trackFilename(baseName: "Episode_01", track: track, preferences: prefs) == testCase.expected)
        }

        @Test(
            "Live preview helper reflects every naming preference",
            arguments: [
                (ExtractionPreferences(), "Episode_01_track3.eng.forced.ass", "Episode_01_track3.eng.forced.ass"),
                (ExtractionPreferences(filenameStyle: .mediaServer), "Episode_01.eng.forced.ass", "Episode_01.eng.forced.ass"),
                (ExtractionPreferences(appendForcedTag: false), "Episode_01_track3.eng.ass", "Episode_01_track3.eng.ass"),
                (ExtractionPreferences(languageCodeFormat: .bcp47), "Episode_01_track3.en-US.forced.ass", "Episode_01_track3.en-US.forced.ass"),
                (
                    ExtractionPreferences(includeTrackNameInFilenames: true, filenameStyle: .mediaServer),
                    "Episode_01_Signs & Songs.eng.forced.ass",
                    "Episode_01_Signs & Songs.eng.forced.ass"
                ),
                (
                    ExtractionPreferences(createSubfolderPerFile: true),
                    "Episode_01_track3.eng.forced.ass",
                    "Episode_01/Episode_01_track3.eng.forced.ass"
                )
            ]
        )
        func previewHelper(prefs: ExtractionPreferences, expectedName: String, expectedRelativePath: String) {
            #expect(FilenameFormatter.previewTrackFilename(preferences: prefs) == expectedName)
            #expect(FilenameFormatter.previewRelativeOutputPath(preferences: prefs) == expectedRelativePath)
        }
    }

    @Suite("v1.1.0 per-file subfolder containment")
    struct PerFileSubfolder {
        @Test("Returns the output directory unchanged when the preference is off")
        func disabled() {
            let outDir = URL(fileURLWithPath: "/tmp/out", isDirectory: true)
            let resolved = FilenameFormatter.perFileOutputDirectory(
                outputDirectory: outDir,
                baseName: "../Episode_01",
                preferences: ExtractionPreferences()
            )
            #expect(resolved.path == "/tmp/out")
        }

        @Test(
            "Sanitizes traversal, combining-mark slashes, dotfiles, and separators into one direct child",
            arguments: [
                ("Episode 01", "Episode 01"),
                ("[Group] 進撃の巨人 Café (2026)", "[Group] 進撃の巨人 Café (2026)"),
                ("../../etc", "__.._etc"),
                ("..\u{034F}/evil", "_\u{034F}_evil"),
                ("../\u{0301}escape", "__\u{0301}escape"),
                ("../\u{FE0F}escape", "__\u{FE0F}escape"),
                (".zshrc", "_zshrc"),
                (".\u{034F}zshrc", "_\u{034F}zshrc"),
                ("..hidden", "_hidden"),
                ("Show: S01/E01", "Show_ S01_E01"),
                ("a\\b", "a_b"),
                ("\u{0000}evil\u{0007}", "evil"),
                (".", "output"),
                ("..", "output"),
                ("...", "output"),
                ("", "output"),
                ("   ", "output")
            ]
        )
        func containment(baseName: String, expectedFolder: String) {
            let outDir = URL(fileURLWithPath: "/tmp/out", isDirectory: true)
            let resolved = FilenameFormatter.perFileOutputDirectory(
                outputDirectory: outDir,
                baseName: baseName,
                preferences: ExtractionPreferences(createSubfolderPerFile: true)
            )
            let folder = resolved.lastPathComponent
            #expect(resolved.hasDirectoryPath)
            #expect(resolved.deletingLastPathComponent().path == "/tmp/out")
            #expect(folder == expectedFolder)
            #expect(folder.unicodeScalars.first != ".")
            #expect(!folder.unicodeScalars.contains("/"))
            #expect(!folder.unicodeScalars.contains("\\"))
            #expect(!folder.unicodeScalars.contains("\0"))

            let font = MKVAttachment(id: 1, fileName: "../../.ssh/authorized_keys")
            let fontURL = FilenameFormatter.attachmentOutputURL(
                outputDirectory: resolved,
                attachment: font,
                extractToFontsFolder: true
            )
            #expect(fontURL.deletingLastPathComponent().path == resolved.appendingPathComponent("Fonts").path)
            #expect(fontURL.lastPathComponent == "__.._.ssh_authorized_keys")
        }

        @Test(
            "A leading dot fused with a combining mark cannot smuggle a hidden file",
            arguments: [
                (".\u{034F}zshrc", "_\u{034F}zshrc"),
                (".\u{0301}bashrc", "_\u{0301}bashrc"),
                ("..\u{FE0F}ssh", "_\u{FE0F}ssh")
            ]
        )
        func dotCombiningMarkBypass(name: String, expected: String) {
            let outDir = URL(fileURLWithPath: "/tmp/out", isDirectory: true)
            #expect(FilenameFormatter.safeBaseName(name) == expected)
            #expect(FilenameFormatter.attachmentFilename(for: MKVAttachment(id: 1, fileName: name)) == expected)

            let contained = FilenameFormatter.containedOutputURL(in: outDir, fileName: name, fallbackFileName: "attachment_1")
            #expect(contained.path == "/tmp/out/attachment_1")
        }
    }

    @Suite("v1.2.0 property-based & edge-case filename invariants")
    struct EdgeCaseInvariants {
        @Test(
            "sanitize strips control/bidi-override scalars, neutralizes separators, and is idempotent",
            arguments: [
                "plain_file.srt",
                "  leading and trailing  ",
                "Movie\u{202E}gpj.exe",
                "\u{202A}a\u{202B}b\u{202C}c\u{202D}d\u{202E}e\u{2066}f\u{2069}",
                "\u{200E}LRM\u{200F}RLM\u{FEFF}BOM",
                "a\u{0000}b\u{0007}c\u{001F}d\u{007F}e\u{009F}f",
                "../\u{034F}payload/..\\secret:name",
                "..\u{0301}/escape/\u{FE0F}test",
                "line1\nline2\r\nline3",
                "Café",
                "Cafe\u{0301}",
                "[字幕] 進撃の巨人 (2026)",
                "",
                "   \t\n   "
            ]
        )
        func sanitizeInvariants(raw: String) {
            let clean = FilenameFormatter.sanitize(raw)
            #expect(!clean.unicodeScalars.contains("/"))
            #expect(!clean.unicodeScalars.contains("\\"))
            #expect(!clean.unicodeScalars.contains(":"))
            #expect(!clean.unicodeScalars.contains("\0"))
            #expect(!clean.unicodeScalars.contains(UnicodeScalar(0x202E)!))
            #expect(!clean.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }))
            #expect(clean == clean.trimmingCharacters(in: .whitespacesAndNewlines))
            // Idempotency
            #expect(FilenameFormatter.sanitize(clean) == clean)
        }

        @Test("sanitize preserves canonical equivalence for NFC and NFD pairs")
        func sanitizeCanonicalEquivalence() {
            let pairs: [(nfc: String, nfd: String)] = [
                ("Café", "Cafe\u{0301}"),
                ("Über", "U\u{0308}ber"),
                ("日本語/が", "日本語/か\u{3099}")
            ]
            for pair in pairs {
                #expect(FilenameFormatter.sanitize(pair.nfc) == FilenameFormatter.sanitize(pair.nfd))
            }
        }

        @Test(
            "hasLeadingDot checks Unicode scalars rather than grapheme clusters",
            arguments: [
                (".", true),
                ("..", true),
                (".zshrc", true),
                (".\u{034F}zshrc", true),
                (".\u{0301}bashrc", true),
                (".\u{FE0F}hidden", true),
                (".\u{202E}txt", true),
                ("..hidden", true),
                ("", false),
                (" .zshrc", false),
                ("foo.bar", false),
                ("_zshrc", false),
                ("\u{034F}.zshrc", false),
                ("Café.srt", false)
            ]
        )
        func hasLeadingDotScalarCheck(input: String, expected: Bool) {
            #expect(FilenameFormatter.hasLeadingDot(input) == expected)
        }

        @Test(
            "containedOutputURL rejects traversal, dotfiles, control chars, and RTL overrides while accepting safe Unicode",
            arguments: [
                ("../escape.srt", false),
                ("../../etc/passwd", false),
                ("sub/file.srt", false),
                ("sub\\file.srt", false),
                ("/etc/passwd", false),
                (".", false),
                ("..", false),
                (".zshrc", false),
                (".\u{034F}zshrc", false),
                (".\u{0301}bashrc", false),
                ("evil\u{202E}gpj.exe", false),
                ("\u{202E}hidden.srt", false),
                ("null\u{0000}byte.srt", false),
                ("bell\u{0007}file.srt", false),
                ("line1\nline2.srt", false),
                ("", false),
                ("Episode_01.eng.srt", true),
                ("Café.eng.srt", true),
                ("Cafe\u{0301}.eng.srt", true),
                ("[字幕] 進撃の巨人.jpn.ass", true)
            ]
        )
        func containedOutputURLInvariants(candidate: String, expectAccepted: Bool) {
            let outDir = URL(fileURLWithPath: "/tmp/out", isDirectory: true)
            let result = FilenameFormatter.containedOutputURL(
                in: outDir,
                fileName: candidate,
                fallbackFileName: "safe_fallback.bin"
            )
            #expect(result.deletingLastPathComponent().path == "/tmp/out")
            #expect(!FilenameFormatter.hasLeadingDot(result.lastPathComponent))
            #expect(!result.lastPathComponent.unicodeScalars.contains("/"))
            #expect(!result.lastPathComponent.unicodeScalars.contains("\\"))
            #expect(!result.lastPathComponent.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }))
            if expectAccepted {
                #expect(result.lastPathComponent == candidate)
            } else {
                #expect(result.lastPathComponent == "safe_fallback.bin")
            }
        }

        @Test("trackFilename uses VFW FourCC extension for V_MS/VFW/FOURCC tracks")
        func trackFilenameVFWFourCC() {
            let wvc1Hex = "2800000080070000380400000100180057564331" + String(repeating: "00", count: 20)
            let divxHex = "2800000080070000380400000100180044495658" + String(repeating: "00", count: 20)
            let prefs = ExtractionPreferences()

            let vc1Track = MKVTrack(
                id: 0, type: .video, typeIndex: 1, codec: "VFW", codecID: "V_MS/VFW/FOURCC",
                codecPrivateData: wvc1Hex
            )
            let aviTrack = MKVTrack(
                id: 0, type: .video, typeIndex: 1, codec: "VFW", codecID: "V_MS/VFW/FOURCC",
                codecPrivateData: divxHex
            )
            #expect(FilenameFormatter.trackFilename(baseName: "Film", track: vc1Track, preferences: prefs) == "Film_track0.vc1")
            #expect(FilenameFormatter.trackFilename(baseName: "Film", track: aviTrack, preferences: prefs) == "Film_track0.avi")
        }
    }

    // MARK: - v1.2.0 Wave 2A: Preferences, ISO 639-1, Media Server Flags & Custom Templates

    @Suite("v1.2.0 Wave 2A preference keys & backward compatibility")
    struct Wave2APreferences {
        @Test("Wave 2A & 2B preferences default safely without altering v1.1 behavior")
        func wave2Defaults() {
            let prefs = ExtractionPreferences()
            #expect(prefs.includeSDHTag == true)
            #expect(prefs.sdhTagStyle == .sdh)
            #expect(prefs.includeCommentaryTag == true)
            #expect(prefs.includeDefaultTag == false)
            #expect(prefs.customFilenameTemplate == "{base}_track{id}_{lang}")
            #expect(prefs.savedSelectionPresets.isEmpty)
            #expect(prefs.autoApplySelectionPresetID == nil)
            #expect(prefs.deduplicateBatchFonts == false)
            #expect(prefs.checkMissingASSFonts == true)
            #expect(prefs.chapterExportFormat == .xml)
            #expect(prefs.subtitleConversionFormat == .original)

            #expect(FilenameStyle.inviskaClassic.isBuiltInPreset == true)
            #expect(FilenameStyle.mediaServer.isBuiltInPreset == true)
            #expect(FilenameStyle.customTemplate.isBuiltInPreset == false)
        }

        @Test("All v1.0, v1.1, and v1.2 UserDefaults keys are unique")
        func allKeysUnique() {
            let keys = [
                // v1.0
                UserDefaultsKey.autoExpandFiles, UserDefaultsKey.rememberOutputDirectory,
                UserDefaultsKey.detectTagsAndCuesheets, UserDefaultsKey.chapterFormat,
                UserDefaultsKey.extractAttachmentsToFontsFolder, UserDefaultsKey.existingFileBehavior,
                UserDefaultsKey.languageCodeFormat, UserDefaultsKey.includeTrackNameInFilenames,
                UserDefaultsKey.outputDirectoryPath, UserDefaultsKey.customToolsDirectoryPath,
                // v1.1
                UserDefaultsKey.createSubfolderPerFile, UserDefaultsKey.appendForcedTag,
                UserDefaultsKey.filenameStyle, UserDefaultsKey.checkForAppUpdatesOnLaunch,
                UserDefaultsKey.appearance, UserDefaultsKey.accentColor,
                UserDefaultsKey.lastAppUpdateCheckDate, UserDefaultsKey.dismissedAppUpdateVersion,
                // v1.2 Wave 2A/2B
                UserDefaultsKey.includeSDHTag, UserDefaultsKey.sdhTagStyle,
                UserDefaultsKey.includeCommentaryTag, UserDefaultsKey.includeDefaultTag,
                UserDefaultsKey.customFilenameTemplate, UserDefaultsKey.savedSelectionPresets,
                UserDefaultsKey.autoApplySelectionPresetID, UserDefaultsKey.deduplicateBatchFonts,
                UserDefaultsKey.checkMissingASSFonts, UserDefaultsKey.chapterExportFormat,
                UserDefaultsKey.subtitleConversionFormat
            ]
            #expect(Set(keys).count == keys.count)
        }

        @Test("Wave 2 enum raw values round-trip cleanly")
        func wave2EnumRoundTrips() {
            for format in LanguageCodeFormat.allCases {
                #expect(LanguageCodeFormat(rawValue: format.rawValue) == format)
            }
            for style in MediaServerSDHTagStyle.allCases {
                #expect(MediaServerSDHTagStyle(rawValue: style.rawValue) == style)
            }
            for format in ChapterExportFormat.allCases {
                #expect(ChapterExportFormat(rawValue: format.rawValue) == format)
            }
            for format in SubtitleConversionFormat.allCases {
                #expect(SubtitleConversionFormat(rawValue: format.rawValue) == format)
            }
        }

        @Test("Loads v1.1 UserDefaults cleanly and round-trips all Wave 2A/2B preferences including presets")
        func v11MigrationAndWave2RoundTrip() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let defaults = scratch.defaults

            // Seed a v1.1 UserDefaults domain (no Wave 2 keys present)
            defaults.set(true, forKey: UserDefaultsKey.createSubfolderPerFile)
            defaults.set(false, forKey: UserDefaultsKey.appendForcedTag)
            defaults.set(FilenameStyle.mediaServer.rawValue, forKey: UserDefaultsKey.filenameStyle)
            defaults.set(AppAppearance.dark.rawValue, forKey: UserDefaultsKey.appearance)
            defaults.set(AppAccentColor.teal.rawValue, forKey: UserDefaultsKey.accentColor)

            let migrated = ExtractionPreferences.load(from: defaults)
            #expect(migrated.createSubfolderPerFile == true)
            #expect(migrated.appendForcedTag == false)
            #expect(migrated.filenameStyle == .mediaServer)
            #expect(migrated.appearance == .dark)
            #expect(migrated.accentColor == .teal)
            #expect(migrated.includeSDHTag == true)
            #expect(migrated.sdhTagStyle == .sdh)
            #expect(migrated.includeCommentaryTag == true)
            #expect(migrated.includeDefaultTag == false)
            #expect(migrated.customFilenameTemplate == "{base}_track{id}_{lang}")
            #expect(migrated.savedSelectionPresets.isEmpty)
            #expect(migrated.autoApplySelectionPresetID == nil)
            #expect(migrated.deduplicateBatchFonts == false)
            #expect(migrated.checkMissingASSFonts == true)
            #expect(migrated.chapterExportFormat == .xml)
            #expect(migrated.subtitleConversionFormat == .original)

            // Persist all Wave 2A/2B fields and reload
            let preset = SelectionPreset(
                name: "English Subs",
                rules: [SelectionRule(trackType: .subtitles, language: "en", requiredFlags: [.hearingImpaired])],
                selectAttachments: true,
                selectChapters: true,
                selectTags: false
            )
            var updated = migrated
            updated.languageCodeFormat = .iso639_1
            updated.filenameStyle = .customTemplate
            updated.includeSDHTag = false
            updated.sdhTagStyle = .cc
            updated.includeCommentaryTag = false
            updated.includeDefaultTag = true
            updated.customFilenameTemplate = "{base}.{lang}.{sdh}.{ext}"
            updated.savedSelectionPresets = [preset]
            updated.autoApplySelectionPresetID = preset.id
            updated.deduplicateBatchFonts = true
            updated.checkMissingASSFonts = false
            updated.chapterExportFormat = .youtubeTimestamps
            updated.subtitleConversionFormat = .webVTT

            updated.persist(to: defaults)
            #expect(ExtractionPreferences.load(from: defaults) == updated)

            // JSON Codable round-trip matches too
            let jsonData = try JSONEncoder().encode(updated)
            #expect(try JSONDecoder().decode(ExtractionPreferences.self, from: jsonData) == updated)

            // Clearing autoApplySelectionPresetID removes the stored key cleanly
            updated.autoApplySelectionPresetID = nil
            updated.persist(to: defaults)
            #expect(defaults.string(forKey: UserDefaultsKey.autoApplySelectionPresetID) == nil)
            #expect(ExtractionPreferences.load(from: defaults).autoApplySelectionPresetID == nil)
        }

        @Test("Corrupt Wave 2 UserDefaults values fall back to safe defaults")
        func corruptWave2DefaultsFallback() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let defaults = scratch.defaults

            defaults.set("bogusStyle", forKey: UserDefaultsKey.sdhTagStyle)
            defaults.set("not-a-uuid", forKey: UserDefaultsKey.autoApplySelectionPresetID)
            defaults.set(Data("not json".utf8), forKey: UserDefaultsKey.savedSelectionPresets)
            defaults.set("invalidFormat", forKey: UserDefaultsKey.chapterExportFormat)
            defaults.set("ass", forKey: UserDefaultsKey.subtitleConversionFormat)

            let loaded = ExtractionPreferences.load(from: defaults)
            #expect(loaded == ExtractionPreferences())
        }
    }

    @Suite("v1.2.0 ISO 639-1 language conversion")
    struct ISO639_1Conversion {
        struct Case: Sendable, CustomTestStringConvertible {
            let language: String?
            let languageIETF: String?
            let expected: String?
            var testDescription: String {
                "(\(language ?? "nil"), \(languageIETF ?? "nil")) -> \(expected ?? "nil")"
            }
        }

        @Test(
            "Converts ISO 639-2/B, ISO 639-2/T, and BCP 47 codes to 2-letter ISO 639-1 via Foundation",
            arguments: [
                Case(language: "eng", languageIETF: "en-US", expected: "en"),
                Case(language: "ENG", languageIETF: nil, expected: "en"),
                Case(language: "jpn", languageIETF: nil, expected: "ja"),
                Case(language: "fre", languageIETF: nil, expected: "fr"),
                Case(language: "fra", languageIETF: nil, expected: "fr"),
                Case(language: "ger", languageIETF: nil, expected: "de"),
                Case(language: "deu", languageIETF: nil, expected: "de"),
                Case(language: "zho", languageIETF: nil, expected: "zh"),
                Case(language: "chi", languageIETF: nil, expected: "zh"),
                Case(language: "dut", languageIETF: nil, expected: "nl"),
                Case(language: "cze", languageIETF: nil, expected: "cs"),
                Case(language: "gre", languageIETF: nil, expected: "el"),
                Case(language: "spa", languageIETF: nil, expected: "es"),
                Case(language: "kor", languageIETF: nil, expected: "ko"),
                Case(language: nil, languageIETF: "pt-BR", expected: "pt"),
                Case(language: "und", languageIETF: "zh-Hans", expected: "zh"),
                Case(language: "und", languageIETF: nil, expected: nil),
                Case(language: "und", languageIETF: "und", expected: nil),
                Case(language: "und-Latn", languageIETF: nil, expected: nil),
                Case(language: "", languageIETF: "   ", expected: nil),
                Case(language: nil, languageIETF: nil, expected: nil),
                // 3-letter-only ISO language and unmapped custom tag stay safe without crashing
                Case(language: "fil", languageIETF: nil, expected: "fil"),
                Case(language: "zzz", languageIETF: nil, expected: "zzz")
            ]
        )
        func resolvesAlpha2(_ testCase: Case) {
            let track = MKVTrack(
                id: 2,
                type: .subtitles,
                typeIndex: 1,
                codec: "SubRip/SRT",
                codecID: "S_TEXT/UTF8",
                language: testCase.language,
                languageIETF: testCase.languageIETF
            )
            #expect(FilenameFormatter.resolvedLanguageCode(for: track, format: .iso639_1) == testCase.expected)
        }

        @Test("Emits 2-letter ISO 639-1 codes in Classic and Media Server filenames")
        func iso639_1InStyles() {
            let track = MKVTrack(
                id: 3,
                type: .subtitles,
                typeIndex: 1,
                codec: "SubRip/SRT",
                codecID: "S_TEXT/UTF8",
                language: "fre",
                isForced: true
            )
            let classic = ExtractionPreferences(languageCodeFormat: .iso639_1, filenameStyle: .inviskaClassic)
            let mediaServer = ExtractionPreferences(languageCodeFormat: .iso639_1, filenameStyle: .mediaServer)
            #expect(FilenameFormatter.trackFilename(baseName: "Film", track: track, preferences: classic) == "Film_track3.fr.forced.srt")
            #expect(FilenameFormatter.trackFilename(baseName: "Film", track: track, preferences: mediaServer) == "Film.fr.forced.srt")
        }
    }

    @Suite("v1.2.0 Media Server flag tags & frozen Inviska Classic")
    struct MediaServerFlagTags {
        struct Case: Sendable, CustomTestStringConvertible {
            var style: FilenameStyle = .mediaServer
            var languageFormat: LanguageCodeFormat = .iso639_1
            var language: String? = "eng"
            var isDefault = false
            var isForced = false
            var isHearingImpaired = false
            var isCommentary = false
            var includeSDHTag = true
            var sdhTagStyle: MediaServerSDHTagStyle = .sdh
            var includeCommentaryTag = true
            var appendForcedTag = true
            var includeDefaultTag = false
            let expected: String
            var testDescription: String { expected }
        }

        @Test(
            "Emits deterministic Media Server tags, guards bare .hi, and keeps .inviskaClassic frozen",
            arguments: [
                // SDH tag styles with language present
                Case(isHearingImpaired: true, sdhTagStyle: .sdh, expected: "Movie.en.sdh.srt"),
                Case(isHearingImpaired: true, sdhTagStyle: .cc, expected: "Movie.en.cc.srt"),
                Case(isHearingImpaired: true, sdhTagStyle: .hi, expected: "Movie.en.hi.srt"),
                Case(languageFormat: .iso639_2, isHearingImpaired: true, sdhTagStyle: .hi, expected: "Movie.eng.hi.srt"),
                // CRITICAL GUARD: .hi falls back to .sdh when no language code is present
                Case(language: "und", isHearingImpaired: true, sdhTagStyle: .hi, expected: "Movie.sdh.srt"),
                Case(language: nil, isHearingImpaired: true, sdhTagStyle: .hi, expected: "Movie.sdh.srt"),
                Case(language: "", isHearingImpaired: true, sdhTagStyle: .hi, expected: "Movie.sdh.srt"),
                // .sdh and .cc still emit without language
                Case(language: "und", isHearingImpaired: true, sdhTagStyle: .sdh, expected: "Movie.sdh.srt"),
                Case(language: "und", isHearingImpaired: true, sdhTagStyle: .cc, expected: "Movie.cc.srt"),
                // Commentary and default tags
                Case(isCommentary: true, expected: "Movie.en.commentary.srt"),
                Case(isDefault: true, includeDefaultTag: false, expected: "Movie.en.srt"),
                Case(isDefault: true, includeDefaultTag: true, expected: "Movie.en.default.srt"),
                // Combined deterministic ordering: <lang>.<sdh|cc|hi>.commentary.forced.default.<ext>
                Case(
                    isDefault: true,
                    isForced: true,
                    isHearingImpaired: true,
                    isCommentary: true,
                    sdhTagStyle: .hi,
                    includeDefaultTag: true,
                    expected: "Movie.en.hi.commentary.forced.default.srt"
                ),
                Case(
                    language: "und",
                    isDefault: true,
                    isForced: true,
                    isHearingImpaired: true,
                    isCommentary: true,
                    sdhTagStyle: .hi,
                    includeDefaultTag: true,
                    expected: "Movie.sdh.commentary.forced.default.srt"
                ),
                // Toggles off suppress tags
                Case(
                    isDefault: true,
                    isForced: true,
                    isHearingImpaired: true,
                    isCommentary: true,
                    includeSDHTag: false,
                    includeCommentaryTag: false,
                    appendForcedTag: false,
                    includeDefaultTag: false,
                    expected: "Movie.en.srt"
                ),
                // Inviska Classic NEVER emits .sdh / .cc / .hi / .commentary / .default
                Case(
                    style: .inviskaClassic,
                    languageFormat: .iso639_2,
                    isDefault: true,
                    isForced: true,
                    isHearingImpaired: true,
                    isCommentary: true,
                    sdhTagStyle: .hi,
                    includeDefaultTag: true,
                    expected: "Movie_track3.eng.forced.srt"
                ),
                Case(
                    style: .inviskaClassic,
                    languageFormat: .iso639_2,
                    isDefault: true,
                    isForced: true,
                    isHearingImpaired: true,
                    isCommentary: true,
                    appendForcedTag: false,
                    includeDefaultTag: true,
                    expected: "Movie_track3.eng.srt"
                )
            ]
        )
        func mediaServerAndClassicFlags(_ testCase: Case) {
            let prefs = ExtractionPreferences(
                languageCodeFormat: testCase.languageFormat,
                appendForcedTag: testCase.appendForcedTag,
                filenameStyle: testCase.style,
                includeSDHTag: testCase.includeSDHTag,
                sdhTagStyle: testCase.sdhTagStyle,
                includeCommentaryTag: testCase.includeCommentaryTag,
                includeDefaultTag: testCase.includeDefaultTag
            )
            let track = MKVTrack(
                id: 3,
                type: .subtitles,
                typeIndex: 1,
                codec: "SubRip/SRT",
                codecID: "S_TEXT/UTF8",
                language: testCase.language,
                isDefault: testCase.isDefault,
                isForced: testCase.isForced,
                isHearingImpaired: testCase.isHearingImpaired,
                isCommentary: testCase.isCommentary
            )
            #expect(FilenameFormatter.trackFilename(baseName: "Movie", track: track, preferences: prefs) == testCase.expected)
        }
    }

    @Suite("v1.2.0 custom filename templates, containment & live previews")
    struct CustomFilenameTemplates {
        @Test("Renders every supported custom template token accurately")
        func allTokens() {
            let track = MKVTrack(
                id: 4,
                type: .subtitles,
                typeIndex: 2,
                codec: "SubStationAlpha",
                codecID: "S_TEXT/ASS",
                trackName: "Signs & Songs",
                language: "jpn",
                languageIETF: "ja-JP",
                isDefault: true,
                isForced: true,
                isHearingImpaired: true,
                isCommentary: true
            )
            let prefs = ExtractionPreferences(
                languageCodeFormat: .iso639_1,
                filenameStyle: .customTemplate,
                customFilenameTemplate: "{base}_{id}_{type}_{typeIndex}_{lang}_{name}_{codec}.{sdh}.{commentary}.{forced}.{default}.{ext}"
            )
            #expect(
                FilenameFormatter.trackFilename(baseName: "Episode_01", track: track, preferences: prefs)
                    == "Episode_01_4_subtitles_2_ja_Signs & Songs_ASS.sdh.commentary.forced.default.ass"
            )
        }

        struct CollapseCase: Sendable, CustomTestStringConvertible {
            let template: String
            let baseName: String
            let language: String?
            let trackName: String?
            let isForced: Bool
            let isSDH: Bool
            let expected: String
            var testDescription: String { "\(template) -> \(expected)" }
        }

        @Test(
            "Collapses redundant separators around empty conditional tokens without mangling {base}",
            arguments: [
                // Default template with and without language
                CollapseCase(
                    template: "{base}_track{id}_{lang}",
                    baseName: "Movie",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Movie_track3_eng.ass"
                ),
                CollapseCase(
                    template: "{base}_track{id}_{lang}",
                    baseName: "Movie",
                    language: "und",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Movie_track3.ass"
                ),
                // {base} with __, --, .. is NEVER mangled
                CollapseCase(
                    template: "{base}_{name}_{lang}",
                    baseName: "Show__01--Final..Cut",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Show__01--Final..Cut_eng.ass"
                ),
                CollapseCase(
                    template: "{base}_{name}_{lang}",
                    baseName: "Show__01--Final..Cut",
                    language: "und",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Show__01--Final..Cut.ass"
                ),
                // Dotted flag chain collapses `..` cleanly
                CollapseCase(
                    template: "{base}.{lang}.{sdh}.{commentary}.{forced}.{default}.{ext}",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: true,
                    isSDH: false,
                    expected: "Film.eng.forced.ass"
                ),
                CollapseCase(
                    template: "{base}.{lang}.{sdh}.{commentary}.{forced}.{default}.{ext}",
                    baseName: "Film",
                    language: "und",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film.ass"
                ),
                // Hyphenated & spaced separators
                CollapseCase(
                    template: "{base}-{name}-{lang}",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film-eng.ass"
                ),
                CollapseCase(
                    template: "{base} - {name} - {lang}",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film - eng.ass"
                ),
                // Mixed separator before surviving token or extension
                CollapseCase(
                    template: "{base}-{name}.{lang}",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film.eng.ass"
                ),
                CollapseCase(
                    template: "{base}_{name}.{ext}",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film.ass"
                ),
                // Leading empty conditional
                CollapseCase(
                    template: "{lang}_{base}",
                    baseName: "Film",
                    language: "und",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film.ass"
                ),
                // {ext} omitted vs trailing vs mid-template vs trailing literal dot
                CollapseCase(
                    template: "{base}.{ext}",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film.ass"
                ),
                CollapseCase(
                    template: "{base}_{ext}_{id}",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film_ass_3"
                ),
                CollapseCase(
                    template: "{base}.",
                    baseName: "Film",
                    language: "eng",
                    trackName: nil,
                    isForced: false,
                    isSDH: false,
                    expected: "Film.ass"
                )
            ]
        )
        func separatorCollapseAndExt(_ testCase: CollapseCase) {
            let prefs = ExtractionPreferences(
                filenameStyle: .customTemplate,
                customFilenameTemplate: testCase.template
            )
            let track = MKVTrack(
                id: 3,
                type: .subtitles,
                typeIndex: 1,
                codec: "SubStationAlpha",
                codecID: "S_TEXT/ASS",
                trackName: testCase.trackName,
                language: testCase.language,
                isForced: testCase.isForced,
                isHearingImpaired: testCase.isSDH
            )
            #expect(
                FilenameFormatter.trackFilename(baseName: testCase.baseName, track: track, preferences: prefs)
                    == testCase.expected
            )
        }

        @Test("Custom templates respect disambiguator cleanly and never loop in MKVExtractRunner.resolvePlan")
        func customTemplateDisambiguation() {
            let prefs = ExtractionPreferences(
                filenameStyle: .customTemplate,
                customFilenameTemplate: "{base}.{lang}.{ext}"
            )
            let t1 = MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", language: "eng")
            let t2 = MKVTrack(id: 3, type: .subtitles, typeIndex: 2, codec: "SRT", codecID: "S_TEXT/UTF8", language: "eng")

            #expect(FilenameFormatter.trackFilename(baseName: "Show", track: t2, preferences: prefs, disambiguator: "track3") == "Show.eng_track3.srt")

            let plan = ExtractionPlan(
                sourceURL: URL(fileURLWithPath: "/Videos/Show.mkv"),
                outputDirectory: URL(fileURLWithPath: "/Videos", isDirectory: true),
                selectedTracks: [t1, t2],
                extractTimecodes: false,
                extractCues: false,
                extractChapters: false,
                extractTags: false,
                extractCuesheet: false,
                selectedAttachments: [],
                preferences: prefs
            )
            let resolved = MKVExtractRunner.resolvePlan(plan, fileExists: { _ in false })
            #expect(resolved.outputFiles.map(\.lastPathComponent) == ["Show.eng.srt", "Show.eng_track3.srt"])
        }

        @Test(
            "Adversarial custom templates stay sanitized, dot-safe, and strictly contained",
            arguments: [
                "../{base}/{lang}.{ext}",
                ".{base}.{ext}",
                ".\u{034F}{base}.{ext}",
                "{base}\u{0000}\u{202E}.{ext}",
                "../../etc/{base}",
                "",
                "   ",
                "{lang}",
                "{lang}.{ext}",
                "{base}_{lang",
                "{base}_{unknown}.{ext}"
            ]
        )
        func adversarialTemplateSafety(template: String) {
            let outDir = URL(fileURLWithPath: "/tmp/out", isDirectory: true)
            let prefs = ExtractionPreferences(
                filenameStyle: .customTemplate,
                customFilenameTemplate: template
            )
            let track = MKVTrack(
                id: 5,
                type: .subtitles,
                typeIndex: 1,
                codec: "SRT",
                codecID: "S_TEXT/UTF8",
                language: "und"
            )
            let rendered = FilenameFormatter.trackFilename(baseName: "Movie", track: track, preferences: prefs)
            #expect(!rendered.isEmpty)
            #expect(!FilenameFormatter.hasLeadingDot(rendered))
            #expect(rendered != "." && rendered != "..")
            #expect(!rendered.unicodeScalars.contains("/"))
            #expect(!rendered.unicodeScalars.contains("\\"))
            #expect(!rendered.unicodeScalars.contains(":"))
            #expect(!rendered.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }))

            let contained = FilenameFormatter.containedOutputURL(in: outDir, fileName: rendered, fallbackFileName: "fallback.srt")
            #expect(contained.deletingLastPathComponent().path == "/tmp/out")
            #expect(contained.lastPathComponent == rendered)
        }

        @Test("Settings live preview helpers work for Inviska Classic, Media Server flags/ISO 639-1, and Custom Templates")
        func settingsLivePreviews() {
            // Classic + ISO 639-1
            let classicISO1 = ExtractionPreferences(languageCodeFormat: .iso639_1, filenameStyle: .inviskaClassic)
            #expect(FilenameFormatter.previewTrackFilename(preferences: classicISO1) == "Episode_01_track3.en.forced.ass")

            // Media Server + ISO 639-1 + default + SDH (.hi) + commentary
            let mediaServer = ExtractionPreferences(
                languageCodeFormat: .iso639_1,
                createSubfolderPerFile: true,
                filenameStyle: .mediaServer,
                includeSDHTag: true,
                sdhTagStyle: .hi,
                includeCommentaryTag: true,
                includeDefaultTag: true
            )
            #expect(FilenameFormatter.previewTrackFilename(preferences: mediaServer) == "Episode_01.en.forced.default.ass")
            #expect(FilenameFormatter.previewRelativeOutputPath(preferences: mediaServer) == "Episode_01/Episode_01.en.forced.default.ass")
            #expect(
                FilenameFormatter.previewTrackFilename(preferences: mediaServer, track: FilenameFormatter.previewSDHTrack)
                    == "Episode_01.en.hi.srt"
            )
            #expect(
                FilenameFormatter.previewTrackFilename(preferences: mediaServer, track: FilenameFormatter.previewCommentaryTrack)
                    == "Episode_01.en.commentary.aac"
            )

            // Custom template preview
            let custom = ExtractionPreferences(
                languageCodeFormat: .iso639_1,
                createSubfolderPerFile: true,
                filenameStyle: .customTemplate,
                customFilenameTemplate: "{base}_{codec}_{lang}.{forced}.{ext}"
            )
            #expect(FilenameFormatter.previewTrackFilename(preferences: custom) == "Episode_01_ASS_en.forced.ass")
            #expect(FilenameFormatter.previewRelativeOutputPath(preferences: custom) == "Episode_01/Episode_01_ASS_en.forced.ass")
        }
    }
}
