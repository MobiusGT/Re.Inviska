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
        #expect(TrackDisplay.language(audio, locale: english) == "Japanese")
        #expect(TrackDisplay.language(audio, locale: Locale(identifier: "fr_FR")) == "japonais")
        #expect(TrackDisplay.language(video, locale: english) == nil)
        let regional = MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS",
                                language: "und", languageIETF: "pt-BR")
        #expect(TrackDisplay.language(regional, locale: english) == "Portuguese")
    }

    @Test(arguments: [
        ("HEVC/H.265/MPEG-H", "V_MPEGH/ISO/HEVC", "H.265"),
        ("AVC/H.264/MPEG-4", "V_MPEG4/ISO/AVC", "H.264"),
        ("AV1", "V_AV1", "AV1"), ("VP9", "V_VP9", "VP9"), ("VP8", "V_VP8", "VP8"),
        ("MPEG-2", "V_MPEG2", "MPEG-2"), ("VC-1", "V_MS/VFW/FOURCC", "VC-1"),
        ("E-AC-3", "A_EAC3", "EAC3"), ("AC-3", "A_AC3", "AC3"),
        ("TrueHD Atmos", "A_TRUEHD", "TrueHD Atmos"), ("DTS-HD Master Audio", "A_DTS", "DTS-HD MA"),
        ("Opus", "A_OPUS", "Opus"), ("FLAC", "A_FLAC", "FLAC"), ("AAC", "A_AAC", "AAC"),
        ("ALAC", "A_ALAC", "ALAC"), ("PCM", "A_PCM/INT/LIT", "PCM"),
        ("Vorbis", "A_VORBIS", "Vorbis"), ("MP3", "A_MPEG/L3", "MP3"),
        ("SubRip/SRT", "S_TEXT/UTF8", "SRT"), ("HDMV PGS", "S_HDMV/PGS", "PGS"),
        ("SubStationAlpha", "S_TEXT/ASS", "ASS"), ("VobSub", "S_VOBSUB", "VobSub"),
        ("WebVTT", "S_TEXT/WEBVTT", "VTT"), ("New codec", "A_NEW", "New codec")
    ])
    func codecLabels(_ name: String, _ id: String, _ expected: String) {
        let type: MKVTrackType = id.hasPrefix("V_") ? .video : (id.hasPrefix("A_") ? .audio : .subtitles)
        let track = MKVTrack(id: 0, type: type, typeIndex: 1, codec: name, codecID: id,
                             vfwFourCC: name == "VC-1" ? "WVC1" : nil)
        #expect(TrackDisplay.codec(track) == expected)
    }

    @Test(arguments: [
        ("3840×2160", "UHD"), ("3840x1600", "UHD"), ("2560x1440", "1440p"),
        ("1920x1080", "1080p"), ("1920x800", "1080p"), ("1280x720", "720p"),
        ("720x576", "576p"), ("720x480", "480p"), ("640x480", "480p"),
        ("1024x600", "1024×600"), ("7680x4320", "7680×4320")
    ])
    func resolutionLabels(_ dimensions: String, _ expected: String) {
        #expect(TrackDisplay.resolution(dimensions) == expected)
    }

    @Test(arguments: [(8, "7.1"), (6, "5.1"), (2, "2.0"), (1, "1.0"), (4, "4 ch")])
    func channelLabels(_ count: Int, _ expected: String) {
        let track = MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS",
                             language: "eng", audioChannels: count)
        #expect(TrackDisplay.badges(track, density: .detailed, locale: english).map(\.title) == ["English", "Opus", expected])
    }

    @Test func densityKeepsCoreFlagsAndHidesOriginalAndMeasurements() {
        let track = MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS",
                             language: "eng", isDefault: true, isForced: true, isHearingImpaired: true,
                             isCommentary: true, isOriginal: true, audioChannels: 8, audioSamplingFrequency: 48_000,
                             tagBPS: 192_000, tagDuration: "00:04:01.123")
        let core = TrackDisplay.badges(track, density: .compact, locale: english)
        #expect(core.map(\.title) == ["English", "Opus", "Default", "Forced", "SDH", "Commentary"])
        #expect(core.filter(\.isFlag).count == 4)
        let detailed = TrackDisplay.badges(track, density: .detailed, locale: english)
        #expect(detailed.map(\.title) == ["English", "Opus", "7.1", "48 kHz", "192 kb/s", "00:04:01",
                                         "Default", "Forced", "SDH", "Commentary", "Original"])
    }

    @Test func measurementsUseVideoFrameDurationOnly() {
        #expect(TrackDisplay.badges(audio, density: .detailed, locale: english).map(\.title)
                == ["Japanese", "TrueHD", "5.1", "44.1 kHz", "640 kb/s", "01:02:03"])
        #expect(TrackDisplay.badges(video, density: .detailed, locale: english).map(\.title)
                == ["H.265", "1080p", "23.98 fps", "5.5 Mb/s"])
        #expect(TrackDisplay.badges(video, density: .compact, locale: english).map(\.title) == ["H.265"])
    }

    @Test func absentAndInvalidMeasurementsAreHidden() {
        let empty = MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "", codecID: "",
                             audioChannels: 0, audioSamplingFrequency: -1, pixelDimensions: "",
                             defaultDuration: 0, tagBPS: -1, tagDuration: "")
        #expect(TrackDisplay.badges(empty, density: .detailed).allSatisfy { $0.id == .codec })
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
