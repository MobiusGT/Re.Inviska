import Foundation
import ReInviskaCore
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
}
