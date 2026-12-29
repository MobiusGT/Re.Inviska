import Foundation
import os
@testable import ReInviskaCore
import Testing

@Suite("CompletionNotificationService", .timeLimit(.minutes(1)))
struct CompletionNotificationServiceTests {
    @Test("Opted-out preference never delivers notifications or requests permissions")
    func optedOutIsNoOp() async {
        let delivered = OSAllocatedUnfairLock<[(String, String)]>(initialState: [])
        let service = UserNotificationsCompletionService(
            isBundledApp: { true },
            postNotification: { title, body in
                delivered.withLock { $0.append((title, body)) }
            }
        )

        var prefs = ExtractionPreferences()
        #expect(prefs.sendCompletionNotification == false)
        prefs.sendCompletionNotification = false

        await service.deliverCompletionNotification(
            summary: ExtractionCompletionSummary(totalFiles: 3),
            preferences: prefs,
            isAppActive: false
        )

        #expect(delivered.withLock { $0.isEmpty })
    }

    @Test("Active app suppresses notifications even when opted in")
    func activeAppSuppressesNotification() async {
        let delivered = OSAllocatedUnfairLock<[(String, String)]>(initialState: [])
        let service = UserNotificationsCompletionService(
            isBundledApp: { true },
            postNotification: { title, body in
                delivered.withLock { $0.append((title, body)) }
            }
        )

        var prefs = ExtractionPreferences()
        prefs.sendCompletionNotification = true

        await service.deliverCompletionNotification(
            summary: ExtractionCompletionSummary(totalFiles: 4),
            preferences: prefs,
            isAppActive: true
        )

        #expect(delivered.withLock { $0.isEmpty })
    }

    @Test("Cancelled runs suppress completion notifications")
    func cancelledRunSuppressed() async {
        let delivered = OSAllocatedUnfairLock<[(String, String)]>(initialState: [])
        let service = UserNotificationsCompletionService(
            isBundledApp: { true },
            postNotification: { title, body in
                delivered.withLock { $0.append((title, body)) }
            }
        )

        var prefs = ExtractionPreferences()
        prefs.sendCompletionNotification = true

        await service.deliverCompletionNotification(
            summary: ExtractionCompletionSummary(totalFiles: 2, wasCancelled: true),
            preferences: prefs,
            isAppActive: false
        )

        #expect(delivered.withLock { $0.isEmpty })
    }

    @Test("Delivers concise background completion payloads for success, warnings, and errors")
    func backgroundDeliveryPayloads() async {
        let delivered = OSAllocatedUnfairLock<[(String, String)]>(initialState: [])
        let service = UserNotificationsCompletionService(
            isBundledApp: { true },
            postNotification: { title, body in
                delivered.withLock { $0.append((title, body)) }
            }
        )

        var prefs = ExtractionPreferences()
        prefs.sendCompletionNotification = true

        await service.deliverCompletionNotification(
            summary: ExtractionCompletionSummary(totalFiles: 3),
            preferences: prefs,
            isAppActive: false
        )
        await service.deliverCompletionNotification(
            summary: ExtractionCompletionSummary(totalFiles: 2, warningFiles: 1),
            preferences: prefs,
            isAppActive: false
        )
        await service.deliverCompletionNotification(
            summary: ExtractionCompletionSummary(totalFiles: 5, failedFiles: 2),
            preferences: prefs,
            isAppActive: false
        )

        let items = delivered.withLock { $0 }
        #expect(items.count == 3)
        #expect(items[0].0 == "Extraction Complete")
        #expect(items[0].1.contains("3 files"))
        #expect(items[1].0 == "Extraction Complete")
        #expect(items[1].1.contains("warnings"))
        #expect(items[2].0 == "Extraction Finished with Errors")
        #expect(items[2].1.contains("2 files failed"))
    }

    @Test("Live service stays safe inside unbundled swift test runner without touching UNUserNotificationCenter")
    func unbundledSafetyInSwiftTest() async {
        #expect(UserNotificationsCompletionService.isRunningInAppBundle() == false)

        let liveService = UserNotificationsCompletionService()
        var prefs = ExtractionPreferences()
        prefs.sendCompletionNotification = true

        // Must return cleanly without throwing an Objective-C exception.
        await liveService.deliverCompletionNotification(
            summary: ExtractionCompletionSummary(totalFiles: 1),
            preferences: prefs,
            isAppActive: false
        )
    }

    @Test("AppViewModel wires completion notifications honoring opt-in preference and app active state")
    @MainActor
    func viewModelIntegration() async throws {
        struct RecordingNotificationService: CompletionNotificationDelivering {
            let calls: OSAllocatedUnfairLock<[(ExtractionCompletionSummary, Bool, Bool)]>

            func deliverCompletionNotification(
                summary: ExtractionCompletionSummary,
                preferences: ExtractionPreferences,
                isAppActive: Bool
            ) async {
                calls.withLock { $0.append((summary, preferences.sendCompletionNotification, isAppActive)) }
            }
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-notif-vm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let mockOK = work.appendingPathComponent("mock-mkvextract-ok")
        try "#!/bin/sh\necho '#GUI#progress 100%'\nexit 0\n".write(to: mockOK, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mockOK.path)

        let mkv = work.appendingPathComponent("Episode.mkv")
        try Data("dummy".utf8).write(to: mkv)

        let recorded = OSAllocatedUnfairLock<[(ExtractionCompletionSummary, Bool, Bool)]>(initialState: [])
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let vm = AppViewModel(
            userDefaults: scratch.defaults,
            completionNotificationService: RecordingNotificationService(calls: recorded),
            sleepForDuration: { _ in try await Task.sleep(for: .seconds(60)) },
            isAppActive: { false }
        )
        vm.toolDiscovery = ToolDiscoveryResult(
            mkvmergeURL: work.appendingPathComponent("unused"),
            mkvextractURL: mockOK,
            source: .customDirectory,
            installedVersion: "99.0"
        )
        vm.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
        vm.preferences.sendCompletionNotification = true
        vm.files = [
            MKVFile(
                url: mkv,
                tracks: [
                    MKVTrack(id: 0, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", isSelected: true)
                ]
            )
        ]

        vm.beginExtraction()
        await vm.waitForActiveExtraction()
        vm.dismissModernProgressTray()

        let entries = recorded.withLock { $0 }
        #expect(entries.count == 1)
        #expect(entries[0].0 == ExtractionCompletionSummary(totalFiles: 1, failedFiles: 0, warningFiles: 0, wasCancelled: false))
        #expect(entries[0].1 == true)
        #expect(entries[0].2 == false)
    }

    @Test("A run started while a notification is pending keeps its state and stays cancellable")
    @MainActor
    func pendingNotificationDoesNotClobberNextRun() async throws {
        struct GatedNotificationService: CompletionNotificationDelivering {
            let began: AsyncStream<Void>.Continuation
            let release: AsyncStream<Void>

            func deliverCompletionNotification(
                summary: ExtractionCompletionSummary, preferences: ExtractionPreferences, isAppActive: Bool
            ) async {
                began.yield()
                for await _ in release { break }
            }
        }

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-notif-gate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        func tools(_ name: String, _ body: String) throws -> ToolDiscoveryResult {
            let url = work.appendingPathComponent(name)
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return ToolDiscoveryResult(
                mkvmergeURL: work.appendingPathComponent("unused"), mkvextractURL: url,
                source: .customDirectory, installedVersion: "99.0"
            )
        }

        let began = AsyncStream<Void>.makeStream(), release = AsyncStream<Void>.makeStream()
        let scratch = try IsolatedTestDefaults()
        defer { scratch.tearDown() }
        let model = AppViewModel(
            userDefaults: scratch.defaults,
            completionNotificationService: GatedNotificationService(began: began.continuation, release: release.stream),
            sleepForDuration: { _ in try await Task.sleep(for: .seconds(60)) },
            isAppActive: { false }
        )
        model.outputDirectoryPath = work.appendingPathComponent("out", isDirectory: true).path
        model.files = [MKVFile(
            url: work.appendingPathComponent("Episode.mkv"),
            tracks: [MKVTrack(id: 0, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8", isSelected: true)]
        )]

        model.toolDiscovery = try tools("mock-ok", "exit 0")
        model.beginExtraction()
        // Runs up to its first suspension, so it waits on the first run even after a second one starts.
        let firstRun = Task.immediate { await model.waitForActiveExtraction() }
        for await _ in began.stream { break }

        model.toolDiscovery = try tools("mock-slow", "exec sleep 20")
        model.beginExtraction()
        let secondRunID = try #require(model.activeExtractionRunID)
        release.continuation.finish()
        await firstRun.value

        #expect(model.activeExtractionRunID == secondRunID)
        #expect(model.isExtracting)
        model.cancelExtraction()
        await model.waitForActiveExtraction()
        #expect(model.batchRunState == .cancelled)
        #expect(model.activeExtractionRunID == nil)
        model.dismissModernProgressTray()
    }
}
