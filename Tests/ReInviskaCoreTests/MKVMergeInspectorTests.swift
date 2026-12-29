import Foundation
import ReInviskaCore
import Testing

@Suite("MKVMergeInspector", .timeLimit(.minutes(1)))
struct MKVMergeInspectorTests {
    @Test("Decodes full mkvmerge -J JSON with tracks, flags, chapters, tags, and attachments")
    func decodesFullJSON() throws {
        let json = """
        {
          "attachments": [
            {
              "content_type": "application/x-truetype-font",
              "description": "Subtitle font",
              "file_name": "Roboto-Regular.ttf",
              "id": 1,
              "size": 168260
            },
            {
              "content_type": "image/jpeg",
              "file_name": "cover.jpg",
              "id": 2,
              "size": 42010
            }
          ],
          "chapters": [
            { "num_entries": 14 }
          ],
          "container": {
            "recognized": true,
            "supported": true,
            "type": "Matroska"
          },
          "errors": [],
          "file_name": "/Videos/Sample.mkv",
          "global_tags": [
            { "num_entries": 3 }
          ],
          "track_tags": [
            { "num_entries": 2, "track_id": 0 }
          ],
          "tracks": [
            {
              "codec": "MPEG-H/HEVC/H.265",
              "id": 0,
              "properties": {
                "codec_id": "V_MPEGH/ISO/HEVC",
                "default_track": true,
                "forced_track": false,
                "language": "und",
                "number": 1,
                "track_name": "Main 4K HDR",
                "uid": 1001
              },
              "type": "video"
            },
            {
              "codec": "TrueHD Atmos",
              "id": 1,
              "properties": {
                "codec_id": "A_TRUEHD",
                "default_track": true,
                "forced_track": false,
                "language": "eng",
                "language_ietf": "en-US",
                "number": 2,
                "track_name": "Atmos 7.1",
                "uid": 1002
              },
              "type": "audio"
            },
            {
              "codec": "Opus",
              "id": 2,
              "properties": {
                "codec_id": "A_OPUS",
                "default_track": false,
                "forced_track": false,
                "language": "jpn",
                "language_ietf": "ja",
                "number": 3,
                "uid": 1003
              },
              "type": "audio"
            },
            {
              "codec": "SubRip/SRT",
              "id": 3,
              "properties": {
                "codec_id": "S_TEXT/UTF8",
                "default_track": false,
                "forced_track": true,
                "language": "eng",
                "language_ietf": "en",
                "number": 4,
                "track_name": "Signs & Songs",
                "uid": 1004
              },
              "type": "subtitles"
            }
          ],
          "warnings": []
        }
        """

        let fileURL = URL(fileURLWithPath: "/Videos/Sample.mkv")
        let file = try MKVMergeInspector.decodeJSON(Data(json.utf8), fileURL: fileURL, autoExpand: true)

        #expect(file.fileName == "Sample.mkv")
        #expect(file.isExpanded == true)
        #expect(file.chaptersCount == 14)
        #expect(file.hasChapters == true)
        #expect(file.hasTags == true)
        #expect(file.attachments.count == 2)
        #expect(file.attachments[0].fileName == "Roboto-Regular.ttf")
        #expect(file.attachments[1].fileName == "cover.jpg")
        #expect(file.tracks.count == 4)
        #expect(file.tracks.map(\.trackNumber) == [1, 2, 3, 4])
        #expect(file.tracks.map(\.number) == file.tracks.map(\.trackNumber))
        #expect(!file.rawJSON.isEmpty)

        // Check per-type 1-based indexing and exact Inviska v11 row formatting
        #expect(file.tracks[0].type == .video)
        #expect(file.tracks[0].typeIndex == 1)
        #expect(file.tracks[0].isDefault == true)
        #expect(file.tracks[0].isForced == false)
        #expect(file.tracks[0].inviskaRowTitle == "Video 1 - Name: Main 4K HDR | Language: und | Codec: MPEG-H/HEVC/H.265")

        #expect(file.tracks[1].type == .audio)
        #expect(file.tracks[1].typeIndex == 1)
        #expect(file.tracks[1].inviskaRowTitle == "Audio 1 - Name: Atmos 7.1 | Language: eng | Codec: TrueHD Atmos")

        #expect(file.tracks[2].type == .audio)
        #expect(file.tracks[2].typeIndex == 2)
        #expect(file.tracks[2].displayName == "Unnamed")
        #expect(file.tracks[2].inviskaRowTitle == "Audio 2 - Name: Unnamed | Language: jpn | Codec: Opus")

        #expect(file.tracks[3].type == .subtitles)
        #expect(file.tracks[3].typeIndex == 1)
        #expect(file.tracks[3].isForced == true)
        #expect(file.tracks[3].inviskaRowTitle == "Subtitles 1 - Name: Signs & Songs | Language: eng | Codec: SubRip/SRT")
    }

    @Test("Throws containerNotRecognized for non-Matroska files")
    func unrecognizedContainerThrows() {
        let json = """
        {
          "container": { "recognized": false, "supported": false },
          "tracks": []
        }
        """
        #expect(throws: MKVMergeInspectorError.self) {
            _ = try MKVMergeInspector.decodeJSON(Data(json.utf8), fileURL: URL(fileURLWithPath: "/tmp/not.mkv"))
        }
    }

    @Test("Throws decodingFailed for invalid JSON")
    func malformedJSONThrows() {
        #expect(throws: MKVMergeInspectorError.self) {
            _ = try MKVMergeInspector.decodeJSON(Data("not-json".utf8), fileURL: URL(fileURLWithPath: "/tmp/bad.mkv"))
        }
    }

    @Test("Omits rawJSON retention when includeRawJSON is false")
    func omitsRawJSONDuringBatchInspection() throws {
        let json = """
        {
          "container": { "recognized": true, "supported": true, "type": "Matroska" },
          "tracks": [
            { "id": 0, "type": "video", "codec": "HEVC", "properties": { "codec_id": "V_MPEGH/ISO/HEVC" } }
          ]
        }
        """
        let file = try MKVMergeInspector.decodeJSON(
            Data(json.utf8),
            fileURL: URL(fileURLWithPath: "/tmp/batch.mkv"),
            autoExpand: true,
            includeRawJSON: false
        )
        #expect(file.tracks.count == 1)
        #expect(file.rawJSON.isEmpty)
    }

    @Test("Decodes all 7 Matroska track flags, enabled_track, and rich -J metadata (string and integer tags)")
    func decodesAllFlagsAndRichMetadata() throws {
        let wvc1PrivateData = "2800000080070000380400000100180057564331" + String(repeating: "00", count: 20)
        let divxPrivateData = "2800000080070000380400000100180044495658" + String(repeating: "00", count: 20)
        let json = """
        {
          "container": { "recognized": true, "supported": true, "type": "Matroska" },
          "tracks": [
            {
              "id": 0,
              "type": "video",
              "codec": "VFW VC-1",
              "properties": {
                "codec_id": "V_MS/VFW/FOURCC",
                "codec_private_data": "\(wvc1PrivateData)",
                "default_track": true,
                "forced_track": false,
                "flag_hearing_impaired": false,
                "flag_commentary": false,
                "flag_original": true,
                "flag_visual_impaired": false,
                "flag_text_descriptions": false,
                "enabled_track": true,
                "pixel_dimensions": "1920x1080",
                "default_duration": 41708333,
                "tag_number_of_bytes": "5481920441",
                "tag_bps": "24850000",
                "tag_duration": "00:29:24.800000000"
              }
            },
            {
              "id": 1,
              "type": "audio",
              "codec": "AC-3",
              "properties": {
                "codec_id": "A_AC3",
                "default_track": false,
                "forced_track": false,
                "flag_hearing_impaired": false,
                "flag_commentary": true,
                "flag_original": false,
                "flag_visual_impaired": true,
                "flag_text_descriptions": false,
                "enabled_track": false,
                "audio_channels": 6,
                "audio_sampling_frequency": 48000,
                "default_duration": 32000000,
                "tag_number_of_bytes": 141120000,
                "tag_bps": 640000,
                "tag_duration": "00:29:24.000000000"
              }
            },
            {
              "id": 2,
              "type": "subtitles",
              "codec": "SubRip/SRT",
              "properties": {
                "codec_id": "S_TEXT/UTF8",
                "default_track": true,
                "forced_track": true,
                "flag_hearing_impaired": true,
                "flag_commentary": true,
                "flag_original": true,
                "flag_visual_impaired": true,
                "flag_text_descriptions": true,
                "enabled_track": true,
                "tag_number_of_bytes": "not-a-number",
                "tag_bps": ""
              }
            },
            {
              "id": 3,
              "type": "video",
              "codec": "VFW DivX",
              "properties": {
                "codec_id": "V_MS/VFW/FOURCC",
                "codec_private_data": "\(divxPrivateData)"
              }
            }
          ]
        }
        """

        let file = try MKVMergeInspector.decodeJSON(
            Data(json.utf8),
            fileURL: URL(fileURLWithPath: "/Videos/Rich.mkv"),
            includeRawJSON: false
        )
        try #require(file.tracks.count == 4)

        // Track 0: VFW WVC1 video with string tag stats
        let video = file.tracks[0]
        #expect(video.isDefault == true)
        #expect(video.isForced == false)
        #expect(video.isOriginal == true)
        #expect(video.isEnabled == true)
        #expect(video.isHearingImpaired == false)
        #expect(video.isCommentary == false)
        #expect(video.isVisualImpaired == false)
        #expect(video.isTextDescriptions == false)
        #expect(video.pixelDimensions == "1920x1080")
        #expect(video.defaultDuration == 41_708_333)
        #expect(video.tagNumberOfBytes == 5_481_920_441)
        #expect(video.tagBPS == 24_850_000)
        #expect(video.tagDuration == "00:29:24.800000000")
        #expect(video.codecPrivateData == wvc1PrivateData)
        #expect(video.vfwFourCC == "WVC1")
        #expect(CodecExtensionMapper.fileExtension(for: video) == "vc1")

        // Track 1: Audio with integer tag stats and enabled_track == false
        let audio = file.tracks[1]
        #expect(audio.isCommentary == true)
        #expect(audio.isVisualImpaired == true)
        #expect(audio.isEnabled == false)
        #expect(audio.audioChannels == 6)
        #expect(audio.audioSamplingFrequency == 48_000)
        #expect(audio.defaultDuration == 32_000_000)
        #expect(audio.tagNumberOfBytes == 141_120_000)
        #expect(audio.tagBPS == 640_000)
        #expect(audio.tagDuration == "00:29:24.000000000")
        #expect(audio.vfwFourCC == nil)

        // Track 2: All 7 Matroska flags set; unparseable tag numbers degrade gracefully to nil
        let subs = file.tracks[2]
        #expect(subs.isDefault == true)
        #expect(subs.isForced == true)
        #expect(subs.isHearingImpaired == true)
        #expect(subs.isCommentary == true)
        #expect(subs.isOriginal == true)
        #expect(subs.isVisualImpaired == true)
        #expect(subs.isTextDescriptions == true)
        #expect(subs.isEnabled == true)
        #expect(subs.tagNumberOfBytes == nil)
        #expect(subs.tagBPS == nil)
        #expect(subs.audioChannels == nil)
        #expect(subs.pixelDimensions == nil)

        // Track 3: VFW non-VC-1 FourCC (DIVX) with absent optional fields and default isEnabled == true
        let divx = file.tracks[3]
        #expect(divx.vfwFourCC == "DIVX")
        #expect(CodecExtensionMapper.fileExtension(for: divx) == "avi")
        #expect(divx.isEnabled == true)
        #expect(divx.isDefault == false)
        #expect(divx.tagNumberOfBytes == nil)
        #expect(divx.audioChannels == nil)
        #expect(divx.audioSamplingFrequency == nil)
        #expect(divx.pixelDimensions == nil)
        #expect(divx.defaultDuration == nil)
        #expect(divx.tagBPS == nil)
        #expect(divx.tagDuration == nil)
    }

    @Test(
        "Each individual Matroska flag maps strictly to its own MKVTrack property",
        arguments: [
            "default_track",
            "forced_track",
            "flag_hearing_impaired",
            "flag_commentary",
            "flag_original",
            "flag_visual_impaired",
            "flag_text_descriptions"
        ]
    )
    func individualFlagMapping(flagKey: String) throws {
        let json = """
        {
          "container": { "recognized": true, "supported": true, "type": "Matroska" },
          "tracks": [
            {
              "id": 0,
              "type": "subtitles",
              "codec": "SRT",
              "properties": {
                "codec_id": "S_TEXT/UTF8",
                "\(flagKey)": true
              }
            }
          ]
        }
        """
        let file = try MKVMergeInspector.decodeJSON(
            Data(json.utf8),
            fileURL: URL(fileURLWithPath: "/tmp/flag.mkv"),
            includeRawJSON: false
        )
        let track = try #require(file.tracks.first)
        #expect(track.isDefault == (flagKey == "default_track"))
        #expect(track.isForced == (flagKey == "forced_track"))
        #expect(track.isHearingImpaired == (flagKey == "flag_hearing_impaired"))
        #expect(track.isCommentary == (flagKey == "flag_commentary"))
        #expect(track.isOriginal == (flagKey == "flag_original"))
        #expect(track.isVisualImpaired == (flagKey == "flag_visual_impaired"))
        #expect(track.isTextDescriptions == (flagKey == "flag_text_descriptions"))
        #expect(track.isEnabled == true)
    }

    @Test("Out-of-range track numbers decode as missing instead of trapping", arguments: [
        "9223372036854775808", "-9223372036854777856", "1e300"
    ])
    func outOfRangeTrackNumbers(_ number: String) throws {
        let json = """
        {
          "container": { "recognized": true, "supported": true, "type": "Matroska" },
          "tracks": [{
            "id": 0, "type": "audio", "codec": "AAC",
            "properties": {
              "codec_id": "A_AAC", "audio_channels": \(number),
              "audio_sampling_frequency": \(number), "default_duration": \(number)
            }
          }]
        }
        """
        let file = try MKVMergeInspector.decodeJSON(
            Data(json.utf8), fileURL: URL(fileURLWithPath: "/tmp/range.mkv"), includeRawJSON: false
        )
        let track = try #require(file.tracks.first)
        #expect(track.audioChannels == nil)
        #expect(track.audioSamplingFrequency == nil)
        #expect(track.defaultDuration == nil)
    }
}
