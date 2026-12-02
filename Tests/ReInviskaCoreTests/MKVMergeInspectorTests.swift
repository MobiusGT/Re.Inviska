import Foundation
import ReInviskaCore
import Testing

@Suite("MKVMergeInspector")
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
}
