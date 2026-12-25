import Foundation
import ReInviskaCore
import Testing

@Suite("SelectionPreset & Expanded Batch Models")
struct SelectionPresetTests {
    // MARK: - SelectionRule Language Matching

    struct LanguageMatchCase: Sendable, CustomTestStringConvertible {
        let query: String
        let language: String?
        let languageIETF: String?
        let expected: Bool
        var testDescription: String {
            "\(query) vs (\(language ?? "nil"), \(languageIETF ?? "nil")) -> \(expected)"
        }
    }

    @Test(
        "SelectionRule normalizes language queries across ISO 639-1, 639-2/B, 639-2/T, and BCP 47",
        arguments: [
            LanguageMatchCase(query: "en", language: "eng", languageIETF: "en-US", expected: true),
            LanguageMatchCase(query: "eng", language: "en", languageIETF: nil, expected: true),
            LanguageMatchCase(query: "ja", language: "jpn", languageIETF: "ja-JP", expected: true),
            LanguageMatchCase(query: "jpn", language: nil, languageIETF: "ja-JP", expected: true),
            LanguageMatchCase(query: "fr", language: "fre", languageIETF: nil, expected: true),
            LanguageMatchCase(query: "fre", language: "fra", languageIETF: "fr-CA", expected: true),
            LanguageMatchCase(query: "fra", language: "fre", languageIETF: nil, expected: true),
            LanguageMatchCase(query: "de", language: "ger", languageIETF: nil, expected: true),
            LanguageMatchCase(query: "ger", language: "deu", languageIETF: "de-AT", expected: true),
            LanguageMatchCase(query: "zh", language: "chi", languageIETF: "zh-Hans", expected: true),
            LanguageMatchCase(query: "chi", language: "zho", languageIETF: nil, expected: true),
            LanguageMatchCase(query: "pt", language: nil, languageIETF: "pt-BR", expected: true),
            LanguageMatchCase(query: "pt-BR", language: "por", languageIETF: "pt-BR", expected: true),
            LanguageMatchCase(query: "pt-BR", language: "por", languageIETF: "pt-PT", expected: false),
            LanguageMatchCase(query: "pt-BR", language: "por", languageIETF: nil, expected: false),
            LanguageMatchCase(query: "und", language: "und", languageIETF: nil, expected: true),
            LanguageMatchCase(query: "und", language: nil, languageIETF: nil, expected: true),
            LanguageMatchCase(query: "und", language: "eng", languageIETF: nil, expected: false),
            LanguageMatchCase(query: "en", language: "und", languageIETF: nil, expected: false),
            LanguageMatchCase(query: "en", language: "jpn", languageIETF: "ja", expected: false),
            LanguageMatchCase(query: "fil", language: "fil", languageIETF: nil, expected: true),
            LanguageMatchCase(query: "qaa", language: "qaa", languageIETF: nil, expected: true)
        ]
    )
    func languageMatching(_ testCase: LanguageMatchCase) {
        let track = MKVTrack(
            id: 1,
            type: .subtitles,
            typeIndex: 1,
            codec: "SubRip/SRT",
            codecID: "S_TEXT/UTF8",
            language: testCase.language,
            languageIETF: testCase.languageIETF
        )
        let rule = SelectionRule(language: testCase.query)
        #expect(rule.matches(track) == testCase.expected)
    }

    // MARK: - SelectionRule Codec Matching & Normalized Labels

    struct CodecLabelCase: Sendable, CustomTestStringConvertible {
        let type: MKVTrackType
        let codec: String
        let codecID: String
        let vfwFourCC: String?
        let expectedLabel: String
        var testDescription: String { "\(codecID) -> \(expectedLabel)" }
    }

    @Test(
        "MKVTrack.normalizedCodecLabel produces concise, deterministic labels across Matroska codecs",
        arguments: [
            CodecLabelCase(type: .video, codec: "HEVC/H.265/MPEG-H", codecID: "V_MPEGH/ISO/HEVC", vfwFourCC: nil, expectedLabel: "HEVC"),
            CodecLabelCase(type: .video, codec: "MPEG-4p10/AVC/H.264", codecID: "V_MPEG4/ISO/AVC", vfwFourCC: nil, expectedLabel: "AVC"),
            CodecLabelCase(type: .video, codec: "AV1", codecID: "V_AV1", vfwFourCC: nil, expectedLabel: "AV1"),
            CodecLabelCase(type: .video, codec: "VP9", codecID: "V_VP9", vfwFourCC: nil, expectedLabel: "VP9"),
            CodecLabelCase(type: .video, codec: "VFW", codecID: "V_MS/VFW/FOURCC", vfwFourCC: "WVC1", expectedLabel: "VC-1"),
            CodecLabelCase(type: .video, codec: "VFW", codecID: "V_MS/VFW/FOURCC", vfwFourCC: "DIVX", expectedLabel: "DIVX"),
            CodecLabelCase(type: .audio, codec: "TrueHD Atmos", codecID: "A_TRUEHD", vfwFourCC: nil, expectedLabel: "TrueHD"),
            CodecLabelCase(type: .audio, codec: "FLAC", codecID: "A_FLAC", vfwFourCC: nil, expectedLabel: "FLAC"),
            CodecLabelCase(type: .audio, codec: "E-AC-3", codecID: "A_EAC3", vfwFourCC: nil, expectedLabel: "E-AC-3"),
            CodecLabelCase(type: .audio, codec: "AC-3", codecID: "A_AC3", vfwFourCC: nil, expectedLabel: "AC-3"),
            CodecLabelCase(type: .audio, codec: "DTS-HD Master Audio", codecID: "A_DTS/EXPRESS", vfwFourCC: nil, expectedLabel: "DTS"),
            CodecLabelCase(type: .audio, codec: "AAC", codecID: "A_AAC/MPEG4/LC", vfwFourCC: nil, expectedLabel: "AAC"),
            CodecLabelCase(type: .audio, codec: "Opus", codecID: "A_OPUS", vfwFourCC: nil, expectedLabel: "Opus"),
            CodecLabelCase(type: .subtitles, codec: "HDMV PGS", codecID: "S_HDMV/PGS", vfwFourCC: nil, expectedLabel: "PGS"),
            CodecLabelCase(type: .subtitles, codec: "SubStationAlpha", codecID: "S_TEXT/ASS", vfwFourCC: nil, expectedLabel: "ASS"),
            CodecLabelCase(type: .subtitles, codec: "ASS", codecID: "S_ASS", vfwFourCC: nil, expectedLabel: "ASS"),
            CodecLabelCase(type: .subtitles, codec: "SubRip/SRT", codecID: "S_TEXT/UTF8", vfwFourCC: nil, expectedLabel: "SRT"),
            CodecLabelCase(type: .subtitles, codec: "VobSub", codecID: "S_VOBSUB", vfwFourCC: nil, expectedLabel: "VobSub"),
            CodecLabelCase(type: .subtitles, codec: "WebVTT", codecID: "S_TEXT/WEBVTT", vfwFourCC: nil, expectedLabel: "WebVTT"),
            CodecLabelCase(type: .audio, codec: "Proprietary", codecID: "A_CUSTOM/FUTURE", vfwFourCC: nil, expectedLabel: "Proprietary")
        ]
    )
    func normalizedCodecLabels(_ testCase: CodecLabelCase) {
        let track = MKVTrack(
            id: 0,
            type: testCase.type,
            typeIndex: 1,
            codec: testCase.codec,
            codecID: testCase.codecID,
            vfwFourCC: testCase.vfwFourCC
        )
        #expect(track.normalizedCodecLabel == testCase.expectedLabel)
        let key = BatchCodecKey.key(matching: track)
        #expect(key == BatchCodecKey(type: testCase.type, codecLabel: testCase.expectedLabel))
        #expect(key?.displayTitle == "\(testCase.type.inviskaLabelPrefix): \(testCase.expectedLabel)")
        #expect(key?.matches(track) == true)
    }

    @Test("SelectionRule matches normalized codec labels, codec IDs, and display names without false positives")
    func codecQueryMatching() {
        let assTrack = MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "SubStationAlpha", codecID: "S_TEXT/ASS")
        let eac3Track = MKVTrack(id: 2, type: .audio, typeIndex: 1, codec: "E-AC-3 JOC", codecID: "A_EAC3")
        let ac3Track = MKVTrack(id: 3, type: .audio, typeIndex: 2, codec: "AC-3", codecID: "A_AC3")

        #expect(SelectionRule(codecQuery: "ASS").matches(assTrack))
        #expect(SelectionRule(codecQuery: "ass").matches(assTrack))
        #expect(SelectionRule(codecQuery: "S_TEXT/ASS").matches(assTrack))
        #expect(SelectionRule(codecQuery: "S_ASS").matches(assTrack))
        #expect(SelectionRule(codecQuery: "SubStationAlpha").matches(assTrack))
        #expect(!SelectionRule(codecQuery: "SSA").matches(assTrack))

        #expect(SelectionRule(codecQuery: "E-AC-3").matches(eac3Track))
        #expect(SelectionRule(codecQuery: "eac3").matches(eac3Track))
        #expect(SelectionRule(codecQuery: "A_EAC3").matches(eac3Track))
        #expect(SelectionRule(codecQuery: "E-AC-3 JOC").matches(eac3Track))
        #expect(!SelectionRule(codecQuery: "AC-3").matches(eac3Track))
        #expect(!SelectionRule(codecQuery: "ac3").matches(eac3Track))

        #expect(SelectionRule(codecQuery: "AC-3").matches(ac3Track))
        #expect(SelectionRule(codecQuery: "ac3").matches(ac3Track))
        #expect(!SelectionRule(codecQuery: "eac3").matches(ac3Track))
    }

    // MARK: - Name Pattern & Invalid Regex Safety

    @Test("Name pattern supports case-insensitive substrings and safe regex with invalid-regex fallback")
    func namePatternAndRegexSafety() {
        let signsTrack = MKVTrack(
            id: 1,
            type: .subtitles,
            typeIndex: 1,
            codec: "ASS",
            codecID: "S_TEXT/ASS",
            trackName: "English Signs & Songs"
        )
        let unnamedTrack = MKVTrack(
            id: 2,
            type: .subtitles,
            typeIndex: 2,
            codec: "ASS",
            codecID: "S_TEXT/ASS",
            trackName: nil
        )

        // Substring (case-insensitive)
        #expect(SelectionRule(namePattern: "signs").matches(signsTrack))
        #expect(SelectionRule(namePattern: "SONGS").matches(signsTrack))
        #expect(!SelectionRule(namePattern: "commentary").matches(signsTrack))
        #expect(!SelectionRule(namePattern: "signs").matches(unnamedTrack))

        // Valid regex
        let regexRule = SelectionRule(namePattern: "^english\\s+(signs|dialogue)", isRegex: true)
        #expect(SelectionRule.isValidNamePattern("^english\\s+(signs|dialogue)", isRegex: true))
        #expect(regexRule.matches(signsTrack))
        #expect(!regexRule.matches(unnamedTrack))

        // Invalid regex must never crash and returns false
        for invalidPattern in ["[unclosed", "*leadingQuantifier", "(unmatched", "\\"] {
            #expect(!SelectionRule.isValidNamePattern(invalidPattern, isRegex: true))
            let brokenRule = SelectionRule(namePattern: invalidPattern, isRegex: true)
            #expect(!brokenRule.matches(signsTrack))
            #expect(!SelectionRule.matchesTrackName(signsTrack, pattern: invalidPattern, isRegex: true))
        }

        // Empty rule matches nothing
        #expect(!SelectionRule().hasAnyCriterion)
        #expect(!SelectionRule().matches(signsTrack))
        #expect(!SelectionRule(language: "   ", codecQuery: "", namePattern: "  ").matches(signsTrack))
    }

    // MARK: - Preset OR/AND Semantics, Application & Codable

    @Test("SelectionPreset ORs rules, ANDs criteria within each rule, and applies metadata flags cleanly")
    func presetMatchingAndApplication() {
        let animePreset = SelectionPreset(
            name: "Anime Archive",
            rules: [
                SelectionRule(trackType: .audio, language: "ja", requiredFlags: [.original]),
                SelectionRule(
                    trackType: .subtitles,
                    language: "en",
                    requiredFlags: [.forced],
                    codecQuery: "ASS",
                    namePattern: "signs"
                )
            ],
            selectAttachments: true,
            selectChapters: true,
            selectTags: false
        )

        let jpOrigAudio = MKVTrack(
            id: 1, type: .audio, typeIndex: 1, codec: "FLAC", codecID: "A_FLAC",
            language: "jpn", isOriginal: true
        )
        let jpDubAudio = MKVTrack(
            id: 2, type: .audio, typeIndex: 2, codec: "FLAC", codecID: "A_FLAC",
            language: "jpn", isOriginal: false
        )
        let enSignsASS = MKVTrack(
            id: 3, type: .subtitles, typeIndex: 1, codec: "SubStationAlpha", codecID: "S_TEXT/ASS",
            trackName: "Signs & Songs", language: "eng", isForced: true
        )
        let enSignsPGS = MKVTrack(
            id: 4, type: .subtitles, typeIndex: 2, codec: "HDMV PGS", codecID: "S_HDMV/PGS",
            trackName: "Signs & Songs", language: "eng", isForced: true
        )

        #expect(animePreset.matches(jpOrigAudio))
        #expect(!animePreset.matches(jpDubAudio))
        #expect(animePreset.matches(enSignsASS))
        #expect(!animePreset.matches(enSignsPGS))

        let file = MKVFile(
            url: URL(fileURLWithPath: "/Videos/Episode_01.mkv"),
            tracks: [jpOrigAudio, jpDubAudio, enSignsASS, enSignsPGS],
            chaptersCount: 5,
            hasTags: true,
            hasCuesheet: true,
            attachments: [
                MKVAttachment(id: 1, fileName: "FontA.ttf"),
                MKVAttachment(id: 2, fileName: "FontB.otf")
            ],
            extractChapters: false,
            extractCuesheet: true,
            extractTags: true
        )

        let applied = animePreset.applied(to: file)
        #expect(applied.tracks.map(\.isSelected) == [true, false, true, false])
        #expect(applied.attachments.map(\.isSelected) == [true, true])
        #expect(applied.extractChapters == true)
        #expect(applied.extractTags == false)
        #expect(applied.extractCuesheet == false)

        // File without chapters keeps extractChapters == false even when preset has selectChapters == true
        let noChaptersFile = MKVFile(url: URL(fileURLWithPath: "/Videos/Short.mkv"), chaptersCount: 0, hasTags: false)
        let appliedNoChapters = animePreset.applied(to: noChaptersFile)
        #expect(appliedNoChapters.extractChapters == false)
        #expect(appliedNoChapters.extractTags == false)
    }

    @Test("SelectionPreset round-trips through JSON and decodes legacy/unknown flag fields leniently")
    func presetCodableRoundTrip() throws {
        let preset = SelectionPreset(
            name: "SDH & Commentary",
            rules: [
                SelectionRule(
                    trackType: .subtitles,
                    language: "en",
                    requiredFlags: [.hearingImpaired, .default],
                    codecQuery: "SRT",
                    namePattern: "SDH|CC",
                    isRegex: true
                ),
                SelectionRule(
                    trackType: .audio,
                    requiredFlags: [.commentary]
                )
            ],
            selectAttachments: false,
            selectChapters: true,
            selectTags: true
        )

        let encoded = try JSONEncoder().encode(preset)
        let decoded = try JSONDecoder().decode(SelectionPreset.self, from: encoded)
        #expect(decoded == preset)

        // Lenient decoding with missing optional keys and an unknown future flag raw value
        let forwardCompatJSON = Data(#"""
        {
          "name": "Future Preset",
          "rules": [
            {
              "trackType": "audio",
              "requiredFlags": ["commentary", "futureFlag"]
            }
          ]
        }
        """#.utf8)
        let lenient = try JSONDecoder().decode(SelectionPreset.self, from: forwardCompatJSON)
        #expect(lenient.name == "Future Preset")
        #expect(lenient.rules.count == 1)
        #expect(lenient.rules[0].trackType == .audio)
        #expect(lenient.rules[0].requiredFlags == [.commentary])
        #expect(lenient.rules[0].isRegex == false)
        #expect(lenient.selectAttachments == false)
        #expect(lenient.selectChapters == false)
        #expect(lenient.selectTags == false)
    }

    @Test("BatchLanguageFlagKey.keys(matching:) and matches(_:) agree for all new v1.2 flags")
    func batchLanguageFlagKeyAgreement() {
        let tracks: [MKVTrack] = [
            MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC", isCommentary: true, isOriginal: true),
            MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "FLAC", codecID: "A_FLAC", language: "jpn", isDefault: true, isHearingImpaired: true, isCommentary: true, isOriginal: true),
            MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS", language: "eng", isDefault: true, isForced: true, isHearingImpaired: true, isCommentary: true, isOriginal: true),
            MKVTrack(id: 3, type: .other, typeIndex: 1, codec: "Data", codecID: "D_OTHER", isHearingImpaired: true, isCommentary: true, isOriginal: true)
        ]

        let allKeys: [BatchLanguageFlagKey] = [
            .language(type: .audio, code: "jpn"),
            .language(type: .subtitles, code: "eng"),
            .defaultAudio,
            .defaultSubtitles,
            .forcedSubtitles,
            .hearingImpaired(type: .audio),
            .hearingImpaired(type: .subtitles),
            .hearingImpaired(type: .video),
            .commentary(type: .audio),
            .commentary(type: .subtitles),
            .commentary(type: .video),
            .original(type: .audio),
            .original(type: .subtitles),
            .original(type: .video)
        ]

        for track in tracks {
            let emitted = Set(BatchLanguageFlagKey.keys(matching: track))
            for key in allKeys {
                #expect(key.matches(track) == emitted.contains(key))
            }
        }
    }
}
