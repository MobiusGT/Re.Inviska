import Foundation
import os
@testable import ReInviskaCore
import Testing

/// Deterministic, millisecond-fast sleep harness for testing hover-pausable auto-dismiss timers
/// without waiting for real multi-second sleeps.
private final class ControllableSleepHarness: Sendable {
    private struct Entry {
        let id: UUID
        let duration: TimeInterval
        var continuation: CheckedContinuation<Void, Error>?
    }

    private struct State {
        var requestedDurations: [TimeInterval] = []
        var activeEntries: [Entry] = []
        var cancelledCount: Int = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var requestedDurations: [TimeInterval] {
        state.withLock { $0.requestedDurations }
    }

    var cancelledCount: Int {
        state.withLock { $0.cancelledCount }
    }

    var activeSleepCount: Int {
        state.withLock { $0.activeEntries.count }
    }

    func sleep(for duration: TimeInterval) async throws {
        let entryID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let alreadyCancelled: Bool = state.withLock { s in
                    s.requestedDurations.append(duration)
                    if Task.isCancelled {
                        s.cancelledCount += 1
                        return true
                    }
                    s.activeEntries.append(Entry(id: entryID, duration: duration, continuation: continuation))
                    return false
                }
                if alreadyCancelled {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            let cont: CheckedContinuation<Void, Error>? = state.withLock { s in
                guard let idx = s.activeEntries.firstIndex(where: { $0.id == entryID }) else {
                    return nil
                }
                s.cancelledCount += 1
                return s.activeEntries.remove(at: idx).continuation
            }
            cont?.resume(throwing: CancellationError())
        }
    }

    func waitUntilRequestedCount(atLeast target: Int) async {
        for _ in 0..<200 {
            if state.withLock({ $0.requestedDurations.count >= target }) {
                return
            }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    func completeNextSleep() {
        let cont: CheckedContinuation<Void, Error>? = state.withLock { s in
            guard !s.activeEntries.isEmpty else { return nil }
            return s.activeEntries.removeFirst().continuation
        }
        cont?.resume(returning: ())
    }
}

@Suite("ModernProgressState", .timeLimit(.minutes(1)))
@MainActor
struct ModernProgressStateTests {
    private static func createTempWorkDir(prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-modern-\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func writeExecutable(_ content: String, at url: URL) throws {
        try content.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private static func makeMockMergeScript() -> String {
        """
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
    }

    private static func makeSampleFile(in dir: URL, name: String) throws -> MKVFile {
        let fileURL = dir.appendingPathComponent(name)
        try Data("dummy".utf8).write(to: fileURL)
        return MKVFile(
            url: fileURL,
            tracks: [
                MKVTrack(
                    id: 0,
                    type: .subtitles,
                    typeIndex: 1,
                    codec: "SubRip/SRT",
                    codecID: "S_TEXT/UTF8",
                    language: "eng",
                    tagNumberOfBytes: 50_000,
                    isSelected: true
                )
            ]
        )
    }

    @Test("Snapshots progressBarStyle at beginExtraction so mid-run preference edits never collide")
    func snapshotsStyleMidRun() async throws {
        let work = try Self.createTempWorkDir(prefix: "snapshot")
        defer { try? FileManager.default.removeItem(at: work) }

        let mockSlow = work.appendingPathComponent("mock-mkvextract-slow")
        try Self.writeExecutable("#!/bin/sh\nsleep 0.15\necho '#GUI#progress 100%'\nexit 0\n", at: mockSlow)

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let sleepHarness = ControllableSleepHarness()
        let vm = AppViewModel(
            userDefaults: scratch.defaults,
            sleepForDuration: { try await sleepHarness.sleep(for: $0) }
        )
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: work.appendingPathComponent("unused"),
            mkvextractURL: mockSlow,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
        vm.files = [try Self.makeSampleFile(in: work, name: "Ep01.mkv")]

        // 1. Start in Modern mode, switch preference to Classic mid-run -> stays Modern.
        vm.preferences.progressBarStyle = .modern
        vm.beginExtraction()
        #expect(vm.activeProgressStyle == .modern)
        #expect(vm.isModernProgressTrayVisible == true)
        #expect(vm.isShowingProgressSheet == false)

        vm.preferences.progressBarStyle = .classic
        #expect(vm.activeProgressStyle == .modern)
        #expect(vm.isModernProgressTrayVisible == true)
        #expect(vm.isShowingProgressSheet == false)

        await vm.waitForActiveExtraction()
        #expect(vm.activeProgressStyle == .modern)
        #expect(vm.isModernProgressTrayVisible == true)
        #expect(vm.isShowingProgressSheet == false)
        vm.dismissModernProgressTray()

        // 2. Next run starts in Classic mode; flipping preference to Modern mid-run keeps Classic.
        vm.beginExtraction()
        #expect(vm.activeProgressStyle == .classic)
        #expect(vm.isShowingProgressSheet == true)
        #expect(vm.isModernProgressTrayVisible == false)

        vm.preferences.progressBarStyle = .modern
        #expect(vm.activeProgressStyle == .classic)
        #expect(vm.isShowingProgressSheet == true)
        #expect(vm.isModernProgressTrayVisible == false)

        await vm.waitForActiveExtraction()
        #expect(vm.activeProgressStyle == .classic)
        #expect(vm.isShowingProgressSheet == true)
        #expect(vm.isModernProgressTrayVisible == false)
        vm.dismissProgressSheet()
    }

    @Test("Hover pauses remaining auto-dismiss delay and resumes exact remaining duration")
    func delayTimerHoverPauseAndResume() async throws {
        let work = try Self.createTempWorkDir(prefix: "hover")
        defer { try? FileManager.default.removeItem(at: work) }

        let mockOK = work.appendingPathComponent("mock-mkvextract-ok")
        try Self.writeExecutable("#!/bin/sh\necho '#GUI#progress 100%'\nexit 0\n", at: mockOK)

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let clock = TestClock()
        let sleepHarness = ControllableSleepHarness()
        let vm = AppViewModel(
            userDefaults: scratch.defaults,
            now: { clock.now() },
            sleepForDuration: { try await sleepHarness.sleep(for: $0) }
        )
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: work.appendingPathComponent("unused"),
            mkvextractURL: mockOK,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
        vm.preferences.progressBarStyle = .modern
        vm.setModernProgressDismissAfterDelay(true)
        vm.setModernProgressDismissDelaySeconds(10)
        vm.files = [try Self.makeSampleFile(in: work, name: "Clip.mkv")]

        vm.beginExtraction()
        await vm.waitForActiveExtraction()
        await sleepHarness.waitUntilRequestedCount(atLeast: 1)

        #expect(vm.isModernProgressTrayVisible == true)
        #expect(vm.modernTrayEndedCleanly == true)
        #expect(sleepHarness.requestedDurations == [10.0])

        // Advance 3.5s, then hover -> cancels 10s sleep and saves 6.5s remaining.
        clock.advance(by: 3.5)
        vm.setModernProgressHovered(true)
        try await Task.sleep(for: .milliseconds(5))
        #expect(vm.isModernProgressHovered == true)
        #expect(sleepHarness.cancelledCount == 1)
        #expect(vm.isModernProgressTrayVisible == true)

        // Time passing while hovered does not dismiss or schedule another timer.
        clock.advance(by: 20.0)
        #expect(vm.isModernProgressTrayVisible == true)
        #expect(sleepHarness.requestedDurations.count == 1)

        // Unhover -> resumes exact remaining duration (6.5s).
        vm.setModernProgressHovered(false)
        await sleepHarness.waitUntilRequestedCount(atLeast: 2)
        #expect(vm.isModernProgressHovered == false)
        #expect(sleepHarness.requestedDurations.count == 2)
        #expect(abs(sleepHarness.requestedDurations[1] - 6.5) < 0.001)

        // Completing the resumed sleep dismisses the tray cleanly.
        sleepHarness.completeNextSleep()
        try await Task.sleep(for: .milliseconds(10))
        #expect(vm.isModernProgressTrayVisible == false)
        #expect(vm.batchRunState == .idle)
    }

    @Test("Click outside obeys first-trigger-wins, preference gating, and running/clean-completion scoping")
    func clickOutsideScopingAndFirstTriggerWins() async throws {
        let work = try Self.createTempWorkDir(prefix: "clickout")
        defer { try? FileManager.default.removeItem(at: work) }

        let mockOK = work.appendingPathComponent("mock-mkvextract-ok")
        try Self.writeExecutable("#!/bin/sh\necho '#GUI#progress 100%'\nexit 0\n", at: mockOK)

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let sleepHarness = ControllableSleepHarness()
        let vm = AppViewModel(
            userDefaults: scratch.defaults,
            sleepForDuration: { try await sleepHarness.sleep(for: $0) }
        )
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: work.appendingPathComponent("unused"),
            mkvextractURL: mockOK,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
        vm.preferences.progressBarStyle = .modern
        vm.setModernProgressDismissAfterDelay(true)
        vm.setModernProgressDismissOnClickOutside(false)
        vm.files = [try Self.makeSampleFile(in: work, name: "Clip.mkv")]

        vm.beginExtraction()
        await vm.waitForActiveExtraction()
        await sleepHarness.waitUntilRequestedCount(atLeast: 1)

        // Disabled -> click outside is ignored.
        vm.handleClickOutsideModernProgressTray()
        #expect(vm.isModernProgressTrayVisible == true)

        // Master manual-only switch ON -> click outside is ignored even if trigger flag is true.
        vm.setModernProgressDismissOnClickOutside(true)
        vm.setModernProgressManualDismissOnly(true)
        vm.handleClickOutsideModernProgressTray()
        #expect(vm.isModernProgressTrayVisible == true)

        // Re-enable click outside -> first-trigger-wins dismisses immediately and cancels delay timer.
        vm.setModernProgressManualDismissOnly(false)
        vm.handleClickOutsideModernProgressTray()
        try await Task.sleep(for: .milliseconds(5))
        #expect(vm.isModernProgressTrayVisible == false)
        #expect(sleepHarness.cancelledCount >= 1)
    }

    @Test("Add-files trigger dismisses finished tray on valid files, ignores unsupported files, and respects manual-only")
    func addFilesTriggerScoping() async throws {
        let work = try Self.createTempWorkDir(prefix: "addfiles")
        defer { try? FileManager.default.removeItem(at: work) }

        let mockMerge = work.appendingPathComponent("mock-mkvmerge")
        try Self.writeExecutable(Self.makeMockMergeScript(), at: mockMerge)
        let mockOK = work.appendingPathComponent("mock-mkvextract-ok")
        try Self.writeExecutable("#!/bin/sh\necho '#GUI#progress 100%'\nexit 0\n", at: mockOK)

        let nextMKV = work.appendingPathComponent("Next.mkv")
        let ignoredTXT = work.appendingPathComponent("Notes.txt")
        try Data("dummy".utf8).write(to: nextMKV)
        try Data("notes".utf8).write(to: ignoredTXT)

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let sleepHarness = ControllableSleepHarness()
        let vm = AppViewModel(
            userDefaults: scratch.defaults,
            sleepForDuration: { try await sleepHarness.sleep(for: $0) }
        )
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: mockMerge,
            mkvextractURL: mockOK,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
        vm.files = [try Self.makeSampleFile(in: work, name: "First.mkv")]

        vm.beginExtraction()
        await vm.waitForActiveExtraction()
        await sleepHarness.waitUntilRequestedCount(atLeast: 1)
        #expect(vm.isModernProgressTrayVisible == true)

        // Unsupported file does NOT dismiss the tray.
        await vm.addURLs([ignoredTXT])
        #expect(vm.isModernProgressTrayVisible == true)

        // Master manual-only switch blocks add-files auto-dismiss.
        vm.setModernProgressManualDismissOnly(true)
        await vm.addURLs([nextMKV])
        #expect(vm.isModernProgressTrayVisible == true)

        // With manual-only off and add-files enabled, adding a valid MKV dismisses the tray cleanly.
        let thirdMKV = work.appendingPathComponent("Third.mkv")
        try Data("dummy".utf8).write(to: thirdMKV)
        vm.setModernProgressDismissOnAddFiles(true)
        await vm.addURLs([thirdMKV])
        #expect(vm.isModernProgressTrayVisible == false)
    }

    @Test("Failures and cancellations pin the Modern tray against delay and click-outside until manual dismiss or add-files")
    func errorAndCancellationPinning() async throws {
        let work = try Self.createTempWorkDir(prefix: "pinning")
        defer { try? FileManager.default.removeItem(at: work) }

        let mockMerge = work.appendingPathComponent("mock-mkvmerge")
        try Self.writeExecutable(Self.makeMockMergeScript(), at: mockMerge)
        let mockFail = work.appendingPathComponent("mock-mkvextract-fail")
        try Self.writeExecutable("#!/bin/sh\necho '#GUI#error boom'\nexit 2\n", at: mockFail)
        let mockSlow = work.appendingPathComponent("mock-mkvextract-slow")
        try Self.writeExecutable("#!/bin/sh\nsleep 10\nexit 0\n", at: mockSlow)

        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let sleepHarness = ControllableSleepHarness()
        let vm = AppViewModel(
            userDefaults: scratch.defaults,
            sleepForDuration: { try await sleepHarness.sleep(for: $0) }
        )
        vm.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
        vm.setModernProgressDismissAfterDelay(true)
        vm.setModernProgressDismissOnClickOutside(true)
        vm.setModernProgressDismissOnAddFiles(true)

        // 1. Failure pins tray against delay & click-outside.
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: mockMerge,
            mkvextractURL: mockFail,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.files = [try Self.makeSampleFile(in: work, name: "Fail.mkv")]
        vm.beginExtraction()
        await vm.waitForActiveExtraction()

        #expect(vm.batchRunState == .failed(1))
        #expect(vm.isModernProgressTrayVisible == true)
        #expect(vm.modernTrayEndedCleanly == false)
        #expect(sleepHarness.requestedDurations.isEmpty)

        vm.handleClickOutsideModernProgressTray()
        #expect(vm.isModernProgressTrayVisible == true)

        // Adding a new file clears the pinned failure tray when modernProgressDismissOnAddFiles is enabled.
        let addedAfterFail = work.appendingPathComponent("Fresh.mkv")
        try Data("dummy".utf8).write(to: addedAfterFail)
        await vm.addURLs([addedAfterFail])
        #expect(vm.isModernProgressTrayVisible == false)

        // 2. Cancellation also pins tray against delay & click-outside until manual dismiss.
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: mockMerge,
            mkvextractURL: mockSlow,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.beginExtraction()
        try await Task.sleep(for: .milliseconds(60))
        vm.cancelExtraction()
        await vm.waitForActiveExtraction()

        #expect(vm.batchRunState == .cancelled)
        #expect(vm.isModernProgressTrayVisible == true)
        #expect(vm.modernTrayEndedCleanly == false)
        #expect(sleepHarness.requestedDurations.isEmpty)

        vm.handleClickOutsideModernProgressTray()
        #expect(vm.isModernProgressTrayVisible == true)

        vm.dismissModernProgressTray()
        #expect(vm.isModernProgressTrayVisible == false)
    }

    @Test("Master-switch UX invariant preserves saved trigger checkboxes and flips off when any trigger is turned on")
    func manualDismissMasterSwitchInvariant() throws {
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let vm = AppViewModel(userDefaults: scratch.defaults)

        vm.setModernProgressDismissAfterDelay(true)
        vm.setModernProgressDismissOnClickOutside(true)
        vm.setModernProgressDismissOnAddFiles(false)

        // Turning manual-only ON preserves every trigger checkbox.
        vm.setModernProgressManualDismissOnly(true)
        #expect(vm.preferences.modernProgressManualDismissOnly == true)
        #expect(vm.preferences.modernProgressDismissAfterDelay == true)
        #expect(vm.preferences.modernProgressDismissOnClickOutside == true)
        #expect(vm.preferences.modernProgressDismissOnAddFiles == false)

        // Turning OFF a trigger keeps manual-only ON.
        vm.setModernProgressDismissOnClickOutside(false)
        #expect(vm.preferences.modernProgressManualDismissOnly == true)

        // Turning ON each trigger automatically flips manual-only OFF.
        vm.setModernProgressDismissOnAddFiles(true)
        #expect(vm.preferences.modernProgressManualDismissOnly == false)
        #expect(vm.preferences.modernProgressDismissOnAddFiles == true)

        vm.setModernProgressManualDismissOnly(true)
        vm.setModernProgressDismissOnClickOutside(true)
        #expect(vm.preferences.modernProgressManualDismissOnly == false)

        vm.setModernProgressManualDismissOnly(true)
        vm.setModernProgressDismissAfterDelay(true)
        #expect(vm.preferences.modernProgressManualDismissOnly == false)

        // Clamping 2...30 seconds.
        vm.setModernProgressDismissDelaySeconds(0)
        #expect(vm.preferences.modernProgressDismissDelaySeconds == 2)
        vm.setModernProgressDismissDelaySeconds(120)
        #expect(vm.preferences.modernProgressDismissDelaySeconds == 30)
    }
}
