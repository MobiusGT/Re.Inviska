import Foundation
@testable import ReInviskaCore
import Testing

struct TrackDisplayTests {
    private let english = Locale(identifier: "en_US")
    private let audio = MKVTrack(
        id: 1, type: .audio, typeIndex: 1, codec: "Dolby TrueHD", codecID: "A_TRUEHD",
        trackName: "Café mix", language: "jpn", languageIETF: "ja-JP",
        audioChannels: 6, audioSamplingFrequency: 44_100, defaultDuration: 20_000_000,
        tagBPS: 640_000, tagDuration: "01:02:03.987654321", isSelected: true
    )
    private let video = MKVTrack(
        id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC",
        pixelDimensions: "1920x1080", defaultDuration: 41_708_333, tagBPS: 5_500_000
    )

    @Test func localizedCodes() {
        #expect(TrackDisplay.language(audio, locale: english) == "jpn (Japanese)")
        #expect(TrackDisplay.language(audio, locale: Locale(identifier: "fr_FR")) == "jpn (japonais)")
        #expect(TrackDisplay.language(video, locale: english) == "und")
        let regional = MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS",
                                language: "und", languageIETF: "pt-BR")
        #expect(TrackDisplay.language(regional, locale: english) == "pt-BR (Portuguese)")
    }

    @Test func audioSummaryDoesNotTreatPacketDurationAsFrameRate() {
        #expect(TrackDisplay.metadata(audio, locale: english) == "6 ch · 44.1 kHz · 640 kb/s · 01:02:03")
    }

    @Test func videoSummaryUsesNanoseconds() {
        #expect(TrackDisplay.metadata(video, locale: english) == "1920×1080 · 23.976 fps · 5.5 Mb/s")
    }

    @Test func absentAndInvalidMeasurementsAreHidden() {
        let empty = MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "", codecID: "",
                             audioChannels: 0, audioSamplingFrequency: -1, pixelDimensions: "",
                             defaultDuration: 0, tagBPS: -1, tagDuration: "")
        #expect(TrackDisplay.metadata(empty).isEmpty)
    }

    @Test(arguments: ["jpn", "Ja-JP", " JAPANESE ", "cafe", "truehd", "A_TRUE", "Dolby"])
    func searchRevealsOnlyMatchingTracksWithoutEditingSelection(query: String) throws {
        let file = MKVFile(url: URL(fileURLWithPath: "/Videos/Film.mkv"), tracks: [video, audio],
                           chaptersCount: 3, hasTags: true, extractChapters: true, isExpanded: false)
        let result = try #require(TrackDisplay.filteredFiles([file], query: query, locale: english).first)
        #expect(result.id == file.id)
        #expect(result.isExpanded)
        #expect(result.tracks == [audio])
        #expect(!result.hasChapters && !result.hasTags)
        #expect(!file.isExpanded && file.extractChapters)
        #expect(file.selectedTracks == [audio])
    }

    @Test func filenameMatchesKeepChildrenAndSearchDisclosureIsLocal() {
        let file = MKVFile(url: URL(fileURLWithPath: "/Videos/Film.mkv"), tracks: [video, audio],
                           chaptersCount: 3, hasTags: true)
        #expect(TrackDisplay.filteredFiles([file], query: "FILM") == [file])
        #expect(TrackDisplay.filteredFiles([file], query: " \n ") == [file])
        #expect(TrackDisplay.filteredFiles([file], query: "French", locale: english).isEmpty)
        #expect(TrackDisplay.filteredFiles([file], query: "film", collapsed: [file.id]).first?.isExpanded == false)
    }

    @Test @MainActor func finderExportKeepsCompanionsAndSanitizesNames() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let model = AppViewModel(userDefaults: scratch.defaults)
        let track = MKVTrack(id: 4, type: .subtitles, typeIndex: 1, codec: "VobSub", codecID: "S_VOBSUB")
        let file = MKVFile(url: URL(fileURLWithPath: "/Videos/Film.mkv"), tracks: [track])
        let paired = FinderExport(model: model, file: file, item: .track(track))
        #expect(paired.isFolder)
        #expect(!paired.name.hasSuffix(".sub"))
        let attachment = MKVAttachment(id: 2, fileName: ".\u{034F}font/test.ttf")
        let font = FinderExport(model: model, file: file, item: .attachment(attachment))
        #expect(!font.isFolder)
        #expect(!FilenameFormatter.hasLeadingDot(font.name))
        #expect(!font.name.contains("/"))
        #expect(FinderExport(model: model, file: file, item: .tags).name == "Film_tags.xml")
        #expect(FinderExport(model: model, file: file, item: .chapters).name.hasPrefix("Film_chapters."))
    }
}
