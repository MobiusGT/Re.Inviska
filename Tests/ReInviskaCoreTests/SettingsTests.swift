@testable import ReInviskaCore
import SwiftUI
import Testing

@Suite("Settings")
struct SettingsTests {
    @Test("An unconfigured app uses Teal and keeps an explicit System selection")
    @MainActor
    func accentDefault() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let model = AppViewModel(userDefaults: scratch.defaults)
        #expect(model.preferences.accentColor == .teal)
        #expect(scratch.defaults.object(forKey: UserDefaultsKey.accentColor) == nil)

        model.preferences.accentColor = .system
        let reloaded = AppViewModel(userDefaults: scratch.defaults)
        #expect(reloaded.preferences.accentColor == .system)
    }

    @Test @MainActor func densityPersistsAcrossLaunches() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let model = AppViewModel(userDefaults: scratch.defaults)
        #expect(model.preferences.trackDisplayDensity == .detailed)
        model.preferences.trackDisplayDensity = .compact
        #expect(scratch.defaults.string(forKey: UserDefaultsKey.trackDisplayDensity) == "compact")
        #expect(AppViewModel(userDefaults: scratch.defaults).preferences.trackDisplayDensity == .compact)
        let data = try JSONEncoder().encode(model.preferences)
        #expect(try JSONDecoder().decode(ExtractionPreferences.self, from: data).trackDisplayDensity == .compact)
        scratch.defaults.set("future", forKey: UserDefaultsKey.trackDisplayDensity)
        #expect(ExtractionPreferences.load(from: scratch.defaults).trackDisplayDensity == .detailed)
    }

    @Test(arguments: ["{}", #"{"trackDisplayDensity":"future"}"#])
    func missingOrUnknownDensity(_ json: String) throws {
        let prefs = try JSONDecoder().decode(ExtractionPreferences.self, from: Data(json.utf8))
        #expect(prefs.trackDisplayDensity == .detailed)
    }

    @Test func playableContainerPreference() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        var prefs = ExtractionPreferences.load(from: scratch.defaults)
        #expect(!prefs.wrapRawStreamsInPlayableContainer)
        let legacy = try JSONDecoder().decode(ExtractionPreferences.self, from: Data("{}".utf8))
        #expect(!legacy.wrapRawStreamsInPlayableContainer)
        prefs.filenameStyle = .mediaServer
        #expect(previewPaths(prefs).last?.hasSuffix(".aac") == true)
        prefs.wrapRawStreamsInPlayableContainer = true
        prefs.persist(to: scratch.defaults)
        #expect(ExtractionPreferences.load(from: scratch.defaults).wrapRawStreamsInPlayableContainer)
        let decoded = try JSONDecoder().decode(ExtractionPreferences.self, from: JSONEncoder().encode(prefs))
        #expect(decoded.wrapRawStreamsInPlayableContainer)
        #expect(previewPaths(decoded).last?.hasSuffix(".m4a") == true)
        let video = MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC")
        #expect(FilenameFormatter.previewTrackFilename(preferences: decoded, track: video).hasSuffix(".mp4"))
        prefs.filenameStyle = .customTemplate
        prefs.customFilenameTemplate = "{ext}.{base}"
        #expect(FilenameFormatter.previewTrackFilename(preferences: prefs, track: video) == "mp4.Episode_01.mp4")
        prefs.wrapRawStreamsInPlayableContainer = false
        prefs.persist(to: scratch.defaults)
        #expect(!ExtractionPreferences.load(from: scratch.defaults).wrapRawStreamsInPlayableContainer)
    }

    @Test("Choosing an export format after OGM produces the selected output", arguments: ChapterExportFormat.allCases)
    func chapterOutput(_ format: ChapterExportFormat) {
        var preferences = ExtractionPreferences(chapterFormat: .ogmSimple)
        #expect(preferences.chapterOutput == .ogmSimple)
        preferences.chapterOutput = .export(format)
        #expect(preferences.chapterExportFormat == format)
        #expect(preferences.chapterOutput == .export(format))
        #expect(FilenameFormatter.chaptersFilename(
            baseName: "Film", format: preferences.chapterFormat, exportFormat: preferences.chapterExportFormat
        ) == "Film_chapters.\(format.fileExtension)")

        preferences.chapterOutput = .ogmSimple
        #expect(preferences.chapterExportFormat == .xml)
        #expect(preferences.chapterFormat == .ogmSimple)
    }

    @Test("All template chips append in order before the field has focus")
    func insertTokens() {
        var text = ""
        var selection: TextSelection?
        for token in FilenameTemplateEditing.tokens {
            FilenameTemplateEditing.insert(token, into: &text, selection: &selection)
        }
        #expect(text == "{base}{id}{type}{typeIndex}{lang}{name}{codec}{forced}{sdh}{commentary}{default}{ext}")
        #expect(selection == TextSelection(insertionPoint: text.endIndex))
    }

    @Test("Chips replace selected text and keep the insertion point before the extension")
    func replaceSelection() throws {
        var text = "🎬_Cafe\u{301}_日本語.{ext}"
        let range = try #require(text.range(of: "日本語"))
        var selection: TextSelection? = TextSelection(range: range)
        FilenameTemplateEditing.insert("{lang}", into: &text, selection: &selection)
        #expect(text == "🎬_Cafe\u{301}_{lang}.{ext}")
        FilenameTemplateEditing.insert("{forced}", into: &text, selection: &selection)
        #expect(text == "🎬_Cafe\u{301}_{lang}{forced}.{ext}")
    }

    @Test("Reset clears the old selection so the next token appends to the default")
    func resetTemplate() {
        var text = "{name}.{codec}.{forced}.{commentary}.{ext}"
        var selection: TextSelection? = TextSelection(range: text.startIndex..<text.endIndex)
        FilenameTemplateEditing.reset(&text, selection: &selection)
        #expect(text == ExtractionPreferences.defaultCustomFilenameTemplate)
        #expect(selection == nil)
        FilenameTemplateEditing.insert("{sdh}", into: &text, selection: &selection)
        #expect(text == ExtractionPreferences.defaultCustomFilenameTemplate + "{sdh}")
    }

    @Test("Classic preview stays compact and follows conversion and folder preferences")
    func classicPreview() {
        let preferences = ExtractionPreferences(createSubfolderPerFile: true, subtitleConversionFormat: .webVTT)
        #expect(previewPaths(preferences) == ["Episode_01/Episode_01_track3.eng.forced.vtt"])
    }

    @Test("Each Media Server tag has a matching sample", arguments: MediaServerSDHTagStyle.allCases)
    func mediaServerPreview(_ style: MediaServerSDHTagStyle) {
        var preferences = ExtractionPreferences(
            languageCodeFormat: .iso639_1, filenameStyle: .mediaServer,
            sdhTagStyle: style, includeDefaultTag: true
        )
        #expect(previewPaths(preferences) == [
            "Episode_01.en.forced.default.ass", "Episode_01.en\(style.displayName).srt", "Episode_01.en.commentary.aac"
        ])
        preferences.includeSDHTag = false
        preferences.includeCommentaryTag = false
        preferences.includeDefaultTag = false
        #expect(previewPaths(preferences) == ["Episode_01.en.forced.ass", "Episode_01.en.srt", "Episode_01.en.aac"])
    }

    @Test("Custom previews show track-specific tokens independently of built-in switches")
    func templatePreview() {
        let preferences = ExtractionPreferences(
            appendForcedTag: false, filenameStyle: .customTemplate,
            includeSDHTag: false, includeCommentaryTag: false,
            customFilenameTemplate: "{id}.{forced}.{default}.{sdh}.{commentary}.{ext}"
        )
        #expect(previewPaths(preferences) == ["3.forced.default.ass", "4.sdh.srt", "2.commentary.aac"])
    }

    private func previewPaths(_ preferences: ExtractionPreferences) -> [String] {
        FilenamePreviewRow.samples(for: preferences.filenameStyle).map {
            FilenameFormatter.previewRelativeOutputPath(preferences: preferences, track: $0)
        }
    }
}
