import Foundation
import os
@testable import ReInviskaCore
import Testing

@Suite("AppViewModel")
@MainActor
struct AppViewModelTests {
    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "com.mobiusgt.reinviska.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test("Batch Extract dynamically reflects union of loaded files and live-syncs selections")
    func batchExtractLiveSync() {
        let vm = AppViewModel(userDefaults: makeIsolatedDefaults())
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
    func triStateAttachments() {
        let vm = AppViewModel(userDefaults: makeIsolatedDefaults())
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
    func selectionAndPreferencePersistence() {
        let suiteName = "com.mobiusgt.reinviska.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)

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
    func batchedLargeBatchExtractAndExpansion() {
        let vm = AppViewModel(userDefaults: makeIsolatedDefaults())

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
    func defaultPreferences() {
        let prefs = ExtractionPreferences()
        #expect(prefs.extractAttachmentsToFontsFolder == true)
        #expect(prefs.existingFileBehavior == .autoRename)

        let vm = AppViewModel(userDefaults: makeIsolatedDefaults())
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

        let vm = AppViewModel(userDefaults: makeIsolatedDefaults())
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
