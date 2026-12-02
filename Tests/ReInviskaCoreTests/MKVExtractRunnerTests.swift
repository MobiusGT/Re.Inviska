import Foundation
import os
import ReInviskaCore
import Testing

@Suite("MKVExtractRunner")
struct MKVExtractRunnerTests {
    @Test("Builds single multi-mode mkvextract CLI arguments cleanly")
    func multiModeArgumentAssembly() {
        var prefs = ExtractionPreferences()
        prefs.chapterFormat = .ogmSimple
        prefs.extractAttachmentsToFontsFolder = true
        prefs.includeTrackNameInFilenames = false
        prefs.languageCodeFormat = .iso639_2

        let track1 = MKVTrack(
            id: 2,
            type: .audio,
            typeIndex: 1,
            codec: "TrueHD",
            codecID: "A_TRUEHD",
            language: "eng",
            isSelected: true
        )
        let track2 = MKVTrack(
            id: 3,
            type: .subtitles,
            typeIndex: 1,
            codec: "SubRip/SRT",
            codecID: "S_TEXT/UTF8",
            language: "eng",
            isSelected: true
        )
        let font = MKVAttachment(id: 5, fileName: "FontName.ttf", isSelected: true)

        let plan = ExtractionPlan(
            sourceURL: URL(fileURLWithPath: "/Movies/Movie.mkv"),
            outputDirectory: URL(fileURLWithPath: "/Out", isDirectory: true),
            selectedTracks: [track1, track2],
            extractTimecodes: true,
            extractCues: true,
            extractChapters: true,
            extractTags: true,
            extractCuesheet: true,
            selectedAttachments: [font],
            preferences: prefs
        )

        let args = MKVExtractRunner.buildArguments(for: plan)
        #expect(args == [
            "/Movies/Movie.mkv",
            "--gui-mode",
            "tracks",
            "2:/Out/Movie_track2.eng.thd",
            "3:/Out/Movie_track3.eng.srt",
            "timestamps_v2",
            "2:/Out/Movie_track2_timestamps.txt",
            "3:/Out/Movie_track3_timestamps.txt",
            "cues",
            "2:/Out/Movie_track2_cues.cue",
            "3:/Out/Movie_track3_cues.cue",
            "chapters",
            "--simple",
            "/Out/Movie_chapters.txt",
            "tags",
            "/Out/Movie_tags.xml",
            "cuesheet",
            "/Out/Movie_cuesheet.cue",
            "attachments",
            "5:/Out/Fonts/FontName.ttf"
        ])
    }

    @Test("Omits --simple for XML chapters and skips timecodes/cues when no tracks are selected")
    func xmlChaptersAndNoTracks() {
        let prefs = ExtractionPreferences(chapterFormat: .xml, extractAttachmentsToFontsFolder: false)
        let plan = ExtractionPlan(
            sourceURL: URL(fileURLWithPath: "/Movies/Film.mkv"),
            outputDirectory: URL(fileURLWithPath: "/Movies", isDirectory: true),
            selectedTracks: [],
            extractTimecodes: true,
            extractCues: true,
            extractChapters: true,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: prefs
        )

        let args = MKVExtractRunner.buildArguments(for: plan)
        #expect(args == [
            "/Movies/Film.mkv",
            "--gui-mode",
            "chapters",
            "/Movies/Film_chapters.xml"
        ])
    }

    @Test("Parses --gui-mode progress, warning, error, and info lines")
    func guiModeLineParser() {
        #expect(MKVExtractRunner.parseGUILine("#GUI#progress 0%") == .progress(0))
        #expect(MKVExtractRunner.parseGUILine("#GUI#progress 47%") == .progress(47))
        #expect(MKVExtractRunner.parseGUILine("  #GUI#progress 100%  ") == .progress(100))
        #expect(MKVExtractRunner.parseGUILine("#GUI#progress 145%") == .progress(100))
        #expect(MKVExtractRunner.parseGUILine("#GUI#warning Track 2 has missing timestamps") == .warning("Track 2 has missing timestamps"))
        #expect(MKVExtractRunner.parseGUILine("#GUI#error File could not be opened") == .error("File could not be opened"))
        #expect(MKVExtractRunner.parseGUILine("Extracting track 0 with the CodecID 'V_AV1'") == .info("Extracting track 0 with the CodecID 'V_AV1'"))
    }

    @Test("Evaluates MKVToolNix exit codes 0, 1, 2 and cancellation")
    func exitCodeEvaluation() {
        #expect(MKVExtractRunner.evaluateOutcome(exitCode: 0, wasCancelled: false, warnings: [], errors: []) == .succeeded)
        #expect(MKVExtractRunner.evaluateOutcome(exitCode: 1, wasCancelled: false, warnings: ["Minor issue"], errors: []) == .succeededWithWarnings(["Minor issue"]))
        #expect(MKVExtractRunner.evaluateOutcome(exitCode: 2, wasCancelled: false, warnings: [], errors: ["Fatal"]) == .failed(exitCode: 2, errors: ["Fatal"]))
        #expect(MKVExtractRunner.evaluateOutcome(exitCode: 15, wasCancelled: true, warnings: [], errors: []) == .cancelled)
    }

    @Test("Streams lines from ProcessRunner and handles SIGTERM cancellation cleanly")
    func streamingAndCancellation() async throws {
        let lines = LockedLines()
        let result = try await ProcessRunner.runStreaming(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s\n%s\n", "#GUI#progress 25%", "#GUI#progress 100%"]
        ) { line in
            lines.append(line)
        }
        #expect(result.exitCode == 0)
        #expect(result.wasCancelled == false)
        #expect(lines.snapshot() == ["#GUI#progress 25%", "#GUI#progress 100%"])

        let cancelTask = Task {
            try await ProcessRunner.runStreaming(
                executableURL: URL(fileURLWithPath: "/bin/sleep"),
                arguments: ["10"]
            ) { _ in }
        }
        try await Task.sleep(for: .milliseconds(100))
        cancelTask.cancel()
        let cancelResult = try await cancelTask.value
        #expect(cancelResult.wasCancelled == true)
    }

    @Test("End-to-end real MKV inspect and single-pass multi-mode extraction when MKVToolNix is installed")
    func endToEndRealMKVExtraction() async throws {
        let discovery = await ToolDiscoveryService().discover(configuration: ToolDiscoveryConfiguration())
        guard let mkvmergeURL = discovery.mkvmergeURL,
              let mkvextractURL = discovery.mkvextractURL else {
            return
        }

        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-e2e-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let srtURL = workDir.appendingPathComponent("sample.srt")
        try "1\n00:00:01,000 --> 00:00:03,000\nHello Re:Inviska\n".write(to: srtURL, atomically: true, encoding: .utf8)

        let chaptersURL = workDir.appendingPathComponent("chapters.xml")
        let chaptersXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Chapters>
          <EditionEntry>
            <ChapterAtom>
              <ChapterTimeStart>00:00:00.000000000</ChapterTimeStart>
              <ChapterDisplay>
                <ChapterString>Intro</ChapterString>
                <ChapterLanguage>eng</ChapterLanguage>
              </ChapterDisplay>
            </ChapterAtom>
          </EditionEntry>
        </Chapters>
        """
        try chaptersXML.write(to: chaptersURL, atomically: true, encoding: .utf8)

        let tagsURL = workDir.appendingPathComponent("tags.xml")
        let tagsXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Tags>
          <Tag>
            <Simple>
              <Name>ENCODER</Name>
              <String>Re:Inviska Test</String>
            </Simple>
          </Tag>
        </Tags>
        """
        try tagsXML.write(to: tagsURL, atomically: true, encoding: .utf8)

        let fontURL = workDir.appendingPathComponent("TestFont.ttf")
        try Data("FAKEFONTBYTES".utf8).write(to: fontURL)

        let mkvURL = workDir.appendingPathComponent("Demo.mkv")
        let muxResult = try await ProcessRunner.runAndCapture(
            executableURL: mkvmergeURL,
            arguments: [
                "-o", mkvURL.path,
                "--language", "0:eng",
                "--track-name", "0:English Main",
                "--default-track-flag", "0:yes",
                "--forced-display-flag", "0:yes",
                srtURL.path,
                "--chapters", chaptersURL.path,
                "--global-tags", tagsURL.path,
                "--attachment-mime-type", "application/x-truetype-font",
                "--attachment-name", "TestFont.ttf",
                "--attach-file", fontURL.path
            ]
        )
        #expect(muxResult.exitCode == 0)

        let prefs = ExtractionPreferences(
            autoExpandFiles: true,
            rememberOutputDirectory: true,
            detectTagsAndCuesheets: true,
            chapterFormat: .xml,
            extractAttachmentsToFontsFolder: true,
            languageCodeFormat: .iso639_2,
            includeTrackNameInFilenames: false
        )

        let inspector = MKVMergeInspector()
        let inspected = try await inspector.inspectFile(
            at: mkvURL,
            mkvmergeURL: mkvmergeURL,
            mkvextractURL: mkvextractURL,
            preferences: prefs
        )
        #expect(inspected.tracks.count == 1)
        #expect(inspected.tracks[0].type == .subtitles)
        #expect(inspected.tracks[0].isDefault == true)
        #expect(inspected.tracks[0].isForced == true)
        #expect(inspected.chaptersCount == 1)
        #expect(inspected.hasTags == true)
        #expect(inspected.attachments.count == 1)

        var selectedTrack = inspected.tracks[0]
        selectedTrack.isSelected = true
        var selectedAttachment = inspected.attachments[0]
        selectedAttachment.isSelected = true

        let plan = ExtractionPlan(
            sourceURL: mkvURL,
            outputDirectory: outDir,
            selectedTracks: [selectedTrack],
            extractTimecodes: true,
            extractCues: true,
            extractChapters: true,
            extractTags: true,
            extractCuesheet: false,
            selectedAttachments: [selectedAttachment],
            preferences: prefs
        )

        let seenMessages = LockedMessages()
        let runner = MKVExtractRunner()
        let outcome = try await runner.extract(plan: plan, mkvextractURL: mkvextractURL) { msg in
            seenMessages.append(msg)
        }

        #expect(outcome == .succeeded)
        #expect(seenMessages.sawProgress100())

        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Demo_track0.eng.srt").path))
        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Demo_track0_timestamps.txt").path))
        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Demo_track0_cues.cue").path))
        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Demo_chapters.xml").path))
        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Demo_tags.xml").path))
        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Fonts/TestFont.ttf").path))

        let extractedSRT = try String(contentsOf: outDir.appendingPathComponent("Demo_track0.eng.srt"), encoding: .utf8)
        #expect(extractedSRT.contains("Hello Re:Inviska"))
    }

    @Test("Enforces Overwrite, Skip, and Auto-rename collision policies cleanly")
    func collisionPolicies() {
        let track = MKVTrack(
            id: 3,
            type: .subtitles,
            typeIndex: 1,
            codec: "SubRip/SRT",
            codecID: "S_TEXT/UTF8",
            language: "eng",
            isSelected: true
        )
        let font = MKVAttachment(id: 1, fileName: "Roboto.ttf", isSelected: true)
        let existingPaths: Set<String> = [
            "/Out/Fonts/Roboto.ttf",
            "/Out/Episode1_track3.eng.srt"
        ]

        // 1. Overwrite keeps original targets even when files exist
        let overwritePrefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: true,
            existingFileBehavior: .overwrite
        )
        let overwritePlan = ExtractionPlan(
            sourceURL: URL(fileURLWithPath: "/Videos/Episode1.mkv"),
            outputDirectory: URL(fileURLWithPath: "/Out", isDirectory: true),
            selectedTracks: [track],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [font],
            preferences: overwritePrefs
        )
        let overwriteResolved = MKVExtractRunner.resolvePlan(overwritePlan) { existingPaths.contains($0.path) }
        #expect(overwriteResolved.hasWork == true)
        #expect(overwriteResolved.skippedFiles.isEmpty)
        #expect(overwriteResolved.arguments.contains("3:/Out/Episode1_track3.eng.srt"))
        #expect(overwriteResolved.arguments.contains("1:/Out/Fonts/Roboto.ttf"))

        // 2. Skip omits existing font while keeping new track (and skips Fonts/ creation)
        let partialExisting: Set<String> = ["/Out/Fonts/Roboto.ttf"]
        let skipPrefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: true,
            existingFileBehavior: .skip
        )
        let skipPlan = ExtractionPlan(
            sourceURL: URL(fileURLWithPath: "/Videos/Episode1.mkv"),
            outputDirectory: URL(fileURLWithPath: "/Out", isDirectory: true),
            selectedTracks: [track],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [font],
            preferences: skipPrefs
        )
        let partialSkip = MKVExtractRunner.resolvePlan(skipPlan) { partialExisting.contains($0.path) }
        #expect(partialSkip.hasWork == true)
        #expect(partialSkip.skippedFiles.map(\.path) == ["/Out/Fonts/Roboto.ttf"])
        #expect(partialSkip.requiresFontsSubfolder == false)
        #expect(!partialSkip.arguments.contains("attachments"))
        #expect(partialSkip.arguments.contains("3:/Out/Episode1_track3.eng.srt"))

        // 3. Skip when ALL files already exist -> hasWork == false and empty arguments
        let allSkip = MKVExtractRunner.resolvePlan(skipPlan) { existingPaths.contains($0.path) }
        #expect(allSkip.hasWork == false)
        #expect(allSkip.arguments.isEmpty)
        #expect(allSkip.skippedFiles.count == 2)

        // 4. Auto-rename appends (1), (2) without overwriting existing files
        let duplicateFont = MKVAttachment(id: 2, fileName: "Roboto.ttf", isSelected: true)
        let renamePrefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: true,
            existingFileBehavior: .autoRename
        )
        let renamePlan = ExtractionPlan(
            sourceURL: URL(fileURLWithPath: "/Videos/Episode1.mkv"),
            outputDirectory: URL(fileURLWithPath: "/Out", isDirectory: true),
            selectedTracks: [track],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [font, duplicateFont],
            preferences: renamePrefs
        )
        let renamed = MKVExtractRunner.resolvePlan(renamePlan) { existingPaths.contains($0.path) }
        #expect(renamed.hasWork == true)
        #expect(renamed.skippedFiles.isEmpty)
        #expect(renamed.requiresFontsSubfolder == true)
        #expect(renamed.arguments.contains("3:/Out/Episode1_track3.eng (1).srt"))
        #expect(renamed.arguments.contains("1:/Out/Fonts/Roboto (1).ttf"))
        #expect(renamed.arguments.contains("2:/Out/Fonts/Roboto (2).ttf"))
    }
}

private final class LockedMessages: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [MKVExtractGUIMessage]())

    func append(_ message: MKVExtractGUIMessage) {
        storage.withLock { $0.append(message) }
    }

    func sawProgress100() -> Bool {
        storage.withLock { $0.contains(.progress(100)) }
    }
}

private final class LockedLines: Sendable {
    private let storage = OSAllocatedUnfairLock(initialState: [String]())

    func append(_ line: String) {
        storage.withLock { $0.append(line) }
    }

    func snapshot() -> [String] {
        storage.withLock { $0 }
    }
}
