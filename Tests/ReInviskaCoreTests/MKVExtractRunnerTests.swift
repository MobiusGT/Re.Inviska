import Foundation
import os
@testable import ReInviskaCore
import Testing

@Suite("MKVExtractRunner", .serialized, .timeLimit(.minutes(1)))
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
            includeTrackNameInFilenames: false,
            // The muxed track is forced; pin v1.0.0 naming (v1.1.0 defaults append `.forced`).
            appendForcedTag: false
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
        // Batch inspection must NOT retain eager rawJSON in memory; fetchPrettyJSON loads it on demand.
        #expect(inspected.rawJSON.isEmpty)
        let onDemandJSON = try await inspector.fetchPrettyJSON(for: mkvURL, mkvmergeURL: mkvmergeURL)
        #expect(onDemandJSON.contains("\"TestFont.ttf\""))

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

        // Reuse this synthetic source after extraction. Keep live processes away from the
        // process-wide cancellation test and leave the parallel header runner suite hermetic.
        if let editor = discovery.mkvpropeditURL {
            let plans = MKVPropEditRunner.buildPlans(
                files: [inspected], selectedTrackIDsByFile: [inspected.id: [selectedTrack.id]],
                patch: .init(language: "zh-TW", isDefault: false, nameChange: .clear, isForced: false),
                mkvpropeditURL: editor
            )
            let edits = await MKVPropEditRunner().run(plans: plans)
            try #require(edits.successCount == 1)
            let changed = try await inspector.inspectFile(
                at: mkvURL, mkvmergeURL: mkvmergeURL, mkvextractURL: nil, preferences: prefs
            )
            let track = try #require(changed.tracks.first)
            #expect(track.languageIETF == "zh-TW")
            #expect(track.language == "chi")
            #expect(track.trackName == nil)
            #expect(!track.isDefault && !track.isForced)
            #expect(changed.attachments == inspected.attachments)
            #expect(changed.chaptersCount == inspected.chaptersCount)
            #expect(changed.hasTags == inspected.hasTags)
        }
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

    @Test("Rejects non-file leading '-' and '@' URLs while normalizing valid local paths")
    func leadingDashAndAtPathHandling() {
        let track = MKVTrack(
            id: 0,
            type: .subtitles,
            typeIndex: 1,
            codec: "SRT",
            codecID: "S_TEXT/UTF8",
            language: "eng",
            isSelected: true
        )
        let negativeTrack = MKVTrack(
            id: -1,
            type: .audio,
            typeIndex: 1,
            codec: "Opus",
            codecID: "A_OPUS",
            isSelected: true
        )
        let negativeAttachment = MKVAttachment(id: -2, fileName: "bad.ttf", isSelected: true)

        // 1. Relative non-file URLs starting with '-' or '@' are rejected everywhere
        let dashNonFile = URL(string: "--redirect-output=/tmp/evil.mkv")!
        let atNonFile = URL(string: "@options.mkv")!
        #expect(!dashNonFile.isFileURL)
        #expect(!atNonFile.isFileURL)

        for badURL in [dashNonFile, atNonFile] {
            let plan = ExtractionPlan(
                sourceURL: badURL,
                outputDirectory: URL(fileURLWithPath: "/Out", isDirectory: true),
                selectedTracks: [track],
                extractTimecodes: false,
                extractCues: false,
                extractChapters: true,
                extractTags: false,
                extractCuesheet: false,
                selectedAttachments: [],
                preferences: ExtractionPreferences()
            )
            let resolved = MKVExtractRunner.resolvePlan(plan)
            #expect(resolved.hasWork == false)
            #expect(resolved.arguments.isEmpty)

            #expect(throws: MKVMergeInspectorError.self) {
                _ = try MKVMergeInspector.normalizedLocalPath(for: badURL)
            }
            #expect(FilesListView.validatedDroppedFileURL(from: badURL) == nil)
            #expect(FilesListView.validatedDroppedFileURL(from: badURL.absoluteString) == nil)
        }

        #expect(AppViewModel.collectSupportedFiles(from: [dashNonFile, atNonFile]).isEmpty)

        // 2. Legitimate local files whose basenames start with '-' or '@' normalize to leading '/' paths
        let localDash = URL(fileURLWithPath: "/Movies/-dash-movie.mkv")
        let localAt = URL(fileURLWithPath: "/Movies/@at-movie.mkv")
        #expect((try? MKVMergeInspector.normalizedLocalPath(for: localDash)) == "/Movies/-dash-movie.mkv")
        #expect((try? MKVMergeInspector.normalizedLocalPath(for: localAt)) == "/Movies/@at-movie.mkv")
        #expect(FilesListView.validatedDroppedFileURL(from: localDash)?.path == "/Movies/-dash-movie.mkv")
        #expect(FilesListView.validatedDroppedFileURL(from: localAt.path)?.path == "/Movies/@at-movie.mkv")

        // 3. Negative track & attachment IDs are filtered out while valid tracks resolve normally
        let planWithNegativeIDs = ExtractionPlan(
            sourceURL: localDash,
            outputDirectory: URL(fileURLWithPath: "/Out", isDirectory: true),
            selectedTracks: [negativeTrack, track],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [negativeAttachment],
            preferences: ExtractionPreferences()
        )
        let resolvedSafe = MKVExtractRunner.resolvePlan(planWithNegativeIDs)
        #expect(resolvedSafe.arguments.first == "/Movies/-dash-movie.mkv")
        #expect(resolvedSafe.arguments.contains("0:/Out/-dash-movie_track0.eng.srt"))
        #expect(!resolvedSafe.arguments.contains(where: { $0.hasPrefix("-1:") || $0.hasPrefix("-2:") }))
        #expect(!resolvedSafe.arguments.contains("attachments"))
    }

    @Test("ProcessRunner handles pre-cancellation, SIGKILL escalation, grandchild FD timeout, and buffer caps")
    func processRunnerCancellationCleanupAndCaps() async throws {
        // 1. Pre-cancelled task does not launch executable
        let markerURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-pre-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: markerURL) }

        let preCancelled = Task {
            try? await Task.sleep(for: .milliseconds(30))
            return try await ProcessRunner.runAndCapture(
                executableURL: URL(fileURLWithPath: "/usr/bin/touch"),
                arguments: [markerURL.path]
            )
        }
        preCancelled.cancel()
        let preCancelResult = try await preCancelled.value
        #expect(preCancelResult.wasCancelled == true)
        #expect(!FileManager.default.fileExists(atPath: markerURL.path))

        // 2. SIGTERM -> SIGKILL escalation kills a process ignoring SIGTERM
        let stubIgnoreTerm = Task {
            try await ProcessRunner.runStreaming(
                executableURL: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-c", "trap '' TERM; while true; do sleep 1; done"],
                terminationGracePeriod: 0.15,
                eofDrainTimeout: 0.2
            ) { _ in }
        }
        try await Task.sleep(for: .milliseconds(120))
        stubIgnoreTerm.cancel()
        let killedResult = try await stubIgnoreTerm.value
        #expect(killedResult.wasCancelled == true)

        // 3. Grandchild inheriting stdout FD does not cause permanent hang past eofDrainTimeout
        let grandchildRes = try await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "echo parent-done; (sleep 5) & exit 0"],
            eofDrainTimeout: 0.25
        )
        #expect(grandchildRes.exitCode == 0)
        #expect(grandchildRes.stdoutString.contains("parent-done"))

        // 4. maxCaptureBytes caps stdout retention cleanly
        let cappedRes = try await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/python3"),
            arguments: ["-c", "print('A' * 10000)"],
            maxCaptureBytes: 256
        )
        #expect(cappedRes.exitCode == 0)
        #expect(cappedRes.stdout.count == 256)
        #expect(cappedRes.stdoutTruncated == true)

        // 5. maxLineBytes caps single-line streaming memory on non-newline output
        let streamedLines = LockedLines()
        let streamRes = try await ProcessRunner.runStreaming(
            executableURL: URL(fileURLWithPath: "/usr/bin/python3"),
            arguments: ["-c", "import sys; sys.stdout.write('B' * 5000 + '\\nok\\n')"],
            maxLineBytes: 256
        ) { line in
            streamedLines.append(line)
        }
        #expect(streamRes.exitCode == 0)
        let captured = streamedLines.snapshot()
        #expect(captured.count == 2)
        #expect(captured[0].contains("[truncated]"))
        #expect(captured[1] == "ok")
    }

    /// Runs in its own process: the call kills every tool this process started, including those of parallel suites.
    @Test("terminateAllActiveProcesses cleans up active child processes")
    func terminateAllActiveProcesses() async {
        await #expect(processExitsWith: .success) {
            let sleeper = Task {
                try await ProcessRunner.runAndCapture(
                    executableURL: URL(fileURLWithPath: "/bin/sleep"),
                    arguments: ["20"]
                )
            }
            for _ in 0..<500 where ProcessRunner.activeProcessCount == 0 {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(ProcessRunner.activeProcessCount == 1)
            ProcessRunner.terminateAllActiveProcesses(gracePeriod: 0.2)
            #expect(try await sleeper.value.exitCode != 0)
            #expect(ProcessRunner.activeProcessCount == 0)
        }
    }

    @Test("Wrap real MKVToolNix video and AAC in a single pass", arguments: [false, true])
    func realStreamWrapping(_ hevc: Bool) async throws {
        let tools = await ToolDiscoveryService().discover(configuration: ToolDiscoveryConfiguration())
        guard let merge = tools.mkvmergeURL, let extract = tools.mkvextractURL else { return }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let source = dir.appendingPathComponent("Test.mkv")
        let video = dir.appendingPathComponent(hevc ? "test.h265" : "test.h264")
        try StreamContainerWrapperTests.video(hevc: hevc).write(to: video)
        let audio = dir.appendingPathComponent("test.aac")
        var packets = Data()
        for _ in 0..<20 { packets += StreamContainerWrapperTests.aac }
        try packets.write(to: audio)
        let mux = try await ProcessRunner.runAndCapture(
            executableURL: merge, arguments: ["-o", source.path, "--default-duration", "0:25fps", video.path, audio.path]
        )
        try #require(mux.exitCode <= 1)
        let tracks = [
            MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "Video",
                     codecID: hevc ? "V_MPEGH/ISO/HEVC" : "V_MPEG4/ISO/AVC", defaultDuration: 40_000_000),
            MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "AAC", codecID: "A_AAC")
        ]
        let plan = ExtractionPlan(
            sourceURL: source, outputDirectory: out, selectedTracks: tracks, extractTimecodes: hevc,
            extractCues: false, extractChapters: false, extractTags: false, extractCuesheet: false,
            selectedAttachments: [], preferences: ExtractionPreferences(
                existingFileBehavior: hevc ? .overwrite : .autoRename, wrapRawStreamsInPlayableContainer: true
            )
        )
        let resolved = MKVExtractRunner.resolvePlan(plan)
        let wrapped = try #require(resolved.streamWraps.first)
        if hevc {
            try fm.createDirectory(at: out, withIntermediateDirectories: false)
            try Data("old".utf8).write(to: wrapped.destinationURL)
        }
        let messages = LockedLines()
        let result = try await MKVExtractRunner().extractDetailed(plan: plan, resolved: resolved, mkvextractURL: extract) {
            if case .info(let text) = $0 { messages.append(text) }
        }
        #expect(messages.snapshot().filter { $0.hasPrefix("Wrapped track") }.count == 2)
        #expect(result.outcome == .succeeded)
        #expect(result.summary.convertedOutputsCount == 2)
        let files = try fm.contentsOfDirectory(atPath: out.path)
        #expect(files.sorted() == resolved.outputFiles.map(\.lastPathComponent).sorted())
        if hevc {
            let timestamps = try String(contentsOf: #require(wrapped.timestampsDestination), encoding: .utf8)
            #expect(try StreamContainerWrapper.parseTimestamps(timestamps).count >= 9)
        } else {
            #expect(files.count == 2)
        }
        try await StreamContainerWrapperTests.checkVideo(wrapped.destinationURL)
    }

    @Test("Failed wrapping preserves an existing file, removes staging, and refuses links before launch")
    func wrappingOverwriteSafety() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let mock = dir.appendingPathComponent("mock")
        try Self.writeMockMKVExtract(at: mock, assPayload: "invalid AAC", chaptersXMLPayload: "", attachmentPayloads: [:])
        let plan = ExtractionPlan(
            sourceURL: dir.appendingPathComponent("Test.mkv"), outputDirectory: out,
            selectedTracks: [MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "AAC", codecID: "A_AAC")],
            extractTimecodes: false, extractCues: false, extractChapters: false, extractTags: false,
            extractCuesheet: false, selectedAttachments: [],
            preferences: ExtractionPreferences(existingFileBehavior: .overwrite, wrapRawStreamsInPlayableContainer: true)
        )
        let resolved = MKVExtractRunner.resolvePlan(plan)
        let destination = try #require(resolved.outputFiles.first)
        let prior = Data("keep this".utf8)
        try prior.write(to: destination)
        let runner = MKVExtractRunner()
        let result = try await runner.extractDetailed(plan: plan, resolved: resolved, mkvextractURL: mock) { _ in }
        guard case .failed = result.outcome else {
            Issue.record("Expected a failed wrap, got \(result.outcome)")
            return
        }
        #expect(result.convertedOutputsCount == 0)
        #expect(try Data(contentsOf: destination) == prior)
        #expect(try fm.contentsOfDirectory(atPath: out.path) == [destination.lastPathComponent])
        let outside = dir.appendingPathComponent("outside")
        try fm.moveItem(at: destination, to: outside)
        try fm.createSymbolicLink(at: destination, withDestinationURL: outside)
        await #expect(throws: MKVExtractRunnerError.unsafeOutputFile(path: destination.path)) {
            _ = try await runner.extractDetailed(plan: plan, resolved: resolved, mkvextractURL: mock) { _ in }
        }
        #expect(try Data(contentsOf: outside) == prior)
    }

    @Test("Quitting mid-extraction can remove the staging folder from the output directory")
    func quitRemovesStagingFolder() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("reinviska-quit-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let tool = dir.appendingPathComponent("mock-mkvextract")
        try "#!/bin/sh\nexec sleep 20\n".write(to: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        let out = dir.appendingPathComponent("out", isDirectory: true)
        let runner = MKVExtractRunner()
        let plan = ExtractionPlan(
            sourceURL: dir.appendingPathComponent("Movie.mkv"), outputDirectory: out,
            selectedTracks: [MKVTrack(id: 0, type: .audio, typeIndex: 1, codec: "AAC", codecID: "A_AAC", isSelected: true)],
            extractTimecodes: false, extractCues: false, extractChapters: false, extractTags: false,
            extractCuesheet: false, selectedAttachments: [],
            preferences: ExtractionPreferences(wrapRawStreamsInPlayableContainer: true)
        )
        let run = Task { try await runner.extract(plan: plan, mkvextractURL: tool) { _ in } }
        func contents() -> [String] { (try? fm.contentsOfDirectory(atPath: out.path)) ?? [] }
        for _ in 0..<200 where contents().isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(contents().contains { $0.hasPrefix(".reinviska-stage-") })

        runner.removeActiveStagingDirectories()
        #expect(contents().isEmpty)
        run.cancel()
        #expect(try await run.value == .cancelled)
    }

    // MARK: - v1.2.0 Wave 2B Runner & Batch Integration Tests

    /// Creates a deterministic mock `mkvextract` executable that inspects CLI arguments and writes
    /// fixture payloads for tracks, chapters, and attachments to the exact paths `MKVExtractRunner` passes.
    private static func writeMockMKVExtract(
        at scriptURL: URL,
        assPayload: String,
        chaptersXMLPayload: String,
        attachmentPayloads: [Int: String]
    ) throws {
        let fm = FileManager.default
        let fixturesDir = scriptURL.deletingLastPathComponent().appendingPathComponent("fixtures-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: fixturesDir, withIntermediateDirectories: true)

        let assFixture = fixturesDir.appendingPathComponent("track.ass")
        try assPayload.write(to: assFixture, atomically: true, encoding: .utf8)

        let chaptersFixture = fixturesDir.appendingPathComponent("chapters.xml")
        try chaptersXMLPayload.write(to: chaptersFixture, atomically: true, encoding: .utf8)

        var attCases = ""
        for (id, content) in attachmentPayloads.sorted(by: { $0.key < $1.key }) {
            let attFixture = fixturesDir.appendingPathComponent("att_\(id).bin")
            try Data(content.utf8).write(to: attFixture)
            attCases += """
                    \(id)) cp "\(attFixture.path)" "$dest" ;;
            """
            attCases += "\n"
        }

        let script = """
        #!/bin/sh
        set -e
        shift 2
        mode=""
        while [ "$#" -gt 0 ]; do
          arg="$1"
          shift
          case "$arg" in
            tracks|chapters|attachments|tags|cuesheet|timestamps_v2|cues)
              mode="$arg"
              continue
              ;;
            --raw|--simple)
              continue
              ;;
          esac
          case "$mode" in
            tracks)
              dest="${arg#*:}"
              cp "\(assFixture.path)" "$dest"
              ;;
            chapters)
              cp "\(chaptersFixture.path)" "$arg"
              ;;
            attachments)
              aid="${arg%%:*}"
              dest="${arg#*:}"
              case "$aid" in
        \(attCases)        *) printf 'FALLBACK_ATT' > "$dest" ;;
              esac
              ;;
          esac
        done
        echo '#GUI#progress 100%'
        exit 0
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
    }

    @Test("Converts staged chapters and ASS subtitles atomically with zero stray XML/ASS or staging files")
    func endToEndChapterAndSubtitleConversion() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-w2b-conv-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let assScript = """
        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: Default,MissingAnimeFont,48

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.20,0:00:03.50,Default,,0,0,0,,{\\fnMissingAnimeFont}Hello\\NWorld
        Dialogue: 0,0:00:04.00,0:00:05.00,Default,,0,0,0,,{\\p1}m 0 0 l 10 10{\\p0}
        """
        let chaptersXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Chapters>
          <EditionEntry>
            <ChapterAtom>
              <ChapterTimeStart>00:00:00.000000000</ChapterTimeStart>
              <ChapterDisplay><ChapterString>Opening</ChapterString></ChapterDisplay>
            </ChapterAtom>
            <ChapterAtom>
              <ChapterTimeStart>00:01:30.000000000</ChapterTimeStart>
              <ChapterDisplay><ChapterString>Part A = Main</ChapterString></ChapterDisplay>
            </ChapterAtom>
          </EditionEntry>
        </Chapters>
        """
        let mockExtract = workDir.appendingPathComponent("mock-mkvextract")
        try Self.writeMockMKVExtract(
            at: mockExtract,
            assPayload: assScript,
            chaptersXMLPayload: chaptersXML,
            attachmentPayloads: [:]
        )

        let assTrack = MKVTrack(
            id: 2,
            type: .subtitles,
            typeIndex: 1,
            codec: "SubStationAlpha",
            codecID: "S_TEXT/ASS",
            language: "eng",
            isSelected: true
        )
        let prefs = ExtractionPreferences(
            checkMissingASSFonts: true,
            chapterExportFormat: .ffmetadata,
            subtitleConversionFormat: .webVTT
        )
        let plan = ExtractionPlan(
            sourceURL: workDir.appendingPathComponent("Episode_01.mkv"),
            outputDirectory: outDir,
            selectedTracks: [assTrack],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: true,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: prefs
        )

        let stageSnapshotBefore = Set(
            (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path))?
                .filter { $0.hasPrefix("reinviska-stage-") } ?? []
        )

        let result = try await MKVExtractRunner().extractDetailed(
            plan: plan,
            mkvextractURL: mockExtract
        ) { _ in }

        let stageSnapshotAfter = Set(
            (try? fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path))?
                .filter { $0.hasPrefix("reinviska-stage-") } ?? []
        )
        #expect(stageSnapshotAfter.subtracting(stageSnapshotBefore).isEmpty)

        // ASS was converted away to WebVTT -> checkMissingASSFonts must NOT warn!
        #expect(result.outcome == .succeeded)
        #expect(result.missingFonts.isEmpty)
        #expect(result.convertedOutputsCount == 2)

        let vttURL = outDir.appendingPathComponent("Episode_01_track2.eng.vtt")
        let ffmetaURL = outDir.appendingPathComponent("Episode_01_chapters.ffmetadata")
        #expect(fm.fileExists(atPath: vttURL.path))
        #expect(fm.fileExists(atPath: ffmetaURL.path))
        // No stray unconverted .ass or .xml files left behind in outDir
        #expect(!fm.fileExists(atPath: outDir.appendingPathComponent("Episode_01_track2.eng.ass").path))
        #expect(!fm.fileExists(atPath: outDir.appendingPathComponent("Episode_01_chapters.xml").path))

        let vttText = try String(contentsOf: vttURL, encoding: .utf8)
        #expect(vttText.hasPrefix("WEBVTT\n\n"))
        #expect(vttText.contains("00:00:01.200 --> 00:00:03.500\nHello\nWorld"))
        #expect(!vttText.contains("m 0 0 l 10 10"))

        let ffmetaText = try String(contentsOf: ffmetaURL, encoding: .utf8)
        #expect(ffmetaText.hasPrefix(";FFMETADATA1\n"))
        #expect(ffmetaText.contains("START=0\nEND=90000000000\ntitle=Opening"))
        #expect(ffmetaText.contains("title=Part A \\= Main"))
    }

    @MainActor
    @Test("Batch font deduplication and ASS missing-font analysis work end-to-end across multiple files")
    func endToEndBatchFontDeduplicationAndMissingFontWarnings() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-w2b-batch-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let assScript = """
        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: Default,SharedFont,48
        Style: Sign,UnattachedSignFont,40

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Dialogue line
        Dialogue: 0,0:00:02.00,0:00:03.00,Sign,,0,0,0,,Sign text
        """
        let mockExtract = workDir.appendingPathComponent("mock-mkvextract")
        try Self.writeMockMKVExtract(
            at: mockExtract,
            assPayload: assScript,
            chaptersXMLPayload: "<Chapters/>",
            attachmentPayloads: [
                1: "SHARED_FONT_BYTES_IDENTICAL",
                2: "SHARED_FONT_BYTES_IDENTICAL",
                3: "DIFFERENT_FONT_BYTES_V2"
            ]
        )

        let assTrack = MKVTrack(
            id: 2,
            type: .subtitles,
            typeIndex: 1,
            codec: "SubStationAlpha",
            codecID: "S_TEXT/ASS",
            language: "eng",
            isSelected: true
        )
        let prefs = ExtractionPreferences(
            existingFileBehavior: .autoRename,
            createSubfolderPerFile: true,
            deduplicateBatchFonts: true,
            checkMissingASSFonts: true
        )

        let file1 = MKVFile(
            url: workDir.appendingPathComponent("Ep_01.mkv"),
            tracks: [assTrack],
            attachments: [
                MKVAttachment(id: 1, fileName: "SharedFont.ttf", contentType: "font/ttf", isSelected: true)
            ]
        )
        let file2 = MKVFile(
            url: workDir.appendingPathComponent("Ep_02.mkv"),
            tracks: [assTrack],
            attachments: [
                // Identical bytes under a different name -> must deduplicate AND satisfy SharedFont for Ep_02!
                MKVAttachment(id: 2, fileName: "SharedFont_Renamed.ttf", contentType: "font/ttf", isSelected: true),
                // Distinct bytes under same name as Ep_01 -> must auto-rename to SharedFont (1).ttf!
                MKVAttachment(id: 3, fileName: "SharedFont.ttf", contentType: "font/ttf", isSelected: true),
                // Unselected MKV metadata attachment satisfying UnattachedSignFont for Ep_02 only!
                MKVAttachment(id: 4, fileName: "UnattachedSignFont.otf", contentType: "font/otf", isSelected: false)
            ]
        )

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }

        let vm = AppViewModel(userDefaults: scratch.defaults)
        vm.preferences = prefs
        vm.outputDirectoryPath = outDir.path
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: workDir.appendingPathComponent("mock-mkvmerge"),
            mkvextractURL: mockExtract,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.files = [file1, file2]

        vm.beginExtraction()
        await vm.waitForActiveExtraction()

        let runState = vm.batchRunState
        let summary = vm.lastBatchPostProcessingSummary
        let missingMap = vm.missingFontsByFileName
        let logMessages = vm.logs.map(\.message)

        // Ep_01 is missing UnattachedSignFont -> completedWithWarnings(1); Ep_02 has it in MKV metadata -> 0 missing!
        #expect(runState == .completedWithWarnings(1))
        #expect(summary.deduplicatedFontsCount == 1)
        #expect(summary.missingFonts == ["UnattachedSignFont"])
        #expect(missingMap["Ep_01.mkv"] == ["UnattachedSignFont"])
        #expect(missingMap["Ep_02.mkv"] == nil)
        #expect(logMessages.contains { $0.contains("Missing ASS font(s)") && $0.contains("UnattachedSignFont") })
        #expect(logMessages.contains { $0.contains("Batch font deduplication skipped 1 duplicate font file(s).") })

        // Verify shared Fonts/ directory at <out>/Fonts/ (NOT per-file subfolder) has SharedFont.ttf + SharedFont (1).ttf,
        // and NOT SharedFont_Renamed.ttf!
        let sharedFontsDir = outDir.appendingPathComponent("Fonts", isDirectory: true)
        #expect(fm.fileExists(atPath: sharedFontsDir.appendingPathComponent("SharedFont.ttf").path))
        #expect(fm.fileExists(atPath: sharedFontsDir.appendingPathComponent("SharedFont (1).ttf").path))
        #expect(!fm.fileExists(atPath: sharedFontsDir.appendingPathComponent("SharedFont_Renamed.ttf").path))
        #expect(!fm.fileExists(atPath: outDir.appendingPathComponent("Ep_01/Fonts").path))
        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Ep_01/Ep_01_track2.eng.ass").path))
        #expect(fm.fileExists(atPath: outDir.appendingPathComponent("Ep_02/Ep_02_track2.eng.ass").path))
    }

    @Test("checkMissingASSFonts == false suppresses missing-font warnings for ASS outputs")
    func checkMissingASSFontsDisabledSuppressesWarnings() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-w2b-nofontwarn-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let assScript = """
        [V4+ Styles]
        Format: Name, Fontname, Fontsize
        Style: Default,TotallyMissingFont,48
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Hello
        """
        let mockExtract = workDir.appendingPathComponent("mock-mkvextract")
        try Self.writeMockMKVExtract(
            at: mockExtract,
            assPayload: assScript,
            chaptersXMLPayload: "<Chapters/>",
            attachmentPayloads: [:]
        )

        let plan = ExtractionPlan(
            sourceURL: workDir.appendingPathComponent("Ep.mkv"),
            outputDirectory: outDir,
            selectedTracks: [
                MKVTrack(id: 0, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS", language: "eng", isSelected: true)
            ],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: ExtractionPreferences(checkMissingASSFonts: false)
        )

        let result = try await MKVExtractRunner().extractDetailed(plan: plan, mkvextractURL: mockExtract) { _ in }
        #expect(result.outcome == .succeeded)
        #expect(result.missingFonts.isEmpty)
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

// MARK: - v1.1.0 Filename Engine & Copyable Command (pure, parallel-safe)

/// Pure `resolvePlan` / `shellEscapedCommand` tests: no processes, no shared state, so this suite
/// runs in parallel (unlike `MKVExtractRunnerTests`, which serializes its ProcessRunner tests).
@Suite("MKVExtractRunner v1.1.0 filename engine & copyable command")
struct ParallelMKVExtractRunnerTests {
    private static let outDir = URL(fileURLWithPath: "/Out", isDirectory: true)

    private static func subtitle(
        _ id: Int,
        language: String = "eng",
        name: String? = nil,
        forced: Bool = false
    ) -> MKVTrack {
        MKVTrack(
            id: id,
            type: .subtitles,
            typeIndex: id,
            codec: "SubRip/SRT",
            codecID: "S_TEXT/UTF8",
            trackName: name,
            language: language,
            isForced: forced,
            isSelected: true
        )
    }

    private static func plan(
        source: String = "/Videos/Episode_01.mkv",
        tracks: [MKVTrack],
        attachments: [MKVAttachment] = [],
        allMetadata: Bool = false,
        preferences: ExtractionPreferences
    ) -> ExtractionPlan {
        ExtractionPlan(
            sourceURL: URL(fileURLWithPath: source),
            outputDirectory: outDir,
            selectedTracks: tracks,
            extractTimecodes: allMetadata,
            extractCues: allMetadata,
            extractChapters: allMetadata,
            extractTags: allMetadata,
            extractCuesheet: allMetadata,
            selectedAttachments: attachments,
            preferences: preferences
        )
    }

    @Test("Wrapped paths participate in reservations, collision policy and timestamp staging",
          arguments: [ExistingFileBehavior.skip, .autoRename, .overwrite])
    func wrappedDestinations(_ behavior: ExistingFileBehavior) throws {
        let tracks = [
            MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "AVC", codecID: "V_MPEG4/ISO/AVC"),
            MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "ALAC", codecID: "A_ALAC"),
            MKVTrack(id: 2, type: .audio, typeIndex: 2, codec: "FLAC", codecID: "A_FLAC")
        ]
        var prefs = ExtractionPreferences(existingFileBehavior: behavior)
        let raw = MKVExtractRunner.resolvePlan(Self.plan(tracks: tracks, preferences: prefs), fileExists: { _ in false })
        #expect(!raw.needsStaging && !raw.arguments.contains("timestamps_v2"))
        #expect(raw.outputFiles.map(\.pathExtension) == ["h264", "caf", "flac"])
        prefs.wrapRawStreamsInPlayableContainer = true
        let plan = Self.plan(tracks: tracks, preferences: prefs)
        let commands = MKVExtractRunner.resolveBatchPlans([plan, plan]) { _ in false }
        let first = commands[0]
        #expect(first.outputFiles.map(\.pathExtension) == ["mp4", "m4a", "flac"])
        #expect(first.streamWraps.map(\.rawURL.pathExtension) == ["h264", "caf"])
        #expect(first.needsStaging)
        #expect(commands[1].collisionCount == 3)
        #expect(Set(commands[1].outputFiles).isDisjoint(with: first.outputFiles))
        let video = try #require(first.streamWraps.first)
        let times = try #require(video.timestampsURL)
        #expect(first.arguments.suffix(2) == ["timestamps_v2", "0:\(times.path)"])
        #expect(video.timestampsDestination == nil)
        #expect(times.deletingLastPathComponent() == video.rawURL.deletingLastPathComponent())
        let collision = MKVExtractRunner.resolvePlan(plan) { ["mp4", "m4a"].contains($0.pathExtension)
            && !$0.lastPathComponent.contains("(1)") }
        #expect(collision.collisionCount == 2)
        switch behavior {
        case .skip:
            #expect(!collision.needsStaging && !collision.arguments.contains("timestamps_v2"))
            #expect(collision.skippedFiles == Array(first.outputFiles.prefix(2)))
        case .autoRename:
            #expect(collision.streamWraps.allSatisfy { $0.destinationURL.lastPathComponent.contains("(1)") })
        case .overwrite:
            #expect(collision.outputFiles == first.outputFiles)
        }
        let requested = Self.plan(tracks: tracks, allMetadata: true, preferences: prefs)
        let both = MKVExtractRunner.resolvePlan(requested) { $0.lastPathComponent.hasSuffix("_timestamps.txt") }
        let index = try #require(both.arguments.firstIndex(of: "timestamps_v2"))
        let specs = both.arguments.dropFirst(index + 1).prefix(while: { $0 != "cues" })
        #expect(specs.filter { $0.hasPrefix("0:") }.count == 1)
        #expect((both.streamWraps.first?.timestampsDestination == nil) == (behavior == .skip))
    }

    // MARK: Per-file subfolder

    struct SubfolderCase: Sendable, CustomTestStringConvertible {
        let subfolder: Bool
        let fonts: Bool
        let fileDir: String
        let fontDir: String
        let requiredDirectories: [String]
        var testDescription: String { "subfolder=\(subfolder) fonts=\(fonts)" }
    }

    @Test(
        "Routes every output into <outputDir>/<baseName>/ (and its Fonts/) only when enabled",
        arguments: [
            SubfolderCase(subfolder: true, fonts: true, fileDir: "/Out/Episode_01", fontDir: "/Out/Episode_01/Fonts",
                          requiredDirectories: ["/Out/Episode_01", "/Out/Episode_01/Fonts"]),
            SubfolderCase(subfolder: true, fonts: false, fileDir: "/Out/Episode_01", fontDir: "/Out/Episode_01",
                          requiredDirectories: ["/Out/Episode_01"]),
            SubfolderCase(subfolder: false, fonts: true, fileDir: "/Out", fontDir: "/Out/Fonts",
                          requiredDirectories: ["/Out", "/Out/Fonts"]),
            SubfolderCase(subfolder: false, fonts: false, fileDir: "/Out", fontDir: "/Out",
                          requiredDirectories: ["/Out"])
        ]
    )
    func perFileSubfolderRouting(testCase: SubfolderCase) {
        let prefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: testCase.fonts,
            createSubfolderPerFile: testCase.subfolder
        )
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(
                tracks: [Self.subtitle(3)],
                attachments: [MKVAttachment(id: 1, fileName: "Roboto.ttf", isSelected: true)],
                allMetadata: true,
                preferences: prefs
            ),
            fileExists: { _ in false }
        )

        let dir = testCase.fileDir
        #expect(resolved.arguments == [
            "/Videos/Episode_01.mkv",
            "--gui-mode",
            "tracks", "3:\(dir)/Episode_01_track3.eng.srt",
            "timestamps_v2", "3:\(dir)/Episode_01_track3_timestamps.txt",
            "cues", "3:\(dir)/Episode_01_track3_cues.cue",
            "chapters", "\(dir)/Episode_01_chapters.xml",
            "tags", "\(dir)/Episode_01_tags.xml",
            "cuesheet", "\(dir)/Episode_01_cuesheet.cue",
            "attachments", "1:\(testCase.fontDir)/Roboto.ttf"
        ])
        #expect(resolved.requiresFontsSubfolder == testCase.fonts)
        #expect(resolved.requiredDirectories.map(\.path) == testCase.requiredDirectories)
    }

    @Test(
        "Crafted source and attachment names never escape the per-file subfolder",
        arguments: [
            ("/Videos/.zshrc.mkv", "_zshrc"),
            ("/Videos/.\u{034F}zshrc.mkv", "_\u{034F}zshrc"),
            ("/Videos/..hidden.mkv", "_hidden"),
            ("/Videos/Show: S01\u{034F}:E01.mkv", "Show_ S01\u{034F}_E01"),
            ("/Videos/..\u{0301}:..:escape.mkv", "_\u{0301}_.._escape"),
            ("/Videos/a\\..\\b.mkv", "a_.._b"),
            ("/Videos/[字幕] 進撃の巨人 (2026).mkv", "[字幕] 進撃の巨人 (2026)")
        ]
    )
    func subfolderContainment(source: String, expectedFolder: String) throws {
        let prefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: true,
            createSubfolderPerFile: true,
            filenameStyle: .mediaServer
        )
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(
                source: source,
                tracks: [Self.subtitle(3, name: "../../.ssh/x", forced: true)],
                attachments: [MKVAttachment(id: 1, fileName: "../../.zshrc", isSelected: true)],
                allMetadata: true,
                preferences: prefs
            ),
            fileExists: { _ in false }
        )

        try #require(resolved.hasWork)
        let fileDir = "/Out/\(expectedFolder)"
        #expect(resolved.outputFiles.count == 7)
        for output in resolved.outputFiles {
            let parent = output.deletingLastPathComponent().path
            #expect(parent == fileDir || parent == "\(fileDir)/Fonts", "\(output.path) escaped \(fileDir)")
            #expect(output.lastPathComponent.unicodeScalars.first != ".")
            #expect(!output.pathComponents.contains(".."))
        }
        #expect(resolved.arguments.contains("1:\(fileDir)/Fonts/__.._.zshrc"))
        #expect(!resolved.arguments.contains { $0.contains("/../") })
    }

    @Test(
        "extract() creates the per-file subfolder level by level and refuses a planted symlink",
        arguments: [false, true]
    )
    func extractDirectoryContainment(plantSymlink: Bool) async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-subfolder-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        let decoyDir = workDir.appendingPathComponent("elsewhere", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: decoyDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        if plantSymlink {
            try fm.createSymbolicLink(at: outDir.appendingPathComponent("Episode_01"), withDestinationURL: decoyDir)
        }

        let plan = ExtractionPlan(
            sourceURL: workDir.appendingPathComponent("Episode_01.mkv"),
            outputDirectory: outDir,
            selectedTracks: [],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [MKVAttachment(id: 1, fileName: "Roboto.ttf", isSelected: true)],
            preferences: ExtractionPreferences(extractAttachmentsToFontsFolder: true, createSubfolderPerFile: true)
        )

        // A missing executable fails at launch, after directory setup and before any process exists.
        let missingTool = workDir.appendingPathComponent("missing-mkvextract")
        let error = await #expect(throws: (any Error).self) {
            _ = try await MKVExtractRunner().extract(plan: plan, mkvextractURL: missingTool) { _ in }
        }

        let escape = error as? MKVExtractRunnerError
        let fontsCreatedInDecoy = fm.fileExists(atPath: decoyDir.appendingPathComponent("Fonts").path)
        if plantSymlink {
            #expect(escape == .outputDirectoryEscapesContainment(path: outDir.appendingPathComponent("Episode_01").standardizedFileURL.path))
            #expect(!fontsCreatedInDecoy)
        } else {
            #expect(escape == nil)
            var isDirectory: ObjCBool = false
            let fontsPath = outDir.appendingPathComponent("Episode_01/Fonts").path
            #expect(fm.fileExists(atPath: fontsPath, isDirectory: &isDirectory) && isDirectory.boolValue)
        }
    }

    @Test("Rejects links at Fonts and at the output file before launching extraction",
          arguments: ["Fonts", "existing", "dangling", "hard"])
    func linkedOutput(_ kind: String) async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = work.appendingPathComponent("out", isDirectory: true)
        let folder = root.appendingPathComponent("Episode", isDirectory: true)
        let fonts = folder.appendingPathComponent("Fonts", isDirectory: true)
        let file = fonts.appendingPathComponent("Font.ttf")
        let outside = work.appendingPathComponent("outside")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        if kind == "Fonts" {
            try fm.createDirectory(at: outside, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: fonts, withDestinationURL: outside)
        } else {
            try fm.createDirectory(at: fonts, withIntermediateDirectories: false)
            if kind != "dangling" { try Data("original".utf8).write(to: outside) }
            if kind == "hard" {
                try fm.linkItem(at: outside, to: file)
            } else {
                try fm.createSymbolicLink(at: file, withDestinationURL: outside)
            }
        }
        let plan = ExtractionPlan(
            sourceURL: work.appendingPathComponent("Episode.mkv"), outputDirectory: root,
            selectedTracks: [], extractTimecodes: false, extractCues: false, extractChapters: false,
            extractTags: false, extractCuesheet: false,
            selectedAttachments: [MKVAttachment(id: 1, fileName: "Font.ttf", isSelected: true)],
            preferences: ExtractionPreferences(existingFileBehavior: kind == "dangling" ? .autoRename : .overwrite,
                                               createSubfolderPerFile: true)
        )
        let expected: MKVExtractRunnerError = kind == "Fonts"
            ? .outputDirectoryEscapesContainment(path: fonts.standardizedFileURL.path)
            : .unsafeOutputFile(path: file.standardizedFileURL.path)
        await #expect(throws: expected) {
            _ = try await MKVExtractRunner().extract(plan: plan, mkvextractURL: work.appendingPathComponent("missing")) { _ in }
        }
    }

    @Test("Track and attachment destinations cannot collide within a plan", arguments: ExistingFileBehavior.allCases)
    func mixedOutputCollisions(behavior: ExistingFileBehavior) {
        let prefs = ExtractionPreferences(extractAttachmentsToFontsFolder: false,
                                          existingFileBehavior: behavior, filenameStyle: .mediaServer)
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [Self.subtitle(3)], attachments: [
                MKVAttachment(id: 1, fileName: "Episode_01.eng.srt", isSelected: true),
                MKVAttachment(id: 2, fileName: "episode_01.eng.SRT", isSelected: true)
            ], preferences: prefs), fileExists: { _ in false }
        )
        let names = resolved.outputFiles.map { $0.lastPathComponent.lowercased() }
        #expect(names.count == (behavior == .skip ? 1 : 3))
        #expect(Set(names).count == names.count)
        #expect(resolved.skippedFiles.count == (behavior == .skip ? 2 : 0))
    }

    // MARK: Media-server duplicate disambiguation

    @Test(
        ".mediaServer disambiguates in-file duplicates deterministically under every collision policy",
        arguments: ExistingFileBehavior.allCases
    )
    func mediaServerDuplicateDisambiguation(behavior: ExistingFileBehavior) {
        let opus = MKVTrack(
            id: 2, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS",
            language: "eng", isSelected: true
        )
        let tracks = [
            opus,
            Self.subtitle(3),
            Self.subtitle(4),
            Self.subtitle(5, forced: true),
            Self.subtitle(6, language: "jpn"),
            Self.subtitle(7)
        ]
        let prefs = ExtractionPreferences(existingFileBehavior: behavior, filenameStyle: .mediaServer)
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: tracks, preferences: prefs),
            fileExists: { _ in false }
        )

        #expect(resolved.arguments == [
            "/Videos/Episode_01.mkv",
            "--gui-mode",
            "tracks",
            "2:/Out/Episode_01.eng.opus",
            "3:/Out/Episode_01.eng.srt",
            "4:/Out/Episode_01_track4.eng.srt",
            "5:/Out/Episode_01.eng.forced.srt",
            "6:/Out/Episode_01.jpn.srt",
            "7:/Out/Episode_01_track7.eng.srt"
        ])
        #expect(resolved.skippedFiles.isEmpty)
        #expect(Set(resolved.outputFiles.map { $0.path.lowercased() }).count == tracks.count)
    }

    @Test(
        "Disambiguation is case-insensitive and survives track names that mimic the disambiguator",
        arguments: [
            (
                [subtitle(3, name: "Straße"), subtitle(4, name: "STRASSE")],
                ["3:/Out/Episode_01_Straße.eng.srt", "4:/Out/Episode_01_STRASSE_track4.eng.srt"]
            ),
            (
                [subtitle(3, name: "Signs"), subtitle(4, name: "SIGNS")],
                ["3:/Out/Episode_01_Signs.eng.srt", "4:/Out/Episode_01_SIGNS_track4.eng.srt"]
            ),
            (
                [subtitle(3, name: "track4"), subtitle(5), subtitle(4)],
                [
                    "3:/Out/Episode_01_track4.eng.srt",
                    "5:/Out/Episode_01.eng.srt",
                    "4:/Out/Episode_01_track4_2.eng.srt"
                ]
            )
        ]
    )
    func disambiguationEdgeCases(tracks: [MKVTrack], expectedSpecs: [String]) {
        let prefs = ExtractionPreferences(includeTrackNameInFilenames: true, filenameStyle: .mediaServer)
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: tracks, preferences: prefs),
            fileExists: { _ in false }
        )
        #expect(Array(resolved.arguments.dropFirst(3)) == expectedSpecs)
    }

    @Test(".inviskaClassic keeps v1.0.0 names for the same duplicate tracks")
    func classicStyleUnchanged() {
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [Self.subtitle(3), Self.subtitle(4)], preferences: ExtractionPreferences()),
            fileExists: { _ in false }
        )
        #expect(Array(resolved.arguments.dropFirst(3)) == [
            "3:/Out/Episode_01_track3.eng.srt",
            "4:/Out/Episode_01_track4.eng.srt"
        ])
    }

    // MARK: Copyable command

    @Test(
        "shellEscapedCommand single-quotes every token a shell would interpret",
        arguments: [
            ("/Videos/Episode_01.mkv", "/Videos/Episode_01.mkv"),
            ("--gui-mode", "--gui-mode"),
            ("3:/Out/Episode_01_track3.eng.forced.srt", "3:/Out/Episode_01_track3.eng.forced.srt"),
            ("/Out/My Movie.mkv", "'/Out/My Movie.mkv'"),
            ("/Out/Director's Cut.mkv", "'/Out/Director'\\''s Cut.mkv'"),
            ("a'\u{034F}b", "'a'\\''\u{034F}b'"),
            ("'", "''\\'''"),
            ("/Out/The \"Best\" Cut.mkv", "'/Out/The \"Best\" Cut.mkv'"),
            ("/Out/$(whoami).mkv", "'/Out/$(whoami).mkv'"),
            ("/Out/`id`.mkv", "'/Out/`id`.mkv'"),
            ("/Out/a; rm -rf ~.mkv", "'/Out/a; rm -rf ~.mkv'"),
            ("/Out/[SubGroup] *?.mkv", "'/Out/[SubGroup] *?.mkv'"),
            ("/Out/進撃の巨人 Café.mkv", "'/Out/進撃の巨人 Café.mkv'"),
            ("=ls", "'=ls'"),
            ("line1\nline2", "'line1\nline2'"),
            ("", "''")
        ]
    )
    func shellEscaping(argument: String, expected: String) {
        #expect(
            MKVExtractRunner.shellEscapedCommand(executablePath: "/opt/homebrew/bin/mkvextract", arguments: [argument])
                == "/opt/homebrew/bin/mkvextract \(expected)"
        )
    }

    @Test("shellEscapedCommand quotes the executable path and joins a full resolved command")
    func shellEscapedFullCommand() throws {
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(
                source: "/Videos/Director's Cut $(id).mkv",
                tracks: [Self.subtitle(3, forced: true)],
                preferences: ExtractionPreferences()
            ),
            fileExists: { _ in false }
        )
        try #require(resolved.hasWork)
        let command = MKVExtractRunner.shellEscapedCommand(
            executablePath: "/Applications/MKV Tools/mkvextract",
            arguments: resolved.arguments
        )
        #expect(command == """
        '/Applications/MKV Tools/mkvextract' '/Videos/Director'\\''s Cut $(id).mkv' --gui-mode tracks \
        '3:/Out/Director'\\''s Cut $(id)_track3.eng.forced.srt'
        """)
    }

    // MARK: v1.2.0 Wave 1 — Unknown --raw, VobSub companion atomicity, link guard & edge cases

    private static func vobsub(
        _ id: Int,
        language: String = "eng",
        name: String? = nil,
        forced: Bool = false
    ) -> MKVTrack {
        MKVTrack(
            id: id,
            type: .subtitles,
            typeIndex: id,
            codec: "VobSub",
            codecID: "S_VOBSUB",
            trackName: name,
            language: language,
            isForced: forced,
            isSelected: true
        )
    }

    private static func unknownTrack(_ id: Int, codecID: String = "X_CUSTOM/UNKNOWN") -> MKVTrack {
        MKVTrack(
            id: id,
            type: .other,
            typeIndex: 1,
            codec: "Custom",
            codecID: codecID,
            isSelected: true
        )
    }

    @Test("Emits per-track --raw only for unknown .bin tracks without affecting known tracks")
    func unknownRawModeCommandGeneration() {
        let wvc1Hex = "2800000080070000380400000100180057564331" + String(repeating: "00", count: 20)
        let divxHex = "2800000080070000380400000100180044495658" + String(repeating: "00", count: 20)

        let tracks = [
            MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "VFW VC-1", codecID: "V_MS/VFW/FOURCC", codecPrivateData: wvc1Hex, isSelected: true),
            Self.unknownTrack(1, codecID: "X_PROPRIETARY/FOO"),
            Self.subtitle(2, language: "eng"),
            Self.unknownTrack(3, codecID: ""),
            MKVTrack(id: 4, type: .video, typeIndex: 2, codec: "VFW DivX", codecID: "V_MS/VFW/FOURCC", codecPrivateData: divxHex, isSelected: true)
        ]

        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: tracks, preferences: ExtractionPreferences()),
            fileExists: { _ in false }
        )

        #expect(resolved.arguments == [
            "/Videos/Episode_01.mkv",
            "--gui-mode",
            "tracks",
            "0:/Out/Episode_01_track0.vc1",
            "--raw",
            "1:/Out/Episode_01_track1.bin",
            "2:/Out/Episode_01_track2.eng.srt",
            "--raw",
            "3:/Out/Episode_01_track3.bin",
            "4:/Out/Episode_01_track4.avi"
        ])
    }

    @Test("VobSub Skip policy skips the track when either .sub or .idx already exists")
    func vobsubSkipAtomicCollision() {
        let prefs = ExtractionPreferences(existingFileBehavior: .skip)
        let plan = Self.plan(tracks: [Self.vobsub(3)], preferences: prefs)

        // Only .idx exists on disk -> must skip cleanly (never overwrite existing .idx)
        let idxOnlyExisting: Set<String> = ["/Out/Episode_01_track3.eng.idx"]
        let skipOnIdx = MKVExtractRunner.resolvePlan(plan) { idxOnlyExisting.contains($0.path) }
        #expect(skipOnIdx.hasWork == false)
        #expect(skipOnIdx.arguments.isEmpty)
        #expect(skipOnIdx.outputFiles.isEmpty)
        #expect(skipOnIdx.companionOutputFiles.isEmpty)
        #expect(skipOnIdx.skippedFiles.map(\.path) == ["/Out/Episode_01_track3.eng.sub"])

        // Only .sub exists on disk -> must skip cleanly
        let subOnlyExisting: Set<String> = ["/Out/Episode_01_track3.eng.sub"]
        let skipOnSub = MKVExtractRunner.resolvePlan(plan) { subOnlyExisting.contains($0.path) }
        #expect(skipOnSub.hasWork == false)
        #expect(skipOnSub.skippedFiles.map(\.path) == ["/Out/Episode_01_track3.eng.sub"])

        // Neither exists -> emits .sub primary and tracks .idx companion
        let neitherExists = MKVExtractRunner.resolvePlan(plan) { _ in false }
        #expect(neitherExists.hasWork == true)
        #expect(neitherExists.outputFiles.map(\.path) == ["/Out/Episode_01_track3.eng.sub"])
        #expect(neitherExists.companionOutputFiles.map(\.path) == ["/Out/Episode_01_track3.eng.idx"])
        #expect(neitherExists.allOutputFiles.map(\.path) == [
            "/Out/Episode_01_track3.eng.sub",
            "/Out/Episode_01_track3.eng.idx"
        ])
    }

    @Test("VobSub Auto-rename advances past leftover .idx/.sub files and reserves both paths")
    func vobsubAutoRenameAtomicCollision() {
        let prefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: false,
            existingFileBehavior: .autoRename,
            filenameStyle: .mediaServer
        )
        // Base has leftover .idx, (1) has .sub, (2) has leftover .idx -> must advance to (3) for BOTH .sub and .idx
        let existing: Set<String> = [
            "/Out/Episode_01.eng.idx",
            "/Out/Episode_01.eng (1).sub",
            "/Out/Episode_01.eng (2).idx"
        ]
        // Include an attachment whose name matches the newly chosen companion (case-insensitively)
        let collidingAttachment = MKVAttachment(id: 9, fileName: "EPISODE_01.ENG (3).IDX", isSelected: true)
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [Self.vobsub(3)], attachments: [collidingAttachment], preferences: prefs),
            fileExists: { existing.contains($0.path) }
        )

        #expect(resolved.hasWork == true)
        #expect(resolved.arguments.contains("3:/Out/Episode_01.eng (3).sub"))
        #expect(resolved.companionOutputFiles.map(\.path) == ["/Out/Episode_01.eng (3).idx"])
        // Attachment must not collide with the reserved VobSub companion .idx
        #expect(resolved.arguments.contains("9:/Out/EPISODE_01.ENG (3) (1).IDX"))
    }

    @Test("VobSub Overwrite allows regular-file overwrites while preventing intra-batch companion collisions")
    func vobsubOverwriteAndIntraBatchReservation() {
        let prefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: false,
            existingFileBehavior: .overwrite,
            filenameStyle: .mediaServer
        )
        let existing: Set<String> = [
            "/Out/Episode_01.eng.sub",
            "/Out/Episode_01.eng.idx"
        ]
        let attachment = MKVAttachment(id: 5, fileName: "episode_01.eng.IDX", isSelected: true)
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [Self.vobsub(3), Self.vobsub(4)], attachments: [attachment], preferences: prefs),
            fileExists: { existing.contains($0.path) }
        )

        // Track 3 keeps plain name (overwriting disk), track 4 disambiguates, attachment dodges reserved .idx
        #expect(resolved.arguments.contains("3:/Out/Episode_01.eng.sub"))
        #expect(resolved.arguments.contains("4:/Out/Episode_01_track4.eng.sub"))
        #expect(resolved.companionOutputFiles.map(\.path) == [
            "/Out/Episode_01.eng.idx",
            "/Out/Episode_01_track4.eng.idx"
        ])
        #expect(resolved.arguments.contains("5:/Out/episode_01.eng (1).IDX"))
    }

    @Test("Filesystem VobSub tests verify Skip and Auto-rename against real leftover .idx files")
    func vobsubFilesystemCollisionPolicies() throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-vobsub-fs-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let leftoverIdx = outDir.appendingPathComponent("Episode_01_track3.eng.idx")
        try Data("existing idx".utf8).write(to: leftoverIdx)

        let source = workDir.appendingPathComponent("Episode_01.mkv")
        let skipPlan = ExtractionPlan(
            sourceURL: source,
            outputDirectory: outDir,
            selectedTracks: [Self.vobsub(3)],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: ExtractionPreferences(existingFileBehavior: .skip)
        )
        let skipped = MKVExtractRunner.resolvePlan(skipPlan)
        #expect(skipped.hasWork == false)
        #expect(skipped.skippedFiles.map(\.lastPathComponent) == ["Episode_01_track3.eng.sub"])

        let renamePlan = ExtractionPlan(
            sourceURL: source,
            outputDirectory: outDir,
            selectedTracks: [Self.vobsub(3)],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: ExtractionPreferences(existingFileBehavior: .autoRename)
        )
        let renamed = MKVExtractRunner.resolvePlan(renamePlan)
        #expect(renamed.hasWork == true)
        #expect(renamed.outputFiles.map(\.lastPathComponent) == ["Episode_01_track3.eng (1).sub"])
        #expect(renamed.companionOutputFiles.map(\.lastPathComponent) == ["Episode_01_track3.eng (1).idx"])
    }

    @Test(
        "Pre-launch link guard rejects unsafe companion .idx files before launching mkvextract",
        arguments: ["symlink", "dangling", "hard", "directory"]
    )
    func vobsubCompanionLinkGuard(_ kind: String) async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("reinviska-vobsub-link-\(UUID().uuidString)", isDirectory: true)
        let outDir = work.appendingPathComponent("out", isDirectory: true)
        let outside = work.appendingPathComponent("outside.txt")
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let idxURL = outDir.appendingPathComponent("Episode_01_track3.eng.idx")
        switch kind {
        case "symlink":
            try Data("secret".utf8).write(to: outside)
            try fm.createSymbolicLink(at: idxURL, withDestinationURL: outside)
        case "dangling":
            try fm.createSymbolicLink(at: idxURL, withDestinationURL: outside)
        case "hard":
            try Data("secret".utf8).write(to: outside)
            try fm.linkItem(at: outside, to: idxURL)
        case "directory":
            try fm.createDirectory(at: idxURL, withIntermediateDirectories: false)
        default:
            Issue.record("Unexpected test kind: \(kind)")
        }

        let plan = ExtractionPlan(
            sourceURL: work.appendingPathComponent("Episode_01.mkv"),
            outputDirectory: outDir,
            selectedTracks: [Self.vobsub(3)],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            // A dangling symlink passes fileExists == false even under .autoRename; others test .overwrite.
            preferences: ExtractionPreferences(existingFileBehavior: kind == "dangling" ? .autoRename : .overwrite)
        )

        let expected = MKVExtractRunnerError.unsafeOutputFile(path: idxURL.standardizedFileURL.path)
        await #expect(throws: expected) {
            _ = try await MKVExtractRunner().extract(
                plan: plan,
                mkvextractURL: work.appendingPathComponent("missing-mkvextract")
            ) { _ in }
        }
    }

    @Test("Allows overwriting regular VobSub .sub and .idx files without false unsafeOutputFile error")
    func vobsubOverwriteRegularFilesAllowed() async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("reinviska-vobsub-reg-\(UUID().uuidString)", isDirectory: true)
        let outDir = work.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        try Data("old sub".utf8).write(to: outDir.appendingPathComponent("Episode_01_track3.eng.sub"))
        try Data("old idx".utf8).write(to: outDir.appendingPathComponent("Episode_01_track3.eng.idx"))

        let plan = ExtractionPlan(
            sourceURL: work.appendingPathComponent("Episode_01.mkv"),
            outputDirectory: outDir,
            selectedTracks: [Self.vobsub(3)],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: false,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: ExtractionPreferences(existingFileBehavior: .overwrite)
        )

        // Missing executable fails at process launch, proving the pre-launch link guard passed cleanly.
        let error = await #expect(throws: (any Error).self) {
            _ = try await MKVExtractRunner().extract(
                plan: plan,
                mkvextractURL: work.appendingPathComponent("missing-mkvextract")
            ) { _ in }
        }
        #expect((error as? MKVExtractRunnerError) == nil)
    }

    struct EdgeCasePlanSpec: Sendable, CustomTestStringConvertible {
        let label: String
        let sourceName: String
        let trackNames: [String]
        let attachmentNames: [String]
        let subfolder: Bool
        var testDescription: String { label }
    }

    @Test(
        "Property invariants: resolvePlan keeps all outputs contained, unique on APFS, and free of control/RLO scalars",
        arguments: [
            EdgeCasePlanSpec(
                label: "NFC vs NFD canonically equivalent track names",
                sourceName: "Café.mkv",
                trackNames: ["Café", "Cafe\u{0301}", "CAFE\u{0301}"],
                attachmentNames: ["Café.eng.srt", "Cafe\u{0301}.eng.srt"],
                subfolder: false
            ),
            EdgeCasePlanSpec(
                label: "APFS Unicode case folding (ß/SS and umlauts)",
                sourceName: "Straße.mkv",
                trackNames: ["Straße", "STRASSE", "Übung", "übung"],
                attachmentNames: ["Straße_Straße.eng.srt", "STRASSE_STRASSE.eng.SRT"],
                subfolder: true
            ),
            EdgeCasePlanSpec(
                label: "RTL override U+202E and bidi format controls",
                sourceName: "Movie\u{202E}gpj.mkv",
                trackNames: ["Signs\u{202E}exe", "\u{2066}Track\u{2069}"],
                attachmentNames: ["font\u{202E}txt.ttf", "\u{202E}.zshrc"],
                subfolder: true
            ),
            EdgeCasePlanSpec(
                label: "Combining marks and traversal segments",
                sourceName: "..\u{034F}/escape.mkv",
                trackNames: ["../\u{034F}a", "../\u{0301}b", ".\u{FE0F}hidden"],
                attachmentNames: ["../../.ssh/authorized_keys", ".\u{034F}zshrc"],
                subfolder: true
            ),
            EdgeCasePlanSpec(
                label: "Control characters and separators",
                sourceName: "Ep\u{0000}01\u{0007}\n:part\\1.mkv",
                trackNames: ["A\0B", "C\r\nD", "E:F/G\\H"],
                attachmentNames: ["font\0name.ttf", "..\r\n.."],
                subfolder: false
            )
        ]
    )
    func resolvePlanPropertyInvariants(spec: EdgeCasePlanSpec) {
        let tracks = spec.trackNames.enumerated().map { idx, name in
            Self.subtitle(idx + 1, language: "eng", name: name)
        }
        let attachments = spec.attachmentNames.enumerated().map { idx, name in
            MKVAttachment(id: idx + 1, fileName: name, isSelected: true)
        }
        let prefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: false,
            existingFileBehavior: .autoRename,
            includeTrackNameInFilenames: true,
            createSubfolderPerFile: spec.subfolder,
            filenameStyle: .mediaServer
        )
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(
                source: "/Videos/\(spec.sourceName)",
                tracks: tracks,
                attachments: attachments,
                preferences: prefs
            ),
            fileExists: { _ in false }
        )

        #expect(resolved.allOutputFiles.count == tracks.count + attachments.count)

        let expectedParent = FilenameFormatter.perFileOutputDirectory(
            outputDirectory: Self.outDir,
            baseName: URL(fileURLWithPath: "/Videos/\(spec.sourceName)").deletingPathExtension().lastPathComponent,
            preferences: prefs
        ).path

        var foldedKeys: Set<String> = []
        for output in resolved.allOutputFiles {
            #expect(output.deletingLastPathComponent().path == expectedParent)
            let name = output.lastPathComponent
            #expect(!name.isEmpty)
            #expect(!FilenameFormatter.hasLeadingDot(name))
            #expect(!name.unicodeScalars.contains("/"))
            #expect(!name.unicodeScalars.contains("\\"))
            #expect(!name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }))
            #expect(!name.unicodeScalars.contains(UnicodeScalar(0x202E)!))
            let key = output.path.folding(options: .caseInsensitive, locale: nil)
            #expect(foldedKeys.insert(key).inserted, "Duplicate APFS case-folded/canonical path: \(output.path)")
        }
    }

    // MARK: v1.2.0 Wave 2B — Plan Resolution for Conversions & Deduplicated Fonts

    @Test(
        "resolvePlan uses target chapter export extension, omits --simple, and records chapterConversion",
        arguments: [
            (ChapterExportFormat.ffmetadata, "/Out/Episode_01_chapters.ffmetadata"),
            (.youtubeTimestamps, "/Out/Episode_01_chapters.txt"),
            (.podcastJSON, "/Out/Episode_01_chapters.json"),
            (.cue, "/Out/Episode_01_chapters.cue")
        ]
    )
    func resolvePlanChapterConversions(exportFormat: ChapterExportFormat, expectedPath: String) {
        let prefs = ExtractionPreferences(
            chapterFormat: .ogmSimple,
            chapterExportFormat: exportFormat
        )
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [], allMetadata: false, preferences: prefs),
            fileExists: { _ in false }
        )
        #expect(!resolved.hasWork)

        let chapPlan = ExtractionPlan(
            sourceURL: URL(fileURLWithPath: "/Videos/Episode_01.mkv"),
            outputDirectory: Self.outDir,
            selectedTracks: [],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: true,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: prefs
        )
        let chapResolved = MKVExtractRunner.resolvePlan(chapPlan, fileExists: { _ in false })
        #expect(chapResolved.hasWork)
        #expect(chapResolved.needsStaging)
        #expect(!chapResolved.arguments.contains("--simple"))
        #expect(chapResolved.outputFiles.map(\.path) == [expectedPath])
        #expect(chapResolved.chapterConversion?.targetFormat == exportFormat)
        #expect(chapResolved.chapterConversion?.destinationURL.path == expectedPath)
        #expect(chapResolved.arguments[chapResolved.chapterConversion!.argumentIndex] == expectedPath)
    }

    @Test("resolvePlan resolves converted subtitle extensions, disambiguates post-conversion collisions, and skips bitmaps")
    func resolvePlanSubtitleConversionsAndDisambiguation() {
        let assTrack = MKVTrack(
            id: 3,
            type: .subtitles,
            typeIndex: 1,
            codec: "SubStationAlpha",
            codecID: "S_TEXT/ASS",
            language: "eng",
            isSelected: true
        )
        let srtTrack = Self.subtitle(2, language: "eng")
        let pgsTrack = MKVTrack(
            id: 4,
            type: .subtitles,
            typeIndex: 2,
            codec: "HDMV PGS",
            codecID: "S_HDMV/PGS",
            language: "eng",
            isSelected: true
        )

        let prefs = ExtractionPreferences(
            filenameStyle: .mediaServer,
            subtitleConversionFormat: .srt
        )
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [srtTrack, assTrack, pgsTrack], preferences: prefs),
            fileExists: { _ in false }
        )

        #expect(resolved.outputFiles.map(\.lastPathComponent) == [
            "Episode_01.eng.srt",
            "Episode_01_track3.eng.srt",
            "Episode_01.eng.sup"
        ])
        #expect(resolved.subtitleConversions.count == 1)
        #expect(resolved.subtitleConversions[0].trackID == 3)
        #expect(resolved.subtitleConversions[0].sourceExtension == "ass")
        #expect(resolved.subtitleConversions[0].targetFormat == .srt)
        #expect(resolved.subtitleConversions[0].destinationURL.lastPathComponent == "Episode_01_track3.eng.srt")
        // Converted ASS must NOT appear in assSubtitleOutputs
        #expect(resolved.assSubtitleOutputs.isEmpty)
    }

    @Test("resolvePlan routes deduplicated font attachments to shared <rootOut>/Fonts/ even with createSubfolderPerFile")
    func resolvePlanBatchFontDeduplicationRouting() {
        let font = MKVAttachment(id: 1, fileName: "NotoSans.ttf", contentType: "font/ttf", isSelected: true)
        let cover = MKVAttachment(id: 2, fileName: "cover.jpg", contentType: "image/jpeg", isSelected: true)
        let prefs = ExtractionPreferences(
            extractAttachmentsToFontsFolder: false,
            createSubfolderPerFile: true,
            deduplicateBatchFonts: true
        )
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [Self.subtitle(3)], attachments: [font, cover], preferences: prefs),
            fileExists: { _ in false }
        )

        #expect(resolved.requiresFontsSubfolder)
        #expect(resolved.deduplicatedFonts.count == 1)
        #expect(resolved.deduplicatedFonts[0].expectedDestinationURL.path == "/Out/Fonts/NotoSans.ttf")
        #expect(resolved.outputFiles.map(\.path) == [
            "/Out/Episode_01/Episode_01_track3.eng.srt",
            "/Out/Fonts/NotoSans.ttf",
            "/Out/Episode_01/cover.jpg"
        ])
        #expect(resolved.requiredDirectories.map(\.path).contains("/Out/Fonts"))
        #expect(resolved.requiredDirectories.map(\.path).contains("/Out/Episode_01"))
    }

    @Test("Pre-launch link guard rejects symlinks at converted chapter and subtitle destinations")
    func convertedDestinationLinkGuard() async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("reinviska-conv-link-\(UUID().uuidString)", isDirectory: true)
        let outDir = work.appendingPathComponent("out", isDirectory: true)
        let outside = work.appendingPathComponent("outside.txt")
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: outside)
        defer { try? fm.removeItem(at: work) }

        let symlinkChapter = outDir.appendingPathComponent("Episode_01_chapters.ffmetadata").standardizedFileURL
        try fm.createSymbolicLink(at: symlinkChapter, withDestinationURL: outside)

        let plan = ExtractionPlan(
            sourceURL: work.appendingPathComponent("Episode_01.mkv"),
            outputDirectory: outDir,
            selectedTracks: [],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: true,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: ExtractionPreferences(
                existingFileBehavior: .overwrite,
                chapterExportFormat: .ffmetadata
            )
        )

        await #expect(throws: MKVExtractRunnerError.unsafeOutputFile(path: symlinkChapter.path)) {
            _ = try await MKVExtractRunner().extractDetailed(
                plan: plan,
                mkvextractURL: work.appendingPathComponent("missing-mkvextract")
            ) { _ in }
        }
    }

    @Test("resolveBatchPlans prevents cross-file collisions across tracks, VobSub companions, and converted outputs")
    func resolveBatchPlansCrossFileSafety() {
        let vobsub = MKVTrack(
            id: 2,
            type: .subtitles,
            typeIndex: 1,
            codec: "VobSub",
            codecID: "S_VOBSUB",
            language: "eng",
            isSelected: true
        )
        let assTrack = MKVTrack(
            id: 3,
            type: .subtitles,
            typeIndex: 2,
            codec: "SubStationAlpha",
            codecID: "S_TEXT/ASS",
            language: "eng",
            isSelected: true
        )

        let outDir = URL(fileURLWithPath: "/Out", isDirectory: true)
        let sourceA = URL(fileURLWithPath: "/DirA/Episode.mkv")
        let sourceB = URL(fileURLWithPath: "/DirB/Episode.mkv")

        // 1. Even under .overwrite, File B must auto-rename instead of clobbering File A in the same batch.
        let overwritePrefs = ExtractionPreferences(
            existingFileBehavior: .overwrite,
            chapterExportFormat: .ffmetadata,
            subtitleConversionFormat: .srt
        )
        let planA = ExtractionPlan(
            sourceURL: sourceA,
            outputDirectory: outDir,
            selectedTracks: [vobsub, assTrack],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: true,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: overwritePrefs
        )
        let planB = ExtractionPlan(
            sourceURL: sourceB,
            outputDirectory: outDir,
            selectedTracks: [vobsub, assTrack],
            extractTimecodes: false,
            extractCues: false,
            extractChapters: true,
            extractTags: false,
            extractCuesheet: false,
            selectedAttachments: [],
            preferences: overwritePrefs
        )

        let resolvedOverwrite = MKVExtractRunner.resolveBatchPlans([planA, planB], fileExists: { _ in false })
        #expect(resolvedOverwrite.count == 2)
        #expect(resolvedOverwrite[0].collisionCount == 0)
        #expect(resolvedOverwrite[1].collisionCount == 3)
        #expect(resolvedOverwrite[0].outputFiles.map(\.lastPathComponent) == [
            "Episode_track2.eng.sub",
            "Episode_track3.eng.srt",
            "Episode_chapters.ffmetadata"
        ])
        #expect(resolvedOverwrite[0].companionOutputFiles.map(\.lastPathComponent) == [
            "Episode_track2.eng.idx"
        ])
        #expect(resolvedOverwrite[1].outputFiles.map(\.lastPathComponent) == [
            "Episode_track2.eng (1).sub",
            "Episode_track3.eng (1).srt",
            "Episode_chapters (1).ffmetadata"
        ])
        #expect(resolvedOverwrite[1].companionOutputFiles.map(\.lastPathComponent) == [
            "Episode_track2.eng (1).idx"
        ])
        #expect(resolvedOverwrite[1].subtitleConversions.first?.destinationURL.lastPathComponent == "Episode_track3.eng (1).srt")
        #expect(resolvedOverwrite[1].chapterConversion?.destinationURL.lastPathComponent == "Episode_chapters (1).ffmetadata")

        // Every primary and companion output path across the entire batch must be strictly unique.
        let allPaths = (resolvedOverwrite[0].allOutputFiles + resolvedOverwrite[1].allOutputFiles).map(\.path)
        #expect(Set(allPaths).count == allPaths.count)

        // 2. Under .skip, File B skips all 3 colliding outputs and records 3 collisions.
        let skipPrefs = ExtractionPreferences(
            existingFileBehavior: .skip,
            chapterExportFormat: .ffmetadata,
            subtitleConversionFormat: .srt
        )
        let skipA = ExtractionPlan(
            sourceURL: sourceA, outputDirectory: outDir, selectedTracks: [vobsub, assTrack],
            extractTimecodes: false, extractCues: false, extractChapters: true,
            extractTags: false, extractCuesheet: false, selectedAttachments: [], preferences: skipPrefs
        )
        let skipB = ExtractionPlan(
            sourceURL: sourceB, outputDirectory: outDir, selectedTracks: [vobsub, assTrack],
            extractTimecodes: false, extractCues: false, extractChapters: true,
            extractTags: false, extractCuesheet: false, selectedAttachments: [], preferences: skipPrefs
        )
        let resolvedSkip = MKVExtractRunner.resolveBatchPlans([skipA, skipB], fileExists: { _ in false })
        #expect(resolvedSkip[0].hasWork == true)
        #expect(resolvedSkip[1].hasWork == false)
        #expect(resolvedSkip[1].skippedFiles.count == 3)
        #expect(resolvedSkip[1].collisionCount == 3)
    }

    @Test("Custom templates keep VobSub paths on .sub so mkvextract cannot write outside the plan", arguments: [
        ("{ext}_{base}", "sub_Episode_01"),
        ("{base}.{ext}.{lang}", "Episode_01.sub.eng"),
        ("{base}.{lang}.{ext}", "Episode_01.eng"),
        ("{base}_{lang}", "Episode_01_eng")
    ])
    func vobsubTemplateSuffix(_ template: String, _ stem: String) {
        let preferences = ExtractionPreferences(
            existingFileBehavior: .autoRename, filenameStyle: .customTemplate, customFilenameTemplate: template
        )
        let resolved = MKVExtractRunner.resolvePlan(
            Self.plan(tracks: [Self.vobsub(3)], preferences: preferences),
            fileExists: { $0.lastPathComponent == "\(stem).sub" }
        )
        #expect(resolved.outputFiles.map(\.lastPathComponent) == ["\(stem) (1).sub"])
        #expect(resolved.companionOutputFiles.map(\.lastPathComponent) == ["\(stem) (1).idx"])
        #expect(resolved.collisionCount == 1)
    }

    @Test("Volumes without RENAME_EXCL still publish, and never replace an existing file")
    func publishWithoutExclusiveRename() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("reinviska-move-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let staged = dir.appendingPathComponent("staged"), destination = dir.appendingPathComponent("Movie.m4a")
        try Data("new".utf8).write(to: staged)
        func move(_ code: Int32) throws {
            try MKVExtractRunner.moveWithoutReplacing(staged, to: destination) { _, _ in
                errno = code
                return -1
            }
        }

        // Only an unsupported flag may take the fallback.
        #expect(throws: POSIXError(.EACCES)) { try move(EACCES) }
        #expect(!fm.fileExists(atPath: destination.path))

        try move(ENOTSUP)
        #expect(try Data(contentsOf: destination) == Data("new".utf8))
        #expect(!fm.fileExists(atPath: staged.path))

        try Data("newer".utf8).write(to: staged)
        #expect(throws: POSIXError(.EEXIST)) { try move(ENOTSUP) }
        #expect(try Data(contentsOf: destination) == Data("new".utf8))
        #expect(fm.fileExists(atPath: staged.path))

        // A failed rename must not leave its empty placeholder behind.
        try fm.removeItem(at: staged)
        try fm.removeItem(at: destination)
        #expect(throws: POSIXError(.ENOENT)) { try move(ENOTSUP) }
        #expect(!fm.fileExists(atPath: destination.path))
    }

    @Test("Overwrite never targets a source file of the batch")
    func overwriteSparesSourceFiles() {
        let preferences = ExtractionPreferences(extractAttachmentsToFontsFolder: false, existingFileBehavior: .overwrite)
        let plans = ["Episode_01.mkv", "Episode_02.mkv"].map { name in
            Self.plan(
                source: Self.outDir.appendingPathComponent(name).path,
                tracks: [],
                attachments: [
                    MKVAttachment(id: 1, fileName: "episode_01.MKV"),
                    MKVAttachment(id: 2, fileName: "Episode_02.mkv")
                ],
                preferences: preferences
            )
        }
        // Every plain name is taken, so only an auto-renamed one is free.
        let exists: (URL) -> Bool = { !$0.lastPathComponent.contains("(") }
        let outputs = MKVExtractRunner.resolveBatchPlans(plans, fileExists: exists).flatMap(\.outputFiles)
            + MKVExtractRunner.resolvePlan(plans[0], fileExists: exists).outputFiles.prefix(1)
        let sources = Set(plans.map { $0.sourceURL.path.lowercased() })
        #expect(outputs.count == 5)
        #expect(outputs.allSatisfy { !sources.contains($0.path.lowercased()) })
    }
}
