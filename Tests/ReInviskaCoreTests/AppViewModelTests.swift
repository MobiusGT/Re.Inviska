import AppIntents
import Foundation
import os
@testable import ReInviskaCore
import SwiftUI
import Testing
import UniformTypeIdentifiers

@Suite("AppViewModel", .timeLimit(.minutes(1)))
@MainActor
struct AppViewModelTests {
    @Test("Replacing the startup task keeps a queued Finder document for the next launch check")
    func cancelledStartupPreservesOpenEvent() async throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let model = AppViewModel(userDefaults: scratch.defaults)
        model.enterDemoSnapshotMode() // Keep discovery offline and the tools unavailable.
        model.preferences.checkForAppUpdatesOnLaunch = false
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mkv")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        model.handleIncomingURLs([file])

        let first = Task { @MainActor in await model.performStartupChecks() }
        first.cancel()
        await first.value
        #expect(model.alertErrorMessage == nil)

        // A real open request reaches the missing-tool check without spawning a process.
        await model.performStartupChecks()
        #expect(model.alertErrorMessage?.contains("mkvmerge") == true)
        #expect(model.logs.count == 1)
        await model.performStartupChecks()
        #expect(model.logs.count == 1)
    }

    @Test("Batch Extract dynamically reflects union of loaded files and live-syncs selections")
    func batchExtractLiveSync() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let vm = AppViewModel(userDefaults: scratch.defaults)
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: URL(fileURLWithPath: "/usr/local/bin/mkvmerge"),
            mkvextractURL: URL(fileURLWithPath: "/usr/local/bin/mkvextract"),
            source: .customDirectory,
            installedVersion: "99.0"
        )

        let fileA = MKVFile(
            url: URL(fileURLWithPath: "/Videos/Episode 1.mkv"),
            tracks: [
                MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC"),
                MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS"),
                MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS")
            ],
            chaptersCount: 6,
            hasTags: true,
            hasCuesheet: true,
            attachments: [
                MKVAttachment(id: 1, fileName: "FontA.ttf"),
                MKVAttachment(id: 2, fileName: "FontB.ttf")
            ]
        )

        let fileB = MKVFile(
            url: URL(fileURLWithPath: "/Videos/Episode 2.mkv"),
            tracks: [
                MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "AV1", codecID: "V_AV1"),
                MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "TrueHD", codecID: "A_TRUEHD"),
                MKVTrack(id: 2, type: .audio, typeIndex: 2, codec: "AC-3", codecID: "A_AC3")
            ],
            chaptersCount: 0,
            hasTags: false,
            hasCuesheet: false,
            attachments: []
        )

        vm.files = [fileA, fileB]

        // Cuesheet hidden when detectTagsAndCuesheets is false (default)
        let titlesDefault = vm.batchExtractItems.map(\.title)
        #expect(titlesDefault == [
            "Video Track 1",
            "Audio Track 1",
            "Audio Track 2",
            "Subtitle Track 1",
            "Chapters",
            "Tags",
            "Attachments"
        ])

        // Enabling detectTagsAndCuesheets exposes Cuesheet
        vm.preferences.detectTagsAndCuesheets = true
        #expect(vm.batchExtractItems.map(\.title).contains("Cuesheet"))

        // Toggling Audio Track 1 in Batch Extract checks Audio Track 1 in BOTH files
        vm.toggleBatchItem(.track(type: .audio, index: 1))
        #expect(vm.files[0].tracks[1].isSelected == true)
        #expect(vm.files[1].tracks[1].isSelected == true)
        #expect(vm.selectionState(for: .track(type: .audio, index: 1)) == .on)
        #expect(vm.canBeginExtraction == true)

        // Unchecking Audio Track 1 in only fileA turns Batch Extract into mixed state
        vm.setTrackSelected(fileID: fileA.id, trackID: 1, isSelected: false)
        #expect(vm.selectionState(for: .track(type: .audio, index: 1)) == .mixed)

        // Toggling mixed state selects all again
        vm.toggleBatchItem(.track(type: .audio, index: 1))
        #expect(vm.files[0].tracks[1].isSelected == true)
        #expect(vm.files[1].tracks[1].isSelected == true)
    }

    @Test("Tri-state Attachments row toggles all children and shows mixed on partial selection")
    func triStateAttachments() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let vm = AppViewModel(userDefaults: scratch.defaults)
        let file = MKVFile(
            url: URL(fileURLWithPath: "/Videos/Anime.mkv"),
            attachments: [
                MKVAttachment(id: 1, fileName: "Font1.ttf"),
                MKVAttachment(id: 2, fileName: "Font2.otf")
            ]
        )
        vm.files = [file]

        #expect(vm.files[0].attachmentsSelectionState == .off)

        vm.setAttachmentSelected(fileID: file.id, attachmentID: 1, isSelected: true)
        #expect(vm.files[0].attachmentsSelectionState == .mixed)

        // Toggling tri-state from mixed -> all on
        vm.toggleAllAttachments(fileID: file.id)
        #expect(vm.files[0].attachmentsSelectionState == .on)
        let allSelected = vm.files[0].attachments.allSatisfy(\.isSelected)
        #expect(allSelected)

        // Toggling tri-state from all on -> all off
        vm.toggleAllAttachments(fileID: file.id)
        #expect(vm.files[0].attachmentsSelectionState == .off)
        let noneSelected = vm.files[0].attachments.allSatisfy { !$0.isSelected }
        #expect(noneSelected)
    }

    @Test("Locale-aware sorting and recursive supported-extension collection")
    func sortingAndFileCollection() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("reinviska-scan-\(UUID().uuidString)", isDirectory: true)
        let subDir = tempDir.appendingPathComponent("Subfolder", isDirectory: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let filesToCreate = [
            tempDir.appendingPathComponent("Episode 10.mkv"),
            tempDir.appendingPathComponent("Episode 2.mka"),
            subDir.appendingPathComponent("Sub.mks"),
            subDir.appendingPathComponent("3D.mk3d"),
            subDir.appendingPathComponent("Clip.webm"),
            subDir.appendingPathComponent("Ignored.mp4"),
            subDir.appendingPathComponent("Notes.txt")
        ]
        for url in filesToCreate {
            try Data().write(to: url)
        }

        let collected = AppViewModel.collectSupportedFiles(from: [tempDir])
        let names = collected.map(\.lastPathComponent)
        #expect(names == ["3D.mk3d", "Clip.webm", "Episode 2.mka", "Episode 10.mkv", "Sub.mks"])

        // Deduplicates repeated URLs and symlinks resolving to the same canonical file
        let symlinkURL = tempDir.appendingPathComponent("Alias.mkv")
        try fm.createSymbolicLink(at: symlinkURL, withDestinationURL: tempDir.appendingPathComponent("Episode 10.mkv"))
        let deduped = AppViewModel.collectSupportedFiles(from: [
            tempDir.appendingPathComponent("Episode 10.mkv"),
            symlinkURL,
            tempDir
        ])
        #expect(deduped.count == 5)
    }

    @Test("Multi-file selection, range selection, Delete removal, and existingFileBehavior persistence")
    func selectionAndPreferencePersistence() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let defaults = scratch.defaults

        let vm = AppViewModel(userDefaults: defaults)
        vm.preferences.existingFileBehavior = .skip

        let reloaded = AppViewModel(userDefaults: defaults)
        #expect(reloaded.preferences.existingFileBehavior == .skip)

        let f1 = MKVFile(url: URL(fileURLWithPath: "/Videos/A.mkv"))
        let f2 = MKVFile(url: URL(fileURLWithPath: "/Videos/B.mkv"))
        let f3 = MKVFile(url: URL(fileURLWithPath: "/Videos/C.mkv"))
        vm.files = [f1, f2, f3]

        vm.selectFile(id: f1.id, extendingSelection: false, rangeSelection: false)
        #expect(vm.selectedFileIDs == [f1.id])

        // Shift-select range from f1 to f3
        vm.selectFile(id: f3.id, extendingSelection: false, rangeSelection: true)
        #expect(vm.selectedFileIDs == [f1.id, f2.id, f3.id])

        // Cmd-click deselects f2
        vm.selectFile(id: f2.id, extendingSelection: true, rangeSelection: false)
        #expect(vm.selectedFileIDs == [f1.id, f3.id])

        // Delete removes selected rows (f1 & f3), leaving only f2
        vm.removeSelectedFiles()
        #expect(vm.files.map(\.id) == [f2.id])
        #expect(vm.selectedFileIDs.isEmpty)
    }

    @Test("Batched Batch Extract toggling and expand/collapse perform single-assignment updates across 200 files x 50 attachments")
    func batchedLargeBatchExtractAndExpansion() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let vm = AppViewModel(userDefaults: scratch.defaults)

        // Construct 200 MKVs x 50 attachments = 10,000 attachments
        let largeFiles: [MKVFile] = (1...200).map { fileIdx in
            let attachments = (1...50).map { attIdx in
                MKVAttachment(id: attIdx, fileName: "Font_\(attIdx).ttf", size: Int64(attIdx * 1024))
            }
            return MKVFile(
                url: URL(fileURLWithPath: "/Videos/Episode \(fileIdx).mkv"),
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC"),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "FLAC", codecID: "A_FLAC")
                ],
                chaptersCount: 5,
                hasTags: true,
                attachments: attachments,
                isExpanded: true,
                isAttachmentsExpanded: false
            )
        }
        vm.files = largeFiles

        // Verify attachment formattedSize is precomputed once on model creation
        #expect(vm.files[0].attachments[0].formattedSize != nil)

        // Verify toggling all 10,000 attachments via Batch Extract triggers files.didSet ONCE (not 10,000 times)
        let mutationsBeforeToggle = vm.filesMutationCount
        vm.toggleBatchItem(.attachments)

        #expect(vm.filesMutationCount - mutationsBeforeToggle == 1)
        #expect(vm.selectionState(for: .attachments) == .on)
        #expect(vm.hasAnyCheckedItem == true)
        #expect(vm.files.allSatisfy { $0.attachmentsSelectionState == .on })

        // Verify toggleAllAttachments on a single 50-attachment file also mutates files ONCE
        let mutationsBeforeSingleFile = vm.filesMutationCount
        vm.toggleAllAttachments(fileID: vm.files[0].id)
        #expect(vm.filesMutationCount - mutationsBeforeSingleFile == 1)
        #expect(vm.files[0].attachmentsSelectionState == .off)
        #expect(vm.selectionState(for: .attachments) == .mixed)

        // Toggling collapseAll / expandAll performs 1 files mutation each without perturbing batchExtractItems
        let batchItemsBeforeCollapse = vm.batchExtractItems
        let batchChangedFlag = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = vm.batchExtractItems
        } onChange: {
            batchChangedFlag.withLock { $0 = true }
        }

        let mutationsBeforeCollapse = vm.filesMutationCount
        vm.collapseAll()
        #expect(vm.filesMutationCount - mutationsBeforeCollapse == 1)
        #expect(vm.visibleFilesListRows.count == 200) // Only 200 file headers visible when collapsed
        #expect(batchChangedFlag.withLock { $0 } == false)
        #expect(vm.batchExtractItems == batchItemsBeforeCollapse)

        let mutationsBeforeExpand = vm.filesMutationCount
        vm.expandAll()
        #expect(vm.filesMutationCount - mutationsBeforeExpand == 1)
        // Per file: 1 header + 2 tracks + 1 chapters + 1 tags + 1 attachments header + 50 attachments = 56 rows * 200 = 11,200 rows
        #expect(vm.visibleFilesListRows.count == 11_200)
        #expect(vm.batchExtractItems == batchItemsBeforeCollapse)

        // Log truncation & chunked cap verification
        let hugeLine = String(repeating: "X", count: 10_000)
        vm.appendLog(.info, hugeLine)
        #expect(vm.logs.last?.message.count ?? 0 < 4_200)
        #expect(vm.logs.last?.message.hasSuffix("… [truncated]") == true)
    }

    @Test("Default preferences enable Fonts subfolder and Auto-rename collision policy")
    func defaultPreferences() throws {
        let prefs = ExtractionPreferences()
        #expect(prefs.extractAttachmentsToFontsFolder == true)
        #expect(prefs.existingFileBehavior == .autoRename)

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let vm = AppViewModel(userDefaults: scratch.defaults)
        #expect(vm.preferences.extractAttachmentsToFontsFolder == true)
        #expect(vm.preferences.existingFileBehavior == .autoRename)
    }

    @Test("Auto-resets file list on next valid add after completed extraction without breaking appends, cancels, or unsupported drops")
    func postExtractionAutoResetWorkflow() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("reinviska-autoreset-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        // Create tiny fake mkvmerge & mkvextract binaries for deterministic end-to-end AppViewModel testing.
        let mockMerge = tempDir.appendingPathComponent("mock-mkvmerge")
        let mergeScript = """
        #!/bin/sh
        cat <<'JSON'
        {
          "container": { "recognized": true, "supported": true, "type": "Matroska" },
          "tracks": [
            { "id": 0, "type": "subtitles", "codec": "SubRip/SRT", "properties": { "codec_id": "S_TEXT/UTF8", "language": "eng" } }
          ]
        }
        JSON
        """
        try mergeScript.write(to: mockMerge, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockMerge.path)

        let mockExtractSuccess = tempDir.appendingPathComponent("mock-mkvextract-ok")
        try "#!/bin/sh\necho '#GUI#progress 100%'\nexit 0\n".write(to: mockExtractSuccess, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockExtractSuccess.path)

        let mockExtractWarning = tempDir.appendingPathComponent("mock-mkvextract-warn")
        try "#!/bin/sh\necho '#GUI#warning minor warning'\necho '#GUI#progress 100%'\nexit 1\n".write(to: mockExtractWarning, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockExtractWarning.path)

        let mockExtractSlow = tempDir.appendingPathComponent("mock-mkvextract-slow")
        try "#!/bin/sh\nsleep 10\nexit 0\n".write(to: mockExtractSlow, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockExtractSlow.path)

        let mockExtractFail = tempDir.appendingPathComponent("mock-mkvextract-fail")
        try "#!/bin/sh\necho '#GUI#error disk full'\nexit 2\n".write(to: mockExtractFail, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockExtractFail.path)

        // Create dummy supported & unsupported media files
        let file1 = tempDir.appendingPathComponent("Clip_01.mkv")
        let file2 = tempDir.appendingPathComponent("Clip_02.mkv")
        let file3 = tempDir.appendingPathComponent("Batch2_A.mkv")
        let file4 = tempDir.appendingPathComponent("Batch2_B.mkv")
        let file5 = tempDir.appendingPathComponent("Batch2_C.mkv")
        let file6 = tempDir.appendingPathComponent("AfterCancel.mkv")
        let file7 = tempDir.appendingPathComponent("AfterFail.mkv")
        let unsupportedTxt = tempDir.appendingPathComponent("Notes.txt")
        let unsupportedJpg = tempDir.appendingPathComponent("Cover.jpg")
        for url in [file1, file2, file3, file4, file5, file6, file7, unsupportedTxt, unsupportedJpg] {
            try Data("dummy".utf8).write(to: url)
        }

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let vm = AppViewModel(userDefaults: scratch.defaults)
        vm.outputDirectoryPath = tempDir.appendingPathComponent("out", isDirectory: true).path
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: mockMerge,
            mkvextractURL: mockExtractSuccess,
            source: .customDirectory,
            installedVersion: "99.0"
        )

        // 1. Before any extraction runs, adding files appends cleanly.
        await vm.addURLs([file1])
        #expect(vm.files.map(\.fileName) == ["Clip_01.mkv"])
        #expect(vm.hasCompletedExtraction == false)

        await vm.addURLs([file2])
        #expect(vm.files.map(\.fileName) == ["Clip_01.mkv", "Clip_02.mkv"])
        #expect(vm.hasCompletedExtraction == false)

        // 2. Run extraction to completion -> sets hasCompletedExtraction = true.
        vm.toggleBatchItem(.track(type: .subtitles, index: 1))
        vm.selectFile(id: vm.files[0].id, extendingSelection: false, rangeSelection: false)
        vm.beginExtraction()
        await vm.waitForActiveExtraction()
        #expect(vm.batchRunState == .completed)
        #expect(vm.hasCompletedExtraction == true)

        // 3. Dropping unsupported files after completed extraction must NOT wipe the list.
        await vm.addURLs([unsupportedTxt, unsupportedJpg])
        #expect(vm.files.map(\.fileName) == ["Clip_01.mkv", "Clip_02.mkv"])
        #expect(vm.hasCompletedExtraction == true)

        // 4. Adding a new batch after completed extraction clears old files & selection once, loads entire new batch.
        await vm.addURLs([file3, file4])
        #expect(vm.files.map(\.fileName) == ["Batch2_A.mkv", "Batch2_B.mkv"])
        #expect(vm.selectedFileIDs.isEmpty)
        #expect(vm.hasAnyCheckedItem == false)
        #expect(vm.hasCompletedExtraction == false)

        // 5. Adding another batch right afterward appends without clearing.
        await vm.addURLs([file5])
        #expect(vm.files.map(\.fileName) == ["Batch2_A.mkv", "Batch2_B.mkv", "Batch2_C.mkv"])
        #expect(vm.hasCompletedExtraction == false)

        // 6. Cancelling an extraction must NOT clear old files on the next add.
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: mockMerge,
            mkvextractURL: mockExtractSlow,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.toggleBatchItem(.track(type: .subtitles, index: 1))
        vm.beginExtraction()
        try await Task.sleep(for: .milliseconds(80))
        vm.cancelExtraction()
        await vm.waitForActiveExtraction()
        #expect(vm.batchRunState == .cancelled)
        #expect(vm.hasCompletedExtraction == false)

        await vm.addURLs([file6])
        #expect(vm.files.map(\.fileName) == ["AfterCancel.mkv", "Batch2_A.mkv", "Batch2_B.mkv", "Batch2_C.mkv"])

        // 7. A failed extraction must NOT clear old files on the next add.
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: mockMerge,
            mkvextractURL: mockExtractFail,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.beginExtraction()
        await vm.waitForActiveExtraction()
        #expect(vm.batchRunState == .failed(3))
        #expect(vm.hasCompletedExtraction == false)

        await vm.addURLs([file7])
        #expect(vm.files.count == 5)
        #expect(vm.files.map(\.fileName).contains("AfterFail.mkv"))

        // 8. Completed with warnings sets hasCompletedExtraction = true, and Clear List resets it to false.
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: mockMerge,
            mkvextractURL: mockExtractWarning,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.beginExtraction()
        await vm.waitForActiveExtraction()
        #expect(vm.batchRunState == .completedWithWarnings(3))
        #expect(vm.hasCompletedExtraction == true)

        vm.clearList()
        #expect(vm.files.isEmpty)
        #expect(vm.hasCompletedExtraction == false)
    }
}

// MARK: - v1.1.0 (Milestone 1B) Parallel-Safe Suites

/// Keep writes in memory because removing a persistent domain can leave an empty plist on macOS.
struct IsolatedTestDefaults {
    let suiteName: String
    let defaults: UserDefaults

    init() throws {
        suiteName = "com.mobiusgt.reinviska.tests.\(UUID().uuidString)"
        defaults = try #require(InMemoryUserDefaults(inMemorySuite: suiteName))
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

/// Deterministic, adjustable clock for the injected `now` closure.
final class TestClock: Sendable {
    private let current: OSAllocatedUnfairLock<Date>

    init(_ start: Date = Date(timeIntervalSinceReferenceDate: 800_000_000)) {
        current = OSAllocatedUnfairLock(initialState: start)
    }

    func now() -> Date { current.withLock { $0 } }
    func advance(by interval: TimeInterval) { current.withLock { $0 += interval } }
}

private enum TrackFixtures {
    static func video(_ id: Int, _ index: Int = 1, language: String? = "und") -> MKVTrack {
        MKVTrack(id: id, type: .video, typeIndex: index, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC", language: language)
    }

    static func audio(
        _ id: Int,
        _ index: Int,
        _ language: String?,
        ietf: String? = nil,
        isDefault: Bool = false
    ) -> MKVTrack {
        MKVTrack(
            id: id, type: .audio, typeIndex: index, codec: "Opus", codecID: "A_OPUS",
            language: language, languageIETF: ietf, isDefault: isDefault
        )
    }

    static func subtitles(
        _ id: Int,
        _ index: Int,
        _ language: String?,
        isDefault: Bool = false,
        isForced: Bool = false,
        isSelected: Bool = false
    ) -> MKVTrack {
        MKVTrack(
            id: id, type: .subtitles, typeIndex: index, codec: "SubRip/SRT", codecID: "S_TEXT/UTF8",
            language: language, isDefault: isDefault, isForced: isForced, isSelected: isSelected
        )
    }

    static func file(_ name: String, _ tracks: [MKVTrack]) -> MKVFile {
        MKVFile(url: URL(fileURLWithPath: "/Videos/\(name).mkv"), tracks: tracks)
    }
}

extension AppViewModelTests {
    // MARK: Preferences persistence

    @Suite("v1.1.0 preferences persistence via ExtractionPreferences")
    @MainActor
    struct PreferencesPersistence {
        nonisolated static let configurations: [ExtractionPreferences] = [
            ExtractionPreferences(
                createSubfolderPerFile: true,
                appendForcedTag: false,
                filenameStyle: .mediaServer,
                checkForAppUpdatesOnLaunch: false,
                appearance: .dark,
                accentColor: .teal
            ),
            ExtractionPreferences(
                existingFileBehavior: .skip,
                createSubfolderPerFile: true,
                appendForcedTag: true,
                filenameStyle: .inviskaClassic,
                checkForAppUpdatesOnLaunch: false,
                appearance: .light,
                accentColor: .graphite
            ),
            ExtractionPreferences(
                autoExpandFiles: false,
                detectTagsAndCuesheets: true,
                chapterFormat: .ogmSimple,
                languageCodeFormat: .bcp47,
                includeTrackNameInFilenames: true,
                createSubfolderPerFile: false,
                appendForcedTag: false,
                filenameStyle: .mediaServer,
                checkForAppUpdatesOnLaunch: true,
                appearance: .system,
                accentColor: .orange
            )
        ]

        @Test("Assigning preferences persists all six v1.1 fields under their UserDefaultsKey raw values", arguments: configurations)
        func persistsNewFields(_ configuration: ExtractionPreferences) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let defaults = scratch.defaults

            let vm = AppViewModel(userDefaults: defaults)
            vm.preferences = configuration

            #expect(defaults.object(forKey: UserDefaultsKey.createSubfolderPerFile) as? Bool == configuration.createSubfolderPerFile)
            #expect(defaults.object(forKey: UserDefaultsKey.appendForcedTag) as? Bool == configuration.appendForcedTag)
            #expect(defaults.string(forKey: UserDefaultsKey.filenameStyle) == configuration.filenameStyle.rawValue)
            #expect(defaults.object(forKey: UserDefaultsKey.checkForAppUpdatesOnLaunch) as? Bool == configuration.checkForAppUpdatesOnLaunch)
            #expect(defaults.string(forKey: UserDefaultsKey.appearance) == configuration.appearance.rawValue)
            #expect(defaults.string(forKey: UserDefaultsKey.accentColor) == configuration.accentColor.rawValue)
            #expect(ExtractionPreferences.load(from: defaults) == configuration)

            let reloaded = AppViewModel(userDefaults: defaults)
            #expect(reloaded.preferences == configuration)
        }

        @Test("AppViewModel loads values written by ExtractionPreferences.persist(to:)", arguments: configurations)
        func loadsPersistedFields(_ configuration: ExtractionPreferences) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }

            configuration.persist(to: scratch.defaults)

            let vm = AppViewModel(userDefaults: scratch.defaults)
            #expect(vm.preferences == configuration)
        }

        @Test("Editing one v1.1 field keeps every other setting", arguments: AppAccentColor.allCases)
        func singleFieldEditRoundTrips(_ accent: AppAccentColor) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }

            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.preferences.existingFileBehavior = .overwrite
            vm.preferences.accentColor = accent

            var expected = ExtractionPreferences()
            expected.existingFileBehavior = .overwrite
            expected.accentColor = accent
            #expect(AppViewModel(userDefaults: scratch.defaults).preferences == expected)
        }

        @Test("A v1.0.0 install keeps its settings and gets v1.1 defaults; unknown raw values fall back")
        func legacyInstallFallsBack() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let defaults = scratch.defaults
            defaults.set(false, forKey: UserDefaultsKey.autoExpandFiles)
            defaults.set(ExistingFileBehavior.skip.rawValue, forKey: UserDefaultsKey.existingFileBehavior)
            defaults.set(ChapterFormat.ogmSimple.rawValue, forKey: UserDefaultsKey.chapterFormat)
            defaults.set("neon", forKey: UserDefaultsKey.accentColor)
            defaults.set("sepia", forKey: UserDefaultsKey.appearance)

            let prefs = AppViewModel(userDefaults: defaults).preferences
            let fallback = ExtractionPreferences()

            #expect(prefs.autoExpandFiles == false)
            #expect(prefs.existingFileBehavior == .skip)
            #expect(prefs.chapterFormat == .ogmSimple)
            #expect(prefs.createSubfolderPerFile == fallback.createSubfolderPerFile)
            #expect(prefs.appendForcedTag == fallback.appendForcedTag)
            #expect(prefs.filenameStyle == fallback.filenameStyle)
            #expect(prefs.checkForAppUpdatesOnLaunch == fallback.checkForAppUpdatesOnLaunch)
            #expect(prefs.appearance == fallback.appearance)
            #expect(prefs.accentColor == fallback.accentColor)
        }
    }

    // MARK: Batch Extract by language & flags

    @Suite("v1.1.0 Batch Extract by language & track flags")
    @MainActor
    struct LanguageFlagBatch {
        struct GroupingCase: Sendable, CustomTestStringConvertible {
            let testDescription: String
            let files: [[MKVTrack]]
            let expectedTitles: [String]
        }

        nonisolated static let groupingCases: [GroupingCase] = [
            GroupingCase(
                testDescription: "und/empty omitted when real languages exist",
                files: [
                    [TrackFixtures.audio(1, 1, "eng"), TrackFixtures.audio(2, 2, "und"), TrackFixtures.audio(3, 3, "jpn"),
                     TrackFixtures.subtitles(4, 1, "und"), TrackFixtures.subtitles(5, 2, "eng")],
                    [TrackFixtures.audio(1, 1, nil), TrackFixtures.subtitles(2, 1, "  ")]
                ],
                expectedTitles: ["Audio: eng", "Audio: jpn", "Subtitles: eng"]
            ),
            GroupingCase(
                testDescription: "all-und type falls back to a single und row",
                files: [
                    [TrackFixtures.audio(1, 1, "und"), TrackFixtures.audio(2, 2, nil), TrackFixtures.subtitles(3, 1, "eng")],
                    [TrackFixtures.audio(1, 1, ""), TrackFixtures.subtitles(2, 1, "fre")]
                ],
                expectedTitles: ["Audio: und", "Subtitles: eng", "Subtitles: fre"]
            ),
            GroupingCase(
                testDescription: "audio before subtitles, codes normalized and sorted, IETF fallback",
                files: [
                    [TrackFixtures.subtitles(1, 1, "jpn"), TrackFixtures.audio(2, 1, "JPN"), TrackFixtures.audio(3, 2, " eng ")],
                    [TrackFixtures.audio(1, 1, nil, ietf: "pt-BR"), TrackFixtures.subtitles(2, 1, "fre"), TrackFixtures.subtitles(3, 2, "JPN")]
                ],
                expectedTitles: ["Audio: eng", "Audio: jpn", "Audio: pt-br", "Subtitles: fre", "Subtitles: jpn"]
            ),
            GroupingCase(
                testDescription: "all three flag rows appear when matching tracks exist",
                files: [
                    [TrackFixtures.audio(1, 1, "eng", isDefault: true), TrackFixtures.subtitles(2, 1, "eng", isDefault: true)],
                    [TrackFixtures.subtitles(1, 1, "eng", isForced: true)]
                ],
                expectedTitles: ["Audio: eng", "Subtitles: eng", "Default Audio", "Default Subtitles", "Forced Subtitles"]
            ),
            GroupingCase(
                testDescription: "only present flags appear",
                files: [[TrackFixtures.audio(1, 1, "eng"), TrackFixtures.subtitles(2, 1, "eng", isForced: true)]],
                expectedTitles: ["Audio: eng", "Subtitles: eng", "Forced Subtitles"]
            ),
            GroupingCase(
                testDescription: "video-only files produce no language or flag rows",
                files: [[TrackFixtures.video(0, language: "eng")], [TrackFixtures.video(0, language: "jpn")]],
                expectedTitles: []
            )
        ]

        @Test("Language and flag rows group, filter, and order deterministically", arguments: groupingCases)
        func grouping(_ testCase: GroupingCase) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }

            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.files = testCase.files.enumerated().map { TrackFixtures.file("File \($0.offset)", $0.element) }

            #expect(vm.batchLanguageFlagItems.map(\.title) == testCase.expectedTitles)
            #expect(vm.batchLanguageFlagItems.allSatisfy { $0.selectionState == .off })
        }

        @Test("Tri-state stays in sync with Files List and positional rows across shifted track indices", arguments: [false, true])
        func triStateSyncWithShiftedIndices(reversedFileOrder: Bool) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }

            // File A: Audio 1 = eng (default), Audio 2 = jpn. File B: Audio 1 = jpn (default), Audio 2 = eng.
            let fileA = TrackFixtures.file("A", [
                TrackFixtures.video(0),
                TrackFixtures.audio(1, 1, "eng", isDefault: true),
                TrackFixtures.audio(2, 2, "jpn"),
                TrackFixtures.subtitles(3, 1, "eng"),
                TrackFixtures.subtitles(4, 2, "eng", isForced: true)
            ])
            let fileB = TrackFixtures.file("B", [
                TrackFixtures.video(0),
                TrackFixtures.audio(1, 1, "jpn", isDefault: true),
                TrackFixtures.audio(2, 2, "eng"),
                TrackFixtures.subtitles(3, 1, "jpn", isForced: true)
            ])
            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.files = reversedFileOrder ? [fileB, fileA] : [fileA, fileB]

            func isSelected(_ file: MKVFile, trackID: Int) throws -> Bool {
                let current = try #require(vm.files.first { $0.id == file.id })
                return try #require(current.tracks.first { $0.id == trackID }).isSelected
            }
            let audioEng = BatchLanguageFlagKey.language(type: .audio, code: "eng")
            let audioJpn = BatchLanguageFlagKey.language(type: .audio, code: "jpn")
            let audioSlot1 = BatchExtractKey.track(type: .audio, index: 1)
            let audioSlot2 = BatchExtractKey.track(type: .audio, index: 2)

            // Language row → selects A.audio1 and B.audio2 (different positions).
            vm.toggleBatchLanguageFlagItem(audioEng)
            #expect(try isSelected(fileA, trackID: 1))
            #expect(try isSelected(fileB, trackID: 2))
            #expect(try !isSelected(fileA, trackID: 2))
            #expect(try !isSelected(fileB, trackID: 1))
            #expect(vm.selectionState(for: audioEng) == .on)
            #expect(vm.selectionState(for: audioJpn) == .off)
            #expect(vm.selectionState(for: audioSlot1) == .mixed)
            #expect(vm.selectionState(for: audioSlot2) == .mixed)
            #expect(vm.selectionState(for: .defaultAudio) == .mixed)
            #expect(vm.hasAnyCheckedItem)

            // Files List checkbox → language row turns mixed.
            vm.setTrackSelected(fileID: fileB.id, trackID: 2, isSelected: false)
            #expect(vm.selectionState(for: audioEng) == .mixed)
            #expect(vm.selectionState(for: audioSlot2) == .off)

            // Flag row (mixed → on) selects both default audio tracks; positional Audio Track 1 becomes on.
            vm.toggleBatchLanguageFlagItem(.defaultAudio)
            #expect(vm.selectionState(for: .defaultAudio) == .on)
            #expect(vm.selectionState(for: audioSlot1) == .on)
            #expect(vm.selectionState(for: audioJpn) == .mixed)

            // Positional row (on → off) clears the flag and language rows it overlaps.
            vm.toggleBatchItem(audioSlot1)
            #expect(vm.selectionState(for: .defaultAudio) == .off)
            #expect(vm.selectionState(for: audioEng) == .off)
            #expect(vm.selectionState(for: audioJpn) == .off)

            // Forced subtitles span different positions and languages.
            vm.toggleBatchLanguageFlagItem(.forcedSubtitles)
            #expect(try isSelected(fileA, trackID: 4))
            #expect(try isSelected(fileB, trackID: 3))
            #expect(try !isSelected(fileA, trackID: 3))
            #expect(vm.selectionState(for: .language(type: .subtitles, code: "eng")) == .mixed)
            #expect(vm.selectionState(for: .language(type: .subtitles, code: "jpn")) == .on)
            #expect(vm.selectionState(for: .track(type: .subtitles, index: 1)) == .mixed)
        }

        @Test("Each toggle is one files assignment over 150 files", arguments: [
            BatchLanguageFlagKey.language(type: .audio, code: "eng"),
            .language(type: .subtitles, code: "jpn"),
            .defaultAudio,
            .defaultSubtitles,
            .forcedSubtitles
        ])
        func singleAssignmentBatching(_ key: BatchLanguageFlagKey) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }

            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.files = (1...150).map { index in
                TrackFixtures.file("Episode \(index)", [
                    TrackFixtures.video(0),
                    TrackFixtures.audio(1, 1, index.isMultiple(of: 2) ? "eng" : "jpn", isDefault: true),
                    TrackFixtures.audio(2, 2, index.isMultiple(of: 2) ? "jpn" : "eng"),
                    TrackFixtures.subtitles(3, 1, "eng", isDefault: true),
                    TrackFixtures.subtitles(4, 2, "jpn", isForced: true)
                ])
            }

            let beforeOn = vm.filesMutationCount
            vm.toggleBatchLanguageFlagItem(key)
            #expect(vm.filesMutationCount - beforeOn == 1)
            #expect(vm.selectionState(for: key) == .on)
            let matching = vm.files.flatMap(\.tracks).filter { key.matches($0) }
            #expect(matching.count >= 150)
            let allMatchingSelected = matching.allSatisfy { $0.isSelected }
            #expect(allMatchingSelected)

            let beforeOff = vm.filesMutationCount
            vm.toggleBatchLanguageFlagItem(key)
            #expect(vm.filesMutationCount - beforeOff == 1)
            #expect(vm.selectionState(for: key) == .off)
            #expect(!vm.hasAnyCheckedItem)

            // A row with no matching tracks makes no assignment at all.
            let beforeNoop = vm.filesMutationCount
            vm.toggleBatchLanguageFlagItem(.language(type: .audio, code: "kor"))
            #expect(vm.filesMutationCount == beforeNoop)
        }

        @Test("Expand/collapse skips the language/flag recompute")
        func expansionDoesNotRecompute() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }

            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.files = [TrackFixtures.file("A", [TrackFixtures.audio(1, 1, "eng", isDefault: true)])]
            let before = vm.batchLanguageFlagItems

            let changed = OSAllocatedUnfairLock(initialState: false)
            withObservationTracking {
                _ = vm.batchLanguageFlagItems
            } onChange: {
                changed.withLock { $0 = true }
            }

            vm.collapseAll()
            vm.expandAll()
            #expect(changed.withLock { $0 } == false)
            #expect(vm.batchLanguageFlagItems == before)
        }
    }

    // MARK: App update checks

    @Suite("v1.1.0 app update launch throttle, manual check, banner dismissal")
    @MainActor
    struct AppUpdateChecks {
        static func makeViewModel(
            defaults: UserDefaults,
            clock: TestClock,
            currentVersion: String = "1.1.0",
            transport: AppUpdateStubTransport
        ) -> AppViewModel {
            AppViewModel(
                userDefaults: defaults,
                appUpdateService: AppUpdateService(currentVersion: currentVersion, transport: transport),
                now: { clock.now() }
            )
        }

        struct ThrottleCase: Sendable, CustomTestStringConvertible {
            let testDescription: String
            let checkOnLaunch: Bool
            let lastCheckOffset: TimeInterval?
            let launchFetches: Bool
        }

        nonisolated static let throttleCases: [ThrottleCase] = [
            ThrottleCase(testDescription: "never checked", checkOnLaunch: true, lastCheckOffset: nil, launchFetches: true),
            ThrottleCase(testDescription: "checked 1 h ago", checkOnLaunch: true, lastCheckOffset: -3_600, launchFetches: false),
            ThrottleCase(testDescription: "checked 23 h 59 m ago", checkOnLaunch: true, lastCheckOffset: -86_340, launchFetches: false),
            ThrottleCase(testDescription: "checked exactly 24 h ago", checkOnLaunch: true, lastCheckOffset: -86_400, launchFetches: true),
            ThrottleCase(testDescription: "checked 3 days ago", checkOnLaunch: true, lastCheckOffset: -259_200, launchFetches: true),
            ThrottleCase(testDescription: "stored date in the future", checkOnLaunch: true, lastCheckOffset: 7_200, launchFetches: true),
            ThrottleCase(testDescription: "launch checks off, never checked", checkOnLaunch: false, lastCheckOffset: nil, launchFetches: false),
            ThrottleCase(testDescription: "launch checks off, stale", checkOnLaunch: false, lastCheckOffset: -259_200, launchFetches: false)
        ]

        @Test("Launch check respects the preference and the persisted 24-hour throttle", arguments: throttleCases)
        func launchThrottle(_ testCase: ThrottleCase) async throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let clock = TestClock()
            let storedDate = testCase.lastCheckOffset.map { clock.now().addingTimeInterval($0) }
            scratch.defaults.set(testCase.checkOnLaunch, forKey: UserDefaultsKey.checkForAppUpdatesOnLaunch)
            if let storedDate {
                scratch.defaults.set(storedDate, forKey: UserDefaultsKey.lastAppUpdateCheckDate)
            }
            let transport = AppUpdateStubTransport()
            let vm = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: transport)

            await vm.checkForAppUpdatesIfNeeded()

            let persisted = scratch.defaults.object(forKey: UserDefaultsKey.lastAppUpdateCheckDate) as? Date
            if testCase.launchFetches {
                #expect(transport.requestCount == 1)
                #expect(persisted == clock.now())
                #expect(vm.lastAppUpdateCheckDate == clock.now())
                let update = try #require(vm.availableAppUpdate)
                #expect(update.versionString == "1.2.0")
                #expect(vm.appUpdateStatus == .updateAvailable(update))
            } else {
                #expect(transport.requestCount == 0)
                #expect(persisted == storedDate)
                #expect(vm.appUpdateStatus == .idle)
                #expect(vm.availableAppUpdate == nil)
            }
            #expect(!vm.isCheckingForAppUpdates)
        }

        @Test("Manual check bypasses the throttle and the launch preference", arguments: throttleCases)
        func manualBypass(_ testCase: ThrottleCase) async throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let clock = TestClock()
            scratch.defaults.set(testCase.checkOnLaunch, forKey: UserDefaultsKey.checkForAppUpdatesOnLaunch)
            if let offset = testCase.lastCheckOffset {
                scratch.defaults.set(clock.now().addingTimeInterval(offset), forKey: UserDefaultsKey.lastAppUpdateCheckDate)
            }
            let transport = AppUpdateStubTransport()
            let vm = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: transport)

            await vm.checkForAppUpdates(manual: true)

            #expect(transport.requestCount == 1)
            #expect(scratch.defaults.object(forKey: UserDefaultsKey.lastAppUpdateCheckDate) as? Date == clock.now())
            #expect(vm.availableAppUpdate?.versionString == "1.2.0")
        }

        @Test("A successful check re-arms the throttle across launches; a failed one does not")
        func throttleReArmsAfterSuccessOnly() async throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let clock = TestClock()

            let failing = AppUpdateStubTransport(statusCode: 503)
            let failedVM = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: failing)
            await failedVM.checkForAppUpdatesIfNeeded()
            #expect(failing.requestCount == 1)
            #expect(failedVM.appUpdateCheckError != nil)
            #expect(failedVM.lastAppUpdateCheckDate == nil)
            #expect(!failedVM.shouldShowAppUpdateBanner)

            let transport = AppUpdateStubTransport()
            let vm = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: transport)
            await vm.checkForAppUpdatesIfNeeded()
            await vm.checkForAppUpdatesIfNeeded()
            #expect(transport.requestCount == 1)

            clock.advance(by: 12 * 3_600)
            let relaunched = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: transport)
            await relaunched.checkForAppUpdatesIfNeeded()
            #expect(transport.requestCount == 1)

            clock.advance(by: 12 * 3_600)
            await relaunched.checkForAppUpdatesIfNeeded()
            #expect(transport.requestCount == 2)
        }

        struct BannerCase: Sendable, CustomTestStringConvertible {
            let testDescription: String
            let dismissedVersion: String?
            let latestTag: String
            let showsBanner: Bool
        }

        @Test("Banner honors the stored dismissed version; newer releases re-show it", arguments: [
            BannerCase(testDescription: "nothing dismissed", dismissedVersion: nil, latestTag: "v1.2.0", showsBanner: true),
            BannerCase(testDescription: "same version dismissed", dismissedVersion: "1.2.0", latestTag: "v1.2.0", showsBanner: false),
            BannerCase(testDescription: "same version, trailing zero", dismissedVersion: "1.2", latestTag: "v1.2.0", showsBanner: false),
            BannerCase(testDescription: "patch release after dismissal", dismissedVersion: "1.2.0", latestTag: "v1.2.1", showsBanner: true),
            BannerCase(testDescription: "minor release after dismissal", dismissedVersion: "1.2.0", latestTag: "v1.3.0", showsBanner: true),
            BannerCase(testDescription: "older than dismissed", dismissedVersion: "1.2.0", latestTag: "v1.1.5", showsBanner: false),
            BannerCase(testDescription: "unparsable stored value", dismissedVersion: "garbage", latestTag: "v1.2.0", showsBanner: true),
            BannerCase(testDescription: "already up to date", dismissedVersion: nil, latestTag: "v1.1.0", showsBanner: false)
        ])
        func bannerVisibility(_ testCase: BannerCase) async throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            if let dismissed = testCase.dismissedVersion {
                scratch.defaults.set(dismissed, forKey: UserDefaultsKey.dismissedAppUpdateVersion)
            }
            let transport = AppUpdateStubTransport(body: AppUpdateFixtures.releaseJSON(tag: testCase.latestTag))
            let vm = Self.makeViewModel(defaults: scratch.defaults, clock: TestClock(), transport: transport)

            await vm.checkForAppUpdates(manual: true)

            #expect(vm.shouldShowAppUpdateBanner == testCase.showsBanner)
        }

        @Test("Dismissing hides that version across launches until a newer release appears")
        func dismissPersistsPerVersion() async throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let clock = TestClock()

            let vm = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: AppUpdateStubTransport())
            await vm.checkForAppUpdates(manual: true)
            #expect(vm.shouldShowAppUpdateBanner)
            #expect(vm.currentAppVersion == "1.1.0")

            vm.dismissAppUpdateBanner()
            #expect(!vm.shouldShowAppUpdateBanner)
            #expect(vm.dismissedAppUpdateVersion == "1.2.0")
            #expect(scratch.defaults.string(forKey: UserDefaultsKey.dismissedAppUpdateVersion) == "1.2.0")
            // The update is still reported (e.g. in Settings); only the banner is hidden.
            #expect(vm.availableAppUpdate?.versionString == "1.2.0")

            let sameRelease = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: AppUpdateStubTransport())
            await sameRelease.checkForAppUpdates(manual: true)
            #expect(!sameRelease.shouldShowAppUpdateBanner)

            let newer = AppUpdateStubTransport(body: AppUpdateFixtures.releaseJSON(
                tag: "v1.3.0",
                htmlURL: "https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.3.0"
            ))
            let newerRelease = Self.makeViewModel(defaults: scratch.defaults, clock: clock, transport: newer)
            await newerRelease.checkForAppUpdates(manual: true)
            #expect(newerRelease.shouldShowAppUpdateBanner)
            #expect(newerRelease.availableAppUpdate?.releaseURL.absoluteString == "https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.3.0")
        }

        @Test("Untrusted release URLs surface as errors and never as an available update")
        func untrustedReleaseURLFails() async throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let transport = AppUpdateStubTransport(body: AppUpdateFixtures.releaseJSON(
                tag: "v9.0.0",
                htmlURL: "https://evil.example/MobiusGT/Re.Inviska/releases/tag/v9.0.0"
            ))
            let vm = Self.makeViewModel(defaults: scratch.defaults, clock: TestClock(), transport: transport)

            await vm.checkForAppUpdates(manual: true)

            #expect(vm.availableAppUpdate == nil)
            #expect(!vm.shouldShowAppUpdateBanner)
            #expect(vm.appUpdateCheckError != nil)
            #expect(scratch.defaults.object(forKey: UserDefaultsKey.lastAppUpdateCheckDate) == nil)
        }
    }

    // MARK: Copyable mkvextract command

    @Suite("v1.1.0 copyable mkvextract command")
    @MainActor
    struct CopyableCommand {
        static let mkvextractPath = "/opt/homebrew/bin/mkvextract"

        static func makeViewModel(defaults: UserDefaults, mkvextract: Bool = true) -> AppViewModel {
            let vm = AppViewModel(userDefaults: defaults)
            vm.toolDiscovery = ToolDiscoveryResult(
                mkvmergeURL: URL(fileURLWithPath: "/opt/homebrew/bin/mkvmerge"),
                mkvextractURL: mkvextract ? URL(fileURLWithPath: mkvextractPath) : nil,
                source: .homebrew,
                installedVersion: "99.0"
            )
            return vm
        }

        struct CommandCase: Sendable, CustomTestStringConvertible {
            let testDescription: String
            let sourcePath: String
            let expected: String
        }

        @Test("Returns the exact shell-escaped command for checked items", arguments: [
            CommandCase(
                testDescription: "shell-safe path stays bare",
                sourcePath: "/Volumes/ReInviskaTest-Missing/Show/Episode_01.mkv",
                expected: "/opt/homebrew/bin/mkvextract /Volumes/ReInviskaTest-Missing/Show/Episode_01.mkv --gui-mode "
                    + "tracks 2:/Volumes/ReInviskaTest-Missing/Show/Episode_01_track2.eng.srt"
            ),
            CommandCase(
                testDescription: "spaces and apostrophe",
                sourcePath: "/Volumes/ReInviskaTest-Missing/It's Showtime/Episode 1.mkv",
                expected: #"/opt/homebrew/bin/mkvextract '/Volumes/ReInviskaTest-Missing/It'\''s Showtime/Episode 1.mkv' --gui-mode "#
                    + #"tracks '2:/Volumes/ReInviskaTest-Missing/It'\''s Showtime/Episode 1_track2.eng.srt'"#
            ),
            CommandCase(
                testDescription: "command substitution and globs stay literal",
                sourcePath: "/Volumes/ReInviskaTest-Missing/$(touch pwned) `id` *.mkv",
                expected: "/opt/homebrew/bin/mkvextract '/Volumes/ReInviskaTest-Missing/$(touch pwned) `id` *.mkv' --gui-mode "
                    + "tracks '2:/Volumes/ReInviskaTest-Missing/$(touch pwned) `id` *_track2.eng.srt'"
            )
        ])
        func escapedCommand(_ testCase: CommandCase) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = Self.makeViewModel(defaults: scratch.defaults)
            let file = MKVFile(
                url: URL(fileURLWithPath: testCase.sourcePath),
                tracks: [
                    TrackFixtures.video(0),
                    TrackFixtures.subtitles(2, 1, "eng", isSelected: true)
                ]
            )
            vm.files = [file]

            let command = try #require(vm.copyableCommand(for: file.id))
            #expect(command == testCase.expected)
        }

        @Test("Honors current preferences and the chosen output folder")
        func followsPreferences() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = Self.makeViewModel(defaults: scratch.defaults)
            vm.outputDirectoryPath = "/Volumes/ReInviskaTest-Missing/Out Dir"
            vm.preferences.filenameStyle = .mediaServer
            vm.preferences.createSubfolderPerFile = true
            let file = MKVFile(
                url: URL(fileURLWithPath: "/Volumes/ReInviskaTest-Missing/Show/Episode_01.mkv"),
                tracks: [TrackFixtures.subtitles(3, 1, "eng", isForced: true, isSelected: true)]
            )
            vm.files = [file]

            #expect(vm.copyableCommand(for: file.id) == "/opt/homebrew/bin/mkvextract /Volumes/ReInviskaTest-Missing/Show/Episode_01.mkv "
                + "--gui-mode tracks '3:/Volumes/ReInviskaTest-Missing/Out Dir/Episode_01/Episode_01.eng.forced.srt'")
        }

        enum NilReason: String, Sendable, CaseIterable, CustomTestStringConvertible {
            case nothingChecked
            case mkvextractUnavailable
            case unknownFile
            var testDescription: String { rawValue }
        }

        @Test("Returns nil when there is nothing to run", arguments: NilReason.allCases)
        func nilWhenNothingToRun(_ reason: NilReason) throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = Self.makeViewModel(defaults: scratch.defaults, mkvextract: reason != .mkvextractUnavailable)
            let file = MKVFile(
                url: URL(fileURLWithPath: "/Volumes/ReInviskaTest-Missing/Show/Episode_01.mkv"),
                tracks: [TrackFixtures.subtitles(2, 1, "eng", isSelected: reason != .nothingChecked)],
                chaptersCount: 4,
                hasTags: true
            )
            vm.files = [file]

            let queriedID = reason == .unknownFile ? UUID() : file.id
            #expect(vm.copyableCommand(for: queriedID) == nil)
        }
    }

    // MARK: - v1.2.0 Wave 2A: Expanded Batch Extract Rows (Flags, Codecs, Track-Name Match)

    @Suite("v1.2.0 expanded Batch Extract rows (flags, codecs & track-name match)")
    @MainActor
    struct ExpandedBatchExtract {
        @Test("Surfaces SDH, Commentary, and Original flag rows scoped by track type and syncs tri-state in one assignment")
        func expandedFlagRows() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(userDefaults: scratch.defaults)

            let fileA = MKVFile(
                url: URL(fileURLWithPath: "/Videos/Film_A.mkv"),
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC"),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "TrueHD", codecID: "A_TRUEHD", language: "jpn", isDefault: true, isOriginal: true),
                    MKVTrack(id: 2, type: .audio, typeIndex: 2, codec: "AAC", codecID: "A_AAC", language: "eng", isCommentary: true),
                    MKVTrack(id: 3, type: .subtitles, typeIndex: 1, codec: "SubRip/SRT", codecID: "S_TEXT/UTF8", language: "eng", isHearingImpaired: true)
                ]
            )
            let fileB = MKVFile(
                url: URL(fileURLWithPath: "/Videos/Film_B.mkv"),
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC"),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "FLAC", codecID: "A_FLAC", language: "jpn", isOriginal: true),
                    MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS", language: "eng", isHearingImpaired: true),
                    MKVTrack(id: 3, type: .subtitles, typeIndex: 2, codec: "ASS", codecID: "S_TEXT/ASS", language: "eng", isCommentary: true)
                ]
            )
            vm.files = [fileA, fileB]

            let titles = vm.batchLanguageFlagItems.map(\.title)
            #expect(titles == [
                "Audio: eng",
                "Audio: jpn",
                "Subtitles: eng",
                "Default Audio",
                "SDH Subtitles",
                "Commentary Audio",
                "Commentary Subtitles",
                "Original Audio"
            ])

            let beforeToggle = vm.filesMutationCount
            vm.toggleBatchLanguageFlagItem(.hearingImpaired(type: .subtitles))
            #expect(vm.filesMutationCount - beforeToggle == 1)
            #expect(vm.selectionState(for: .hearingImpaired(type: .subtitles)) == .on)
            #expect(vm.files[0].tracks[3].isSelected == true)
            #expect(vm.files[1].tracks[2].isSelected == true)
            #expect(vm.files[1].tracks[3].isSelected == false)

            // Unchecking one SDH track turns SDH Subtitles mixed
            vm.setTrackSelected(fileID: fileA.id, trackID: 3, isSelected: false)
            #expect(vm.selectionState(for: .hearingImpaired(type: .subtitles)) == .mixed)

            // Original Audio toggles both Japanese original tracks across files in one assignment
            let beforeOriginal = vm.filesMutationCount
            vm.toggleBatchLanguageFlagItem(.original(type: .audio))
            #expect(vm.filesMutationCount - beforeOriginal == 1)
            #expect(vm.selectionState(for: .original(type: .audio)) == .on)
            #expect(vm.selectionState(for: .language(type: .audio, code: "jpn")) == .on)
        }

        @Test("Groups codec rows by (trackType, normalizedCodecLabel), toggles in one assignment, and skips recompute on expand/collapse")
        func codecRows() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(userDefaults: scratch.defaults)

            let fileA = MKVFile(
                url: URL(fileURLWithPath: "/Videos/Ep1.mkv"),
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC/H.265/MPEG-H", codecID: "V_MPEGH/ISO/HEVC"),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "TrueHD Atmos", codecID: "A_TRUEHD", language: "eng"),
                    MKVTrack(id: 2, type: .audio, typeIndex: 2, codec: "FLAC", codecID: "A_FLAC", language: "jpn"),
                    MKVTrack(id: 3, type: .subtitles, typeIndex: 1, codec: "HDMV PGS", codecID: "S_HDMV/PGS", language: "eng"),
                    MKVTrack(id: 4, type: .subtitles, typeIndex: 2, codec: "SubStationAlpha", codecID: "S_TEXT/ASS", language: "eng")
                ]
            )
            let fileB = MKVFile(
                url: URL(fileURLWithPath: "/Videos/Ep2.mkv"),
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC"),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "FLAC", codecID: "A_FLAC", language: "jpn"),
                    MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_ASS", language: "eng")
                ]
            )
            vm.files = [fileA, fileB]

            #expect(vm.batchCodecItems.map(\.title) == [
                "Video: HEVC",
                "Audio: FLAC",
                "Audio: TrueHD",
                "Subtitles: ASS",
                "Subtitles: PGS"
            ])

            // Toggle Subtitles: ASS selects both S_TEXT/ASS and S_ASS in one assignment
            let assKey = BatchCodecKey(type: .subtitles, codecLabel: "ASS")
            let before = vm.filesMutationCount
            vm.toggleBatchCodecItem(assKey)
            #expect(vm.filesMutationCount - before == 1)
            #expect(vm.selectionState(for: assKey) == .on)
            #expect(vm.files[0].tracks[4].isSelected == true)
            #expect(vm.files[1].tracks[2].isSelected == true)
            #expect(vm.files[0].tracks[3].isSelected == false)

            // Unmatched codec key is a no-op
            let beforeNoop = vm.filesMutationCount
            vm.toggleBatchCodecItem(BatchCodecKey(type: .audio, codecLabel: "Opus"))
            #expect(vm.filesMutationCount == beforeNoop)

            // Expand/collapse skips batchCodecItems recompute
            let codecsBefore = vm.batchCodecItems
            let codecsChanged = OSAllocatedUnfairLock(initialState: false)
            withObservationTracking {
                _ = vm.batchCodecItems
            } onChange: {
                codecsChanged.withLock { $0 = true }
            }
            vm.collapseAll()
            vm.expandAll()
            #expect(codecsChanged.withLock { $0 } == false)
            #expect(vm.batchCodecItems == codecsBefore)
        }

        @Test("Track-name match predicate & toggle handle substring, regex, invalid regex, blank queries, and single-assignment updates")
        func trackNameMatchHelpers() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(userDefaults: scratch.defaults)

            vm.files = [
                MKVFile(
                    url: URL(fileURLWithPath: "/Videos/Ep1.mkv"),
                    tracks: [
                        MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "AAC", codecID: "A_AAC", trackName: "Director Commentary"),
                        MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS", trackName: "Signs & Songs"),
                        MKVTrack(id: 3, type: .subtitles, typeIndex: 2, codec: "ASS", codecID: "S_TEXT/ASS", trackName: "Full Dialogue")
                    ]
                ),
                MKVFile(
                    url: URL(fileURLWithPath: "/Videos/Ep2.mkv"),
                    tracks: [
                        MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_TEXT/ASS", trackName: "English Signs"),
                        MKVTrack(id: 2, type: .subtitles, typeIndex: 2, codec: "ASS", codecID: "S_TEXT/ASS", trackName: nil)
                    ]
                )
            ]

            #expect(vm.matchingTrackCount(forNameQuery: "signs") == 2)
            #expect(vm.selectionState(matchingTrackName: "signs") == .off)

            // Single-assignment toggle on case-insensitive substring
            let before = vm.filesMutationCount
            vm.toggleTracks(matchingName: "SIGNS")
            #expect(vm.filesMutationCount - before == 1)
            #expect(vm.selectionState(matchingTrackName: "signs") == .on)
            #expect(vm.files[0].tracks[1].isSelected == true)
            #expect(vm.files[1].tracks[0].isSelected == true)
            #expect(vm.files[0].tracks[2].isSelected == false)

            // Regex query across track names
            #expect(vm.matchingTrackCount(forNameQuery: "commentary|dialogue", isRegex: true) == 2)
            let beforeRegex = vm.filesMutationCount
            vm.toggleTracks(matchingName: "commentary|dialogue", isRegex: true)
            #expect(vm.filesMutationCount - beforeRegex == 1)
            #expect(vm.files[0].tracks[0].isSelected == true)
            #expect(vm.files[0].tracks[2].isSelected == true)

            // Scoped by trackType
            #expect(vm.matchingTrackCount(forNameQuery: "commentary|dialogue", isRegex: true, trackType: .audio) == 1)

            // Blank query and invalid regex are safe no-ops
            let beforeUnsafe = vm.filesMutationCount
            #expect(vm.matchingTrackCount(forNameQuery: "   ", trackType: .subtitles) == 0)
            #expect(vm.selectionState(matchingTrackName: "   ", trackType: .subtitles) == .off)
            vm.toggleTracks(matchingName: "   ", trackType: .subtitles)
            vm.toggleTracks(matchingName: "[invalid", isRegex: true)
            #expect(vm.filesMutationCount == beforeUnsafe)
        }
    }

    // MARK: - v1.2.0 Wave 2A: Selection Presets Lifecycle & Auto-Apply

    @Suite("v1.2.0 Selection Presets persistence, application & inspection auto-apply")
    @MainActor
    struct SelectionPresetsWorkflow {
        @Test("Save, update, delete, apply, and persist SelectionPresets with single-assignment batching")
        func presetCRUDAndApply() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(userDefaults: scratch.defaults)

            var preset = SelectionPreset(
                name: "English Subs + Fonts",
                rules: [SelectionRule(trackType: .subtitles, language: "en")],
                selectAttachments: true,
                selectChapters: true,
                selectTags: false
            )
            vm.saveSelectionPreset(preset)
            #expect(vm.preferences.savedSelectionPresets == [preset])

            // Update existing preset in place by ID
            preset.name = "English ASS + Fonts"
            preset.rules = [SelectionRule(trackType: .subtitles, language: "en", codecQuery: "ASS")]
            vm.saveSelectionPreset(preset)
            #expect(vm.preferences.savedSelectionPresets.count == 1)
            #expect(vm.preferences.savedSelectionPresets[0].name == "English ASS + Fonts")

            // Auto-apply ID persists and reloads across instances
            vm.setAutoApplySelectionPreset(id: preset.id)
            #expect(vm.preferences.autoApplySelectionPresetID == preset.id)
            #expect(vm.activeAutoApplySelectionPreset == preset)

            let reloaded = AppViewModel(userDefaults: scratch.defaults)
            #expect(reloaded.preferences.savedSelectionPresets == [preset])
            #expect(reloaded.preferences.autoApplySelectionPresetID == preset.id)
            #expect(reloaded.activeAutoApplySelectionPreset == preset)

            // Apply preset across loaded files in one files assignment
            vm.files = [
                MKVFile(
                    url: URL(fileURLWithPath: "/Videos/Ep1.mkv"),
                    tracks: [
                        MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC", isSelected: true),
                        MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "SubStationAlpha", codecID: "S_TEXT/ASS", language: "eng"),
                        MKVTrack(id: 2, type: .subtitles, typeIndex: 2, codec: "HDMV PGS", codecID: "S_HDMV/PGS", language: "eng")
                    ],
                    chaptersCount: 4,
                    hasTags: true,
                    attachments: [MKVAttachment(id: 1, fileName: "Font.ttf")],
                    extractTags: true
                ),
                MKVFile(
                    url: URL(fileURLWithPath: "/Videos/Ep2.mkv"),
                    tracks: [
                        MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "ASS", codecID: "S_ASS", language: "eng")
                    ],
                    chaptersCount: 0,
                    hasTags: false
                )
            ]

            let beforeApply = vm.filesMutationCount
            vm.applySelectionPreset(preset)
            #expect(vm.filesMutationCount - beforeApply == 1)
            #expect(vm.files[0].tracks.map(\.isSelected) == [false, true, false])
            #expect(vm.files[0].attachments[0].isSelected == true)
            #expect(vm.files[0].extractChapters == true)
            #expect(vm.files[0].extractTags == false)
            #expect(vm.files[1].tracks.map(\.isSelected) == [true])
            #expect(vm.files[1].extractChapters == false)
            #expect(vm.selectionState(for: BatchCodecKey(type: .subtitles, codecLabel: "ASS")) == .on)

            // Setting auto-apply to an unknown UUID clears it to nil
            vm.setAutoApplySelectionPreset(id: UUID())
            #expect(vm.preferences.autoApplySelectionPresetID == nil)

            // Deleting the active auto-apply preset clears autoApplySelectionPresetID
            vm.setAutoApplySelectionPreset(id: preset.id)
            vm.deleteSelectionPreset(id: preset.id)
            #expect(vm.preferences.savedSelectionPresets.isEmpty)
            #expect(vm.preferences.autoApplySelectionPresetID == nil)
            #expect(vm.activeAutoApplySelectionPreset == nil)
        }

        @Test("Auto-applies configured preset when newly inspected files are added, and preserves v1.1 default when nil or missing")
        func autoApplyOnFileInspection() async throws {
            let fm = FileManager.default
            let tempDir = fm.temporaryDirectory.appendingPathComponent("reinviska-preset-auto-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: tempDir) }

            let mockMerge = tempDir.appendingPathComponent("mock-mkvmerge")
            let mergeScript = """
            #!/bin/sh
            cat <<'JSON'
            {
              "container": { "recognized": true, "supported": true, "type": "Matroska" },
              "tracks": [
                { "id": 0, "type": "video", "codec": "HEVC", "properties": { "codec_id": "V_MPEGH/ISO/HEVC", "language": "und" } },
                { "id": 1, "type": "audio", "codec": "FLAC", "properties": { "codec_id": "A_FLAC", "language": "jpn", "flag_original": true } },
                { "id": 2, "type": "subtitles", "codec": "SubStationAlpha", "properties": { "codec_id": "S_TEXT/ASS", "language": "eng", "track_name": "Signs & Songs", "forced_track": true } }
              ],
              "attachments": [
                { "id": 1, "file_name": "Font.ttf", "content_type": "font/ttf", "size": 1024 }
              ],
              "chapters": [{ "num_entries": 6 }]
            }
            JSON
            """
            try mergeScript.write(to: mockMerge, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockMerge.path)

            let file1 = tempDir.appendingPathComponent("Ep_01.mkv")
            let file2 = tempDir.appendingPathComponent("Ep_02.mkv")
            let file3 = tempDir.appendingPathComponent("Ep_03.mkv")
            for url in [file1, file2, file3] {
                try Data("dummy".utf8).write(to: url)
            }

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.toolDiscovery = ToolDiscoveryResult(
                mkvmergeURL: mockMerge,
                mkvextractURL: URL(fileURLWithPath: "/usr/local/bin/mkvextract"),
                source: .customDirectory,
                installedVersion: "99.0"
            )

            // 1. Default (autoApplySelectionPresetID == nil) leaves new files unchecked (v1.1 behavior)
            await vm.addURLs([file1])
            #expect(vm.files.count == 1)
            #expect(vm.files[0].tracks.allSatisfy { !$0.isSelected })
            #expect(vm.files[0].attachments.allSatisfy { !$0.isSelected })
            #expect(vm.files[0].extractChapters == false)

            // 2. Stale autoApplySelectionPresetID (pointing to a missing preset) also preserves v1.1 default
            vm.preferences.autoApplySelectionPresetID = UUID()
            await vm.addURLs([file2])
            #expect(vm.files.count == 2)
            let ep2 = try #require(vm.files.first { $0.fileName == "Ep_02.mkv" })
            #expect(ep2.tracks.allSatisfy { !$0.isSelected })

            // 3. With a saved auto-apply preset, newly inspected files get matched tracks + attachments + chapters selected
            // while previously loaded files keep their existing checkbox state untouched.
            let animePreset = SelectionPreset(
                name: "JP Original + Forced ASS + Fonts",
                rules: [
                    SelectionRule(trackType: .audio, language: "ja", requiredFlags: [.original]),
                    SelectionRule(trackType: .subtitles, language: "en", requiredFlags: [.forced], codecQuery: "ASS")
                ],
                selectAttachments: true,
                selectChapters: true,
                selectTags: false
            )
            vm.saveSelectionPreset(animePreset)
            vm.setAutoApplySelectionPreset(id: animePreset.id)

            await vm.addURLs([file3])
            #expect(vm.files.count == 3)
            let ep1After = try #require(vm.files.first { $0.fileName == "Ep_01.mkv" })
            let ep3After = try #require(vm.files.first { $0.fileName == "Ep_03.mkv" })

            // Existing Ep_01 untouched
            #expect(ep1After.tracks.allSatisfy { !$0.isSelected })
            // Newly inspected Ep_03 had preset auto-applied
            #expect(ep3After.tracks.map(\.isSelected) == [false, true, true])
            #expect(ep3After.attachments.map(\.isSelected) == [true])
            #expect(ep3After.extractChapters == true)
            #expect(vm.hasAnyCheckedItem == true)
        }
    }

    // MARK: - v1.2.0 Wave 3A: Preferences, Pre-Flight, Concurrency, Retry, Log, Relaunch, Drag & AppIntents

    @Suite("v1.2.0 Wave 3A preferences persistence & migration")
    @MainActor
    struct Wave3PreferencesPersistence {
        @Test("Persists and reloads all Wave 3A preferences, clamps delay 2...30, and migrates v1.1/v1.2 defaults safely")
        func wave3PersistenceAndMigration() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let defaults = scratch.defaults

            // 1. Legacy v1.1/v1.2 install with no Wave 3 keys + invalid raw progressBarStyle.
            defaults.set(false, forKey: UserDefaultsKey.autoExpandFiles)
            defaults.set(FilenameStyle.mediaServer.rawValue, forKey: UserDefaultsKey.filenameStyle)
            defaults.set(true, forKey: UserDefaultsKey.deduplicateBatchFonts)
            defaults.set("holographic", forKey: UserDefaultsKey.progressBarStyle)

            let migrated = ExtractionPreferences.load(from: defaults)
            #expect(migrated.autoExpandFiles == false)
            #expect(migrated.filenameStyle == .mediaServer)
            #expect(migrated.deduplicateBatchFonts == true)
            #expect(migrated.progressBarStyle == .modern)
            #expect(migrated.modernProgressManualDismissOnly == false)
            #expect(migrated.modernProgressDismissAfterDelay == true)
            #expect(migrated.modernProgressDismissDelaySeconds == 10)
            #expect(migrated.modernProgressDismissOnClickOutside == false)
            #expect(migrated.modernProgressDismissOnAddFiles == true)
            #expect(migrated.allowConcurrentSSDExtraction == true)
            #expect(migrated.restoreFileListAtRelaunch == false)
            #expect(migrated.sendCompletionNotification == false)

            // 2. Round-trip custom Wave 3 values through AppViewModel, UserDefaults, and Codable.
            let vm = AppViewModel(userDefaults: defaults)
            vm.preferences = ExtractionPreferences(
                progressBarStyle: .classic,
                modernProgressManualDismissOnly: true,
                modernProgressDismissAfterDelay: false,
                modernProgressDismissDelaySeconds: 99, // clamps to 30
                modernProgressDismissOnClickOutside: true,
                modernProgressDismissOnAddFiles: false,
                allowConcurrentSSDExtraction: false,
                restoreFileListAtRelaunch: true,
                sendCompletionNotification: true
            )

            #expect(vm.preferences.modernProgressDismissDelaySeconds == 30)
            let reloaded = AppViewModel(userDefaults: defaults)
            #expect(reloaded.preferences == vm.preferences)

            // Out-of-range low delay in defaults clamps to 2.
            defaults.set(0, forKey: UserDefaultsKey.modernProgressDismissDelaySeconds)
            #expect(ExtractionPreferences.load(from: defaults).modernProgressDismissDelaySeconds == 2)

            // Lenient JSON Codable decoding for legacy payloads missing Wave 3 fields.
            let legacyJSON = Data(#"{"filenameStyle":"mediaServer","deduplicateBatchFonts":true}"#.utf8)
            let decoded = try JSONDecoder().decode(ExtractionPreferences.self, from: legacyJSON)
            #expect(decoded.filenameStyle == .mediaServer)
            #expect(decoded.deduplicateBatchFonts == true)
            #expect(decoded.progressBarStyle == .modern)
            #expect(decoded.modernProgressDismissDelaySeconds == 10)
            #expect(decoded.sendCompletionNotification == false)
        }
    }

    @Suite("v1.2.0 Wave 3A byte-weighted progress, ETA & pre-flight summary")
    @MainActor
    struct PreFlightAndByteWeightedProgress {
        private struct AlwaysLocalSSD: VolumeLocalityChecking {
            func volumeCharacteristics(for url: URL) -> VolumeCharacteristics? {
                VolumeCharacteristics(isLocal: true, isInternal: true)
            }
        }

        @Test("Pre-flight summary computes bytes with track/attachment/fileSize/1-byte fallbacks, collisions, and low-space warnings")
        func preFlightSummaryAndDiskSpaceWarning() throws {
            let fm = FileManager.default
            let work = fm.temporaryDirectory.appendingPathComponent("reinviska-preflight-\(UUID().uuidString)", isDirectory: true)
            let outDir = work.appendingPathComponent("out", isDirectory: true)
            try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: work) }

            let fileAURL = work.appendingPathComponent("MovieA.mkv")
            let fileBURL = work.appendingPathComponent("MovieB.mkv")
            try Data(repeating: 0xAA, count: 4_096).write(to: fileAURL)
            try Data(repeating: 0xBB, count: 8_192).write(to: fileBURL)

            // Pre-create one colliding output on disk.
            try Data("existing".utf8).write(to: outDir.appendingPathComponent("MovieA_track1.eng.srt"))

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }

            // Simulate tight disk space: only 500,000 bytes free.
            let storage = VolumeStorageService(
                localityChecker: AlwaysLocalSSD(),
                availableDiskBytesProvider: { _ in 500_000 }
            )
            let vm = AppViewModel(
                userDefaults: scratch.defaults,
                volumeStorageService: storage
            )
            vm.outputDirectoryPath = outDir.path

            let fileA = MKVFile(
                url: fileAURL,
                tracks: [
                    MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", language: "eng", tagNumberOfBytes: 400_000, isSelected: true)
                ],
                attachments: [
                    MKVAttachment(id: 1, fileName: "Font.ttf", size: 200_000, isSelected: true)
                ]
            )
            // fileB has no tagNumberOfBytes -> falls back to on-disk fileSize (8_192).
            let fileB = MKVFile(
                url: fileBURL,
                tracks: [
                    MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", language: "eng", tagNumberOfBytes: nil, isSelected: true)
                ]
            )
            // fileC has neither tag bytes nor an on-disk file -> falls back to safe 1-byte floor.
            let fileC = MKVFile(
                url: work.appendingPathComponent("MissingSize.mkv"),
                tracks: [
                    MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", language: "eng", tagNumberOfBytes: nil, isSelected: true)
                ]
            )

            vm.files = [fileA, fileB, fileC]

            let summary = vm.preFlightSummary
            #expect(summary.fileCount == 3)
            #expect(summary.outputCount == 4)
            #expect(summary.estimatedBytes == 400_000 + 200_000 + 8_192 + 1)
            #expect(summary.collisionCount == 1)
            #expect(summary.collisionPolicy == .autoRename)
            #expect(summary.availableDiskBytes == 500_000)
            #expect(summary.hasInsufficientDiskSpace == true)
            #expect(summary.formattedSummary.contains("3 files"))
            #expect(summary.formattedSummary.contains("4 outputs"))
            #expect(summary.formattedSummary.contains("1 collision -> Auto-rename"))

            // Changing collision policy to .skip updates preFlightSummary immediately.
            vm.preferences.existingFileBehavior = .skip
            #expect(vm.preFlightSummary.collisionPolicy == .skip)
            #expect(vm.preFlightSummary.outputCount == 3)
            #expect(vm.preFlightSummary.collisionCount == 1)
            #expect(vm.preFlightSummary.formattedSummary.contains("1 collision -> Skip"))
        }

        @Test("Overall progress is byte-weighted and ETA smooths once elapsed >= 1.0s and resets on completion")
        func byteWeightedProgressAndSmoothedETA() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let clock = TestClock()
            let vm = AppViewModel(
                userDefaults: scratch.defaults,
                now: { clock.now() }
            )

            let smallID = UUID()
            let largeID = UUID()
            vm.configureProgressSessionForTesting(
                weights: [smallID: 100_000_000, largeID: 900_000_000],
                startedAt: clock.now()
            )

            // At 0% progress -> ETA nil.
            #expect(vm.overallBatchProgress == 0.0)
            #expect(vm.estimatedTimeRemaining == nil)

            // Small file (10% of total bytes) completes at t = 0.5s (< 1.0s) -> overall = 0.10, ETA still nil.
            clock.advance(by: 0.5)
            vm.updateWorkerProgress(fileID: smallID, fraction: 1.0)
            #expect(abs(vm.overallBatchProgress - 0.10) < 0.0001)
            #expect(vm.estimatedTimeRemaining == nil)

            // At t = 2.0s, large file hits 11.111...% -> total progress = 0.20 -> raw ETA = 2.0 * (0.8 / 0.2) = 8.0s.
            clock.advance(by: 1.5)
            vm.updateWorkerProgress(fileID: largeID, fraction: 1.0 / 9.0)
            #expect(abs(vm.overallBatchProgress - 0.20) < 0.0001)
            let eta1 = try #require(vm.estimatedTimeRemaining)
            #expect(abs(eta1 - 8.0) < 0.05)

            // At t = 4.0s, large file hits 4/9 -> total progress = 0.50 -> raw ETA = 4.0s -> EMA (0.3*4 + 0.7*8) = 6.8s.
            clock.advance(by: 2.0)
            vm.updateWorkerProgress(fileID: largeID, fraction: 4.0 / 9.0)
            #expect(abs(vm.overallBatchProgress - 0.50) < 0.0001)
            let eta2 = try #require(vm.estimatedTimeRemaining)
            #expect(abs(eta2 - 6.8) < 0.05)

            // At 100% -> ETA clears to nil.
            clock.advance(by: 1.0)
            vm.updateWorkerProgress(fileID: largeID, fraction: 1.0)
            #expect(abs(vm.overallBatchProgress - 1.0) < 0.0001)
            #expect(vm.estimatedTimeRemaining == nil)
        }

        @Test("Absurd size tags hide the ETA until it is meaningful")
        func absurdSizeTagsHideETA() throws {
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let clock = TestClock()
            let vm = AppViewModel(userDefaults: scratch.defaults, now: { clock.now() })
            let tiny = UUID(), huge = UUID()
            vm.configureProgressSessionForTesting(weights: [tiny: 1, huge: .max - 1], startedAt: clock.now())

            clock.advance(by: 10)
            vm.updateWorkerProgress(fileID: tiny, fraction: 1)
            #expect(vm.overallBatchProgress > 0)
            #expect(vm.estimatedTimeRemaining == nil)

            vm.updateWorkerProgress(fileID: huge, fraction: 0.5)
            #expect(abs(try #require(vm.estimatedTimeRemaining) - 10) < 0.05)
        }

        @Test("Toggling playable containers refreshes pre-flight collisions")
        func wrappingRefreshesPreFlight() throws {
            let work = FileManager.default.temporaryDirectory
                .appendingPathComponent("reinviska-preflight-wrap-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }
            try Data("existing".utf8).write(to: work.appendingPathComponent("Movie_track1.m4a"))

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.outputDirectoryPath = work.path
            vm.files = [MKVFile(
                url: work.appendingPathComponent("Movie.mkv"),
                tracks: [MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "AAC", codecID: "A_AAC", isSelected: true)]
            )]

            #expect(vm.preFlightSummary.collisionCount == 0)
            vm.preferences.wrapRawStreamsInPlayableContainer = true
            #expect(vm.preFlightSummary.collisionCount == 1)
            vm.preferences.wrapRawStreamsInPlayableContainer = false
            #expect(vm.preFlightSummary.collisionCount == 0)
        }
    }

    @Suite("v1.2.0 Wave 3A SSD concurrency, retry, log export, relaunch, drag export & AppIntents")
    @MainActor
    struct Wave3WorkflowsAndIntegrations {
        private struct AlwaysSSDChecker: VolumeLocalityChecking {
            func volumeCharacteristics(for url: URL) -> VolumeCharacteristics? {
                VolumeCharacteristics(isLocal: true, isInternal: true)
            }
        }

        private static func makeTempDir(_ name: String) throws -> URL {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("reinviska-w3-\(name)-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }

        private static func writeExecutable(_ script: String, at url: URL) throws {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        @Test("2-file concurrent SSD extraction overlaps safely with zero cross-file collision overwrites")
        func concurrentSSDExtractionZeroCollisions() async throws {
            let work = try Self.makeTempDir("ssd-concurrency")
            defer { try? FileManager.default.removeItem(at: work) }

            let dirA = work.appendingPathComponent("DirA", isDirectory: true)
            let dirB = work.appendingPathComponent("DirB", isDirectory: true)
            let outDir = work.appendingPathComponent("Out", isDirectory: true)
            let stateDir = work.appendingPathComponent("State", isDirectory: true)
            for dir in [dirA, dirB, outDir, stateDir] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }

            // Two identically named MKVs in different source folders targeting the SAME output folder.
            let mkvA = dirA.appendingPathComponent("Episode.mkv")
            let mkvB = dirB.appendingPathComponent("Episode.mkv")
            try Data("A".utf8).write(to: mkvA)
            try Data("B".utf8).write(to: mkvB)

            // Mock mkvextract tracks simultaneous workers via marker files and writes source-specific payload.
            let mockExtract = work.appendingPathComponent("mock-mkvextract-concurrent")
            let script = """
            #!/bin/sh
            SRC="$1"
            DEST_SPEC="$4"
            DEST_PATH="${DEST_SPEC#*:}"
            MARKER="\(stateDir.path)/active_$$"
            touch "$MARKER"
            COUNT=$(ls -1 "\(stateDir.path)"/active_* 2>/dev/null | wc -l | tr -d ' ')
            echo "$COUNT" >> "\(stateDir.path)/peaks.log"
            sleep 0.12
            COUNT2=$(ls -1 "\(stateDir.path)"/active_* 2>/dev/null | wc -l | tr -d ' ')
            echo "$COUNT2" >> "\(stateDir.path)/peaks.log"
            printf "payload-from:%s" "$SRC" > "$DEST_PATH"
            rm -f "$MARKER"
            echo "#GUI#progress 100%"
            exit 0
            """
            try Self.writeExecutable(script, at: mockExtract)

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(
                userDefaults: scratch.defaults,
                volumeStorageService: VolumeStorageService(localityChecker: AlwaysSSDChecker()),
                sleepForDuration: { _ in try await Task.sleep(for: .seconds(60)) }
            )
            vm.toolDiscovery = ToolDiscoveryResult(
                mkvmergeURL: work.appendingPathComponent("unused"),
                mkvextractURL: mockExtract,
                source: .customDirectory,
                installedVersion: "99.0"
            )
            vm.outputDirectoryPath = outDir.path
            vm.preferences.allowConcurrentSSDExtraction = true
            // Even with .overwrite, cross-file batch reservation must prevent File B overwriting File A.
            vm.preferences.existingFileBehavior = .overwrite

            let track = MKVTrack(
                id: 0,
                type: .subtitles,
                typeIndex: 1,
                codec: "SubRip/SRT",
                codecID: "S_TEXT/UTF8",
                language: "eng",
                tagNumberOfBytes: 100_000,
                isSelected: true
            )
            vm.files = [
                MKVFile(url: mkvA, tracks: [track]),
                MKVFile(url: mkvB, tracks: [track])
            ]

            vm.beginExtraction()
            #expect(vm.activeExtractionConcurrency == 2)
            await vm.waitForActiveExtraction()
            vm.dismissModernProgressTray()

            // Verify both workers overlapped concurrently.
            let peaksText = try String(contentsOf: stateDir.appendingPathComponent("peaks.log"), encoding: .utf8)
            let peakCount = peaksText.split(separator: "\n").compactMap { Int($0) }.max() ?? 0
            #expect(peakCount == 2)

            // Verify BOTH distinct outputs exist and neither overwrote the other.
            let out1 = outDir.appendingPathComponent("Episode_track0.eng.srt")
            let out2 = outDir.appendingPathComponent("Episode_track0.eng (1).srt")
            #expect(FileManager.default.fileExists(atPath: out1.path))
            #expect(FileManager.default.fileExists(atPath: out2.path))
            let content1 = try String(contentsOf: out1, encoding: .utf8)
            let content2 = try String(contentsOf: out2, encoding: .utf8)
            #expect(Set([content1, content2]) == Set([
                "payload-from:\(mkvA.standardizedFileURL.path)",
                "payload-from:\(mkvB.standardizedFileURL.path)"
            ]))
        }

        @Test("retryFailedExtractions re-runs only failed files while preserving exact selection state")
        func retryFailedExtractionsOnlyReRunsFailedFiles() async throws {
            let work = try Self.makeTempDir("retry-failed")
            defer { try? FileManager.default.removeItem(at: work) }

            let fileAURL = work.appendingPathComponent("Good.mkv")
            let fileBURL = work.appendingPathComponent("Flaky.mkv")
            try Data("A".utf8).write(to: fileAURL)
            try Data("B".utf8).write(to: fileBURL)

            let runsLog = work.appendingPathComponent("runs.log")
            let flagFile = work.appendingPathComponent("fail-flaky.flag")
            try Data("1".utf8).write(to: flagFile)

            let mockExtract = work.appendingPathComponent("mock-mkvextract-selective")
            let script = """
            #!/bin/sh
            SRC="$1"
            echo "$(basename "$SRC")" >> "\(runsLog.path)"
            if [ "$(basename "$SRC")" = "Flaky.mkv" ] && [ -f "\(flagFile.path)" ]; then
              echo "#GUI#error transient failure"
              exit 2
            fi
            echo "#GUI#progress 100%"
            exit 0
            """
            try Self.writeExecutable(script, at: mockExtract)

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(
                userDefaults: scratch.defaults,
                sleepForDuration: { _ in try await Task.sleep(for: .seconds(60)) }
            )
            vm.toolDiscovery = ToolDiscoveryResult(
                mkvmergeURL: work.appendingPathComponent("unused"),
                mkvextractURL: mockExtract,
                source: .customDirectory,
                installedVersion: "99.0"
            )
            vm.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
            vm.preferences.allowConcurrentSSDExtraction = false

            let fileA = MKVFile(
                url: fileAURL,
                tracks: [
                    MKVTrack(id: 0, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", language: "eng", isSelected: true)
                ]
            )
            let fileB = MKVFile(
                url: fileBURL,
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC", codecID: "V_MPEGH/ISO/HEVC", isSelected: false),
                    MKVTrack(id: 1, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", language: "jpn", isSelected: true)
                ],
                chaptersCount: 5,
                extractChapters: true
            )
            vm.files = [fileA, fileB]

            vm.beginExtraction()
            await vm.waitForActiveExtraction()

            #expect(vm.batchRunState == .failed(1))
            #expect(vm.failedFileIDs == [fileB.id])
            #expect(vm.canRetryFailed == true)

            // Clear the failure flag and retry ONLY failed files.
            try FileManager.default.removeItem(at: flagFile)
            try Data().write(to: runsLog)

            vm.retryFailedExtractions()
            await vm.waitForActiveExtraction()
            vm.dismissModernProgressTray()

            let retriedNames = try String(contentsOf: runsLog, encoding: .utf8)
                .split(separator: "\n")
                .map(String.init)
            #expect(retriedNames == ["Flaky.mkv"])
            #expect(vm.failedFileIDs.isEmpty)
            #expect(vm.canRetryFailed == false)
            #expect(vm.hasCompletedExtraction == true)
            // Exact selection state on fileB stayed preserved.
            #expect(vm.files[1].tracks.map(\.isSelected) == [false, true])
            #expect(vm.files[1].extractChapters == true)
        }

        @Test("saveExtractionLog writes timestamped UTF-8 plain text header and formatted entries atomically")
        func saveExtractionLogToTxt() throws {
            let work = try Self.makeTempDir("savelog")
            defer { try? FileManager.default.removeItem(at: work) }

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let clock = TestClock()
            let vm = AppViewModel(userDefaults: scratch.defaults, now: { clock.now() })
            vm.appendLog(.command, "mkvextract /Sample.mkv --gui-mode tracks 1:/Out.srt")
            vm.appendLog(.info, "Extracted track 1")
            vm.appendLog(.warning, "Missing font")
            vm.appendLog(.error, "Disk full")

            let logURL = work.appendingPathComponent("extraction-log.txt")
            try vm.saveExtractionLog(to: logURL)

            let saved = try String(contentsOf: logURL, encoding: .utf8)
            #expect(saved.contains("Re:Inviska Extraction Log"))
            #expect(saved.contains("Exported:"))
            #expect(saved.contains("Entries: 4"))
            #expect(saved.contains("[CMD] mkvextract /Sample.mkv --gui-mode tracks 1:/Out.srt"))
            #expect(saved.contains("[INFO] Extracted track 1"))
            #expect(saved.contains("[WARN] Missing font"))
            #expect(saved.contains("[ERR] Disk full"))
            #expect(saved.hasSuffix("\n"))
        }

        @Test("Relaunch file-list persistence saves paths, filters missing files on restore, and clears when disabled")
        func relaunchFileListPersistenceAndFiltering() async throws {
            let work = try Self.makeTempDir("relaunch")
            defer { try? FileManager.default.removeItem(at: work) }

            let mockMerge = work.appendingPathComponent("mock-mkvmerge")
            let mergeScript = """
            #!/bin/sh
            cat <<'JSON'
            {
              "container": { "recognized": true, "supported": true, "type": "Matroska" },
              "tracks": [
                { "id": 0, "type": "subtitles", "codec": "SubRip/SRT", "properties": { "codec_id": "S_TEXT/UTF8", "language": "eng" } }
              ]
            }
            JSON
            """
            try Self.writeExecutable(mergeScript, at: mockMerge)

            let existingMKV = work.appendingPathComponent("Survives.mkv")
            let deletedMKV = work.appendingPathComponent("Vanished.mkv")
            try Data("A".utf8).write(to: existingMKV)
            try Data("B".utf8).write(to: deletedMKV)

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let vm = AppViewModel(userDefaults: scratch.defaults)
            vm.toolDiscovery = ToolDiscoveryResult(
                mkvmergeURL: mockMerge,
                mkvextractURL: work.appendingPathComponent("unused"),
                source: .customDirectory,
                installedVersion: "99.0"
            )

            // Disabled by default -> does not store paths.
            vm.files = [MKVFile(url: existingMKV), MKVFile(url: deletedMKV)]
            #expect(scratch.defaults.stringArray(forKey: UserDefaultsKey.persistedFileListPaths) == nil)

            // Enabling immediately persists loaded paths.
            vm.preferences.restoreFileListAtRelaunch = true
            let stored = scratch.defaults.stringArray(forKey: UserDefaultsKey.persistedFileListPaths) ?? []
            #expect(stored == [existingMKV.standardizedFileURL.path, deletedMKV.standardizedFileURL.path])

            // Delete one file before simulated relaunch.
            try FileManager.default.removeItem(at: deletedMKV)

            let relaunched = AppViewModel(userDefaults: scratch.defaults)
            relaunched.toolDiscovery = vm.toolDiscovery
            await relaunched.restorePersistedFilesIfEnabled()

            #expect(relaunched.files.map(\.fileName) == ["Survives.mkv"])
            #expect(scratch.defaults.stringArray(forKey: UserDefaultsKey.persistedFileListPaths) == [
                existingMKV.standardizedFileURL.path
            ])

            // Toggling off clears stored paths immediately.
            relaunched.preferences.restoreFileListAtRelaunch = false
            #expect(scratch.defaults.stringArray(forKey: UserDefaultsKey.persistedFileListPaths) == nil)
        }

        @Test("TrackDragExportService exports single track, attachment, chapters, and tags into isolated temp directories")
        func singleItemDragExport() async throws {
            let work = try Self.makeTempDir("drag-export")
            defer { try? FileManager.default.removeItem(at: work) }

            let mkvURL = work.appendingPathComponent("Episode_01.mkv")
            try Data("mkv".utf8).write(to: mkvURL)

            // Mock mkvextract parses tracks/attachments/chapters/tags destinations and writes sample bytes.
            let mockExtract = work.appendingPathComponent("mock-mkvextract-drag")
            let script = """
            #!/bin/sh
            MODE="$3"
            SPEC="$4"
            case "$MODE" in
              tracks|attachments)
                OUT="${SPEC#*:}"
                ;;
              chapters|tags)
                OUT="$SPEC"
                ;;
              *)
                exit 2
                ;;
            esac
            printf "exported:%s" "$MODE" > "$OUT"
            case "$OUT" in
              *.sub) printf "index" > "${OUT%.sub}.idx" ;;
            esac
            echo "#GUI#progress 100%"
            exit 0
            """
            try Self.writeExecutable(script, at: mockExtract)

            let track = MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", language: "eng")
            let attachment = MKVAttachment(id: 7, fileName: "CustomFont.ttf", contentType: "font/ttf")
            let file = MKVFile(url: mkvURL, tracks: [track], chaptersCount: 4, hasTags: true, attachments: [attachment])

            let service = TrackDragExportService(baseTemporaryDirectory: work)
            let prefs = ExtractionPreferences(extractAttachmentsToFontsFolder: true, createSubfolderPerFile: true)

            let trackResult = try await service.exportItem(.track(track), from: file, preferences: prefs, mkvextractURL: mockExtract)
            #expect(trackResult.exportedFileURL.lastPathComponent == "Episode_01_track2.eng.srt")
            #expect(try String(contentsOf: trackResult.exportedFileURL, encoding: .utf8) == "exported:tracks")
            #expect(trackResult.exportedFileURL.deletingLastPathComponent().standardizedFileURL == trackResult.stagingDirectory)

            let attResult = try await service.exportItem(.attachment(attachment), from: file, preferences: prefs, mkvextractURL: mockExtract)
            #expect(attResult.exportedFileURL.lastPathComponent == "CustomFont.ttf")
            #expect(try String(contentsOf: attResult.exportedFileURL, encoding: .utf8) == "exported:attachments")

            let chapResult = try await service.exportItem(.chapters, from: file, preferences: prefs, mkvextractURL: mockExtract)
            #expect(chapResult.exportedFileURL.lastPathComponent == "Episode_01_chapters.xml")
            #expect(try String(contentsOf: chapResult.exportedFileURL, encoding: .utf8) == "exported:chapters")

            let tagsResult = try await service.exportItem(.tags, from: file, preferences: prefs, mkvextractURL: mockExtract)
            #expect(tagsResult.exportedFileURL.lastPathComponent == "Episode_01_tags.xml")
            #expect(try String(contentsOf: tagsResult.exportedFileURL, encoding: .utf8) == "exported:tags")

            // Drive the UI facades through the same runner, with no real font registration.
            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            let fonts = work.appendingPathComponent("Fonts", isDirectory: true)
            let model = AppViewModel(
                userDefaults: scratch.defaults,
                fontInstallerService: FontInstallerService(targetFontsDirectory: fonts) { _ in [:] },
                dragExportService: service
            )
            model.toolDiscovery = ToolDiscoveryResult(
                mkvmergeURL: mockExtract, mkvextractURL: mockExtract, source: .customDirectory, installedVersion: "99.0"
            )
            model.files = [file]
            let before = try FileManager.default.contentsOfDirectory(atPath: work.path)
            let status = try await model.installFont(attachment, from: file.id)
            let installed = fonts.appendingPathComponent(attachment.fileName)
            #expect(status == .installed(destinationURL: installed))
            #expect(try String(contentsOf: installed, encoding: .utf8) == "exported:attachments")
            let after = try FileManager.default.contentsOfDirectory(atPath: work.path)
            #expect(Set(after).subtracting(before) == ["Fonts"])

            let transfer = FinderExport(model: model, file: file, item: .track(track))
            let provider = NSItemProvider()
            provider.register(transfer)
            let payload = try await Self.readTransfer(provider, type: .data) { url in
                try String(contentsOf: url, encoding: .utf8)
            }
            #expect(payload == "exported:tracks")
            #expect(provider.suggestedName == trackResult.exportedFileURL.lastPathComponent)

            let vobSub = MKVTrack(id: 3, type: .subtitles, typeIndex: 2, codec: "VobSub", codecID: "S_VOBSUB")
            model.files[0].tracks.append(vobSub)
            let pair = FinderExport(model: model, file: model.files[0], item: .track(vobSub))
            let folder = NSItemProvider()
            folder.register(pair)
            let filenames = try await Self.readTransfer(folder, type: .folder) { url in
                try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
            }
            #expect(filenames == [pair.name + ".idx", pair.name + ".sub"])
            #expect(folder.suggestedName == pair.name)

            // Invalid item (no chapters on file) throws cleanly.
            let emptyFile = MKVFile(url: mkvURL, chaptersCount: 0, hasTags: false)
            await #expect(throws: TrackDragExportError.self) {
                _ = try await service.exportItem(.chapters, from: emptyFile, preferences: prefs, mkvextractURL: mockExtract)
            }
        }

        private static func readTransfer<T: Sendable>(
            _ provider: NSItemProvider, type: UTType, read: @escaping @Sendable (URL) throws -> T
        ) async throws -> T {
            try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    guard let url else {
                        continuation.resume(throwing: error ?? TrackDragExportError.outputNotProduced)
                        return
                    }
                    continuation.resume(with: Result { try read(url) })
                }
            }
        }

        @Test("ExtractWithPresetIntent resolves presets deterministically and executes end-to-end extraction")
        func extractWithPresetIntentResolutionAndExecution() async throws {
            let engSubsPreset = SelectionPreset(
                name: "English Subs",
                rules: [SelectionRule(trackType: .subtitles, language: "en")],
                selectChapters: true
            )
            let jpAudioPreset = SelectionPreset(
                name: "Japanese Audio",
                rules: [SelectionRule(trackType: .audio, language: "ja")]
            )

            var prefs = ExtractionPreferences(
                savedSelectionPresets: [engSubsPreset, jpAudioPreset],
                autoApplySelectionPresetID: jpAudioPreset.id
            )

            // 1. Named preset matches case-insensitively.
            #expect(
                ExtractWithPresetIntent.resolvePreset(named: "  english subs ", preferences: prefs)
                == .matchedPreset(engSubsPreset)
            )
            // 2. Unknown preset name returns .presetNotFound.
            #expect(
                ExtractWithPresetIntent.resolvePreset(named: "Nonexistent", preferences: prefs)
                == .presetNotFound("Nonexistent")
            )
            // 3. Nil/blank name falls back to configured autoApplySelectionPresetID.
            #expect(
                ExtractWithPresetIntent.resolvePreset(named: nil, preferences: prefs)
                == .matchedPreset(jpAudioPreset)
            )
            // 4. Without autoApplySelectionPresetID, blank name falls back to all subtitles.
            prefs.autoApplySelectionPresetID = nil
            #expect(
                ExtractWithPresetIntent.resolvePreset(named: "   ", preferences: prefs)
                == .fallbackAllSubtitles
            )

            // 5. End-to-end execution via mock tools.
            let work = try Self.makeTempDir("intent")
            defer { try? FileManager.default.removeItem(at: work) }
            let outDir = work.appendingPathComponent("out", isDirectory: true)
            let mkvURL = work.appendingPathComponent("Anime_01.mkv")
            try Data("dummy".utf8).write(to: mkvURL)

            let mockMerge = work.appendingPathComponent("mock-mkvmerge")
            let mergeScript = """
            #!/bin/sh
            cat <<'JSON'
            {
              "container": { "recognized": true, "supported": true, "type": "Matroska" },
              "tracks": [
                { "id": 0, "type": "audio", "codec": "FLAC", "properties": { "codec_id": "A_FLAC", "language": "jpn" } },
                { "id": 1, "type": "subtitles", "codec": "SubRip/SRT", "properties": { "codec_id": "S_TEXT/UTF8", "language": "eng" } }
              ],
              "chapters": [{ "num_entries": 3 }]
            }
            JSON
            """
            try Self.writeExecutable(mergeScript, at: mockMerge)

            let mockExtract = work.appendingPathComponent("mock-mkvextract")
            let extractScript = """
            #!/bin/sh
            shift 2
            while [ $# -gt 0 ]; do
              case "$1" in
                tracks)
                  shift
                  OUT="${1#*:}"
                  printf "sub" > "$OUT"
                  ;;
                chapters)
                  shift
                  printf "<Chapters/>" > "$1"
                  ;;
              esac
              shift
            done
            echo "#GUI#progress 100%"
            exit 0
            """
            try Self.writeExecutable(extractScript, at: mockExtract)

            let scratch = try IsolatedTestDefaults()
            defer { scratch.tearDown() }
            prefs.persist(to: scratch.defaults)

            let tools = ToolDiscoveryResult(
                mkvmergeURL: mockMerge,
                mkvextractURL: mockExtract,
                source: .customDirectory,
                installedVersion: "99.0"
            )

            let loadedPrefs = ExtractionPreferences.load(from: scratch.defaults)

            let summary = try await ExtractWithPresetIntent.execute(
                fileURLs: [mkvURL],
                presetName: "english subs",
                outputDirectoryURL: outDir,
                preferences: loadedPrefs,
                toolDiscovery: tools
            )
            #expect(summary.totalFiles == 1)
            #expect(summary.extractedFiles == 1)
            #expect(summary.failedFiles == 0)
            #expect(summary.dialogSummary.contains("Extracted 1 of 1 file"))
            #expect(summary.dialogSummary.contains("English Subs"))
            #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("Anime_01_track1.eng.srt").path))
            #expect(FileManager.default.fileExists(atPath: outDir.appendingPathComponent("Anime_01_chapters.xml").path))

            // A chosen output item without a location on disk is refused instead of ignored.
            #expect(throws: ExtractWithPresetIntentError.invalidOutputFolder) {
                _ = try ExtractWithPresetIntent.resolveOutputDirectory(
                    IntentFile(data: Data("x".utf8), filename: "Folder")
                )
            }
            #expect(try ExtractWithPresetIntent.resolveOutputDirectory(IntentFile(fileURL: mkvURL)).path == work.path)
            #expect(try ExtractWithPresetIntent.resolveOutputDirectory(IntentFile(fileURL: outDir)).path == outDir.path)

            // Unknown preset throws ExtractWithPresetIntentError.presetNotFound.
            await #expect(throws: ExtractWithPresetIntentError.presetNotFound("Missing")) {
                _ = try await ExtractWithPresetIntent.execute(
                    fileURLs: [mkvURL],
                    presetName: "Missing",
                    outputDirectoryURL: outDir,
                    preferences: loadedPrefs,
                    toolDiscovery: tools
                )
            }
        }
    }
}

@MainActor
@Suite("Track header editing", .timeLimit(.minutes(1)))
struct TrackPropertyViewModelTests {
    private let tool = URL(fileURLWithPath: "/usr/bin/true")

    private var tools: ToolDiscoveryResult {
        ToolDiscoveryResult(
            mkvmergeURL: tool, mkvextractURL: tool, mkvpropeditURL: tool,
            source: .customDirectory, installedVersion: "99.0"
        )
    }

    private func source(_ url: URL) -> MKVFile {
        MKVFile(
            url: url, tracks: [
                MKVTrack(
                    id: 0, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS",
                    language: "eng", trackNumber: 7, tagNumberOfBytes: 500, isSelected: true
                )
            ],
            chaptersCount: 1, hasTags: true, hasCuesheet: true,
            attachments: [MKVAttachment(id: 9, fileName: "font.ttf", size: 256, isSelected: true)],
            extractChapters: true, extractCuesheet: true, extractTags: true,
            isExpanded: false, isAttachmentsExpanded: true
        )
    }

    @Test("Editing needs checked tracks and mkvpropedit, and refuses extraction and stale previews")
    func headerEligibility() async throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let model = AppViewModel(userDefaults: scratch.defaults)
        let file = source(URL(fileURLWithPath: "/sample.mkv"))
        model.files = [file]
        #expect(!model.canEditTrackProperties)
        model.toolDiscovery = tools
        #expect(model.canEditTrackProperties)
        let plans = model.previewTrackPropertyEdits(patch: .init(language: "jpn"))
        #expect(plans.changedTrackCount == 1)
        #expect(plans.first?.tracks.first?.selector == "track:@7")
        #expect(model.files == [file])
        #expect(model.logs.isEmpty)
        #expect(model.previewTrackPropertyEdits(patch: .init(language: "eng")).isEmpty)

        model.batchRunState = .running
        #expect(!model.canEditTrackProperties)
        let busy = await model.applyTrackPropertyEdits(plans: plans)
        #expect(busy.refusal != nil && busy.results.isEmpty)
        model.batchRunState = .idle
        model.setTrackSelected(fileID: file.id, trackID: 0, isSelected: false)
        #expect(!model.canEditTrackProperties)
        model.files.append(source(URL(fileURLWithPath: "/other.mkv")))
        #expect(model.canEditTrackProperties)
        let stale = await model.applyTrackPropertyEdits(plans: plans)
        #expect(stale.refusal != nil && stale.results.isEmpty)
        #expect(model.lastExecutedCommand == nil)
    }

    @Test("Re-inspection preserves selections by ID and refreshes batch rows and pre-flight once")
    func headerRefresh() async throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mkv")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = source(url)
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let (resume, release) = AsyncStream.makeStream(of: Void.self)
        let runner = MKVPropEditRunner { _, arguments in
            #expect(arguments == [url.standardizedFileURL.path, "--edit", "track:@7", "--set", "language=jpn"])
            signal.yield()
            signal.finish()
            for await _ in resume { break }
            return (0, false, "Done", "")
        }
        let inspector = MKVMergeInspector { _, path in
            #expect(path == url.standardizedFileURL.path)
            return Data("""
            {
              "tracks": [
                {"id": 1, "type": "video"},
                {"id": 0, "type": "audio", "properties": {
                  "number": 7, "language": "jpn", "codec_id": "A_OPUS", "tag_number_of_bytes": 1000
                }}
              ],
              "chapters": [{"num_entries": 2}],
              "global_tags": [{"num_entries": 1}],
              "attachments": [{"id": 8, "file_name": "other.ttf"}, {"id": 9, "file_name": "font.ttf", "size": 256}]
            }
            """.utf8)
        }
        let model = AppViewModel(userDefaults: scratch.defaults, inspector: inspector, propEditRunner: runner)
        model.toolDiscovery = tools
        model.files = [file]
        model.selectedFileIDs = [file.id]
        let before = model.preFlightSummary.estimatedBytes
        let mutations = model.filesMutationCount
        let plans = model.previewTrackPropertyEdits(patch: .init(language: "jpn"))
        let work = Task {
            defer { signal.finish() }
            return await model.applyTrackPropertyEdits(plans: plans)
        }
        for await _ in started { break }
        #expect(model.isEditingTrackProperties)
        #expect(!model.canEditTrackProperties)
        #expect(!model.canBeginExtraction)
        let duplicate = await model.applyTrackPropertyEdits(plans: plans)
        #expect(duplicate.refusal != nil)
        release.finish()
        let result = await work.value
        #expect(result.successCount == 1)
        #expect(result.refreshFailureCount == 0)
        #expect(!model.isEditingTrackProperties)
        #expect(model.lastPropEditSummary == result.summary)
        #expect(model.logs.contains { $0.message == plans.first?.shellEscapedCommand })
        #expect(model.logs.contains { $0.message.contains("Done") })
        #expect(model.filesMutationCount == mutations + 1)
        let updated = try #require(model.files.first)
        #expect(updated.id == file.id)
        #expect(model.selectedFileIDs == [file.id])
        #expect(updated.selectedTracks.map(\.id) == [0])
        #expect(updated.selectedAttachments.map(\.id) == [9])
        #expect(updated.extractChapters && updated.extractCuesheet && updated.extractTags)
        #expect(!updated.isExpanded && updated.isAttachmentsExpanded)
        #expect(updated.chaptersCount == 2)
        #expect(model.batchLanguageFlagItems.map(\.title).contains("Audio: jpn"))
        #expect(!model.batchLanguageFlagItems.map(\.title).contains("Audio: eng"))
        #expect(model.preFlightSummary.estimatedBytes == before + 500)
        #expect(model.previewTrackPropertyEdits(patch: .init(language: "jpn")).isEmpty)
    }

    @Test("Re-inspection failures are reported separately from successful writes")
    func headerRefreshFailure() async throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mkv")
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = AppViewModel(
            userDefaults: scratch.defaults,
            inspector: MKVMergeInspector { _, _ in throw CocoaError(.fileReadCorruptFile) },
            propEditRunner: MKVPropEditRunner { _, _ in (0, false, "", "") }
        )
        model.toolDiscovery = tools
        let file = source(url)
        model.files = [file]
        let plans = model.previewTrackPropertyEdits(patch: .init(isForced: true))
        let batch = await model.applyTrackPropertyEdits(plans: plans)
        #expect(batch.successCount == 1 && batch.refreshFailureCount == 1)
        #expect(model.files == [file])
        #expect(model.logs.contains { $0.message.contains("Couldn’t refresh") })
    }
}
