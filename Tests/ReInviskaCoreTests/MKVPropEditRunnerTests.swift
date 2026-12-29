import Foundation
import os
@testable import ReInviskaCore
import Testing

@Suite("MKVPropEditRunner", .timeLimit(.minutes(1)))
struct MKVPropEditRunnerTests {
    private let tool = URL(fileURLWithPath: "/usr/bin/true")

    private func track(
        _ id: Int = 0, number: Int? = nil, name: String? = nil,
        ietf: String? = nil, selected: Bool = true
    ) -> MKVTrack {
        MKVTrack(
            id: id, type: .subtitles, typeIndex: 1, codec: "SRT", codecID: "S_TEXT/UTF8",
            trackName: name, language: "eng", languageIETF: ietf, trackNumber: number, isSelected: selected
        )
    }

    @Test("Only the four allowed changes are emitted, in file and track order, with display-only quoting")
    func dryRun() throws {
        let source = MKVFile(
            url: URL(fileURLWithPath: "/Videos/It's Mine.mkv"),
            tracks: [track(0, number: 42, name: "Old"), track(1, selected: false), track(2)]
        )
        let patch = TrackPropertyEditPatch(
            language: " jpn ", isDefault: true, nameChange: .set("It's --delete title"), isForced: true
        )
        let plans = MKVPropEditRunner.buildPlans(files: [source], patch: patch)
        #expect(plans.changedFileCount == 1)
        #expect(plans.changedTrackCount == 2)
        let plan = try #require(plans.first)
        let changes = [
            "--set", "language=jpn", "--set", "flag-default=1", "--set", "name=It's --delete title",
            "--set", "flag-forced=1"
        ]
        let expected = [source.url.path, "--edit", "track:@42"] + changes + ["--edit", "track:3"] + changes
        #expect(plan.arguments == expected)
        #expect(plan.shellEscapedCommand.hasPrefix("mkvpropedit '/Videos/It'\\''s Mine.mkv' "))
        #expect(plan.shellEscapedCommand.contains("'name=It'\\''s --delete title'"))
        let diff = try #require(plan.tracks.first)
        #expect(diff.fields.map(\.field) == ["Language", "Default", "Track Name", "Forced"])
        #expect(diff.fields.map(\.before) == ["eng", "No", "Old", "No"])
        #expect(diff.fields.map(\.after) == ["jpn", "Yes", "It's --delete title", "Yes"])
    }

    @Test("Explicit selection omits matching fields, tracks and files, including equivalent ISO codes")
    func noOps() throws {
        let a = MKVFile(url: URL(fileURLWithPath: "/a.mkv"), tracks: [
            track(0, ietf: "en"), track(1, name: "Remove", selected: false), track(2, name: "Keep")
        ])
        let b = MKVFile(url: URL(fileURLWithPath: "/b.mkv"), tracks: [track()])
        let patch = TrackPropertyEditPatch(language: "eng", isDefault: false, nameChange: .clear, isForced: false)
        let plans = MKVPropEditRunner.buildPlans(
            files: [a, b], selectedTrackIDsByFile: [a.id: [0, 1], b.id: [0]], patch: patch
        )
        #expect(plans.changedFileCount == 1)
        #expect(plans.changedTrackCount == 1)
        #expect(plans.first?.arguments == ["/a.mkv", "--edit", "track:2", "--delete", "name"])
        #expect(MKVPropEditRunner.buildPlans(files: [a], patch: .init()).isEmpty)
        let matching = MKVPropEditRunner.buildPlans(
            files: [a], selectedTrackIDsByFile: [a.id: [2]], patch: .init(nameChange: .set("Keep"))
        )
        #expect(matching.isEmpty)
    }

    @Test("BCP 47 preserves regional distinctions and case-insensitive no-ops")
    func regionalLanguage() {
        let file = MKVFile(url: URL(fileURLWithPath: "/a.mkv"), tracks: [track(ietf: "en-US")])
        #expect(MKVPropEditRunner.buildPlans(files: [file], patch: .init(language: "en-us")).isEmpty)
        let plan = MKVPropEditRunner.buildPlans(files: [file], patch: .init(language: "en-GB")).first
        #expect(plan?.tracks.first?.fields.first?.before == "en-US")
        #expect(plan?.arguments.last == "language=en-GB")
    }

    @Test("Invalid language blocks the entire patch", arguments: [
        "", "  ", "en US", "en\t", "eng\n", "en\u{0}g", "en\u{202E}", "en--US", "--edit", "en_US"
    ])
    func invalidLanguage(_ code: String) {
        let file = MKVFile(url: URL(fileURLWithPath: "/a.mkv"), tracks: [track()])
        let patch = TrackPropertyEditPatch(language: code, isForced: true)
        #expect(patch.validationError != nil)
        #expect(MKVPropEditRunner.buildPlans(files: [file], patch: patch).isEmpty)
    }

    @Test("Reject invalid identifiers, names, remote URLs and control-tainted paths")
    func invalidInput() throws {
        let badIDs = [track(-1), track(Int.max), track(2, number: 0), track(3, number: -1)]
        let files = [
            MKVFile(url: URL(fileURLWithPath: "/a.mkv"), tracks: badIDs),
            MKVFile(url: URL(fileURLWithPath: "/a\nb.mkv"), tracks: [track()]),
            MKVFile(url: URL(fileURLWithPath: "/a\u{0}b.mkv"), tracks: [track()]),
            MKVFile(url: try #require(URL(string: "https://example.invalid/movie.mkv")), tracks: [track()])
        ]
        #expect(MKVPropEditRunner.buildPlans(files: files, patch: .init(isForced: true)).isEmpty)
        #expect(TrackPropertyEditPatch(nameChange: .set("  ")).validationError != nil)
        #expect(TrackPropertyEditPatch(nameChange: .set("a\u{0}b")).validationError != nil)
    }

    private func fixtures(in root: URL) throws -> [MKVFile] {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return try ["one", "two", "three"].map { name in
            let url = root.appendingPathComponent(name + ".mkv")
            try Data().write(to: url)
            return MKVFile(url: url, tracks: [track()])
        }
    }

    @Test("Missing, read-only, symlink, directory and unavailable executable fail before launch")
    func preflight() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        var sources = try fixtures(in: root)
        try fm.removeItem(at: sources[0].url)
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: sources[1].url.path)
        let link = root.appendingPathComponent("link.mkv")
        try fm.createSymbolicLink(at: link, withDestinationURL: sources.removeLast().url)
        sources += [MKVFile(url: link, tracks: [track()]), MKVFile(url: root, tracks: [track()])]
        let runner = MKVPropEditRunner { _, _ in
            Issue.record("Unexpected launch")
            return (0, false, "", "")
        }
        let plans = MKVPropEditRunner.buildPlans(files: sources, patch: .init(isForced: true), mkvpropeditURL: tool)
        let result = await runner.run(plans: plans)
        #expect(result.failureCount == 4)
        #expect(result.results.allSatisfy { $0.executedCommand == nil })
        #expect(result.results.contains { $0.detail.contains("writable") })
        let unavailable = MKVPropEditRunner.buildPlans(files: sources, patch: .init(isForced: true))
        let rejected = await runner.run(plans: unavailable)
        #expect(rejected.results.allSatisfy { $0.detail.contains("unavailable") })
    }

    @Test("A failure does not stop subsequent files, and completed warnings retain diagnostics")
    func runBatch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures(in: root)
        let plans = MKVPropEditRunner.buildPlans(files: files, patch: .init(language: "zh-TW"), mkvpropeditURL: tool)
        let calls = OSAllocatedUnfairLock(initialState: [[String]]())
        let runner = MKVPropEditRunner { url, arguments in
            #expect(url == tool)
            let index = calls.withLock { $0.append(arguments); return $0.count }
            return (Int32(3 - index), false, "out", "err")
        }
        let result = await runner.run(plans: plans)
        #expect(calls.withLock { $0 } == plans.map(\.arguments))
        #expect(result.results.map(\.outcome) == [.failure, .warning, .success])
        #expect(result.results.compactMap(\.executedCommand) == plans.map(\.shellEscapedCommand))
        #expect(result.results.first?.detail.contains("err\nout") == true)
        #expect(result.successCount == 2)
        #expect(result.warningCount == 1)
        #expect(result.failureCount == 1)
    }

    @Test("Cancellation between files preserves completed results")
    func betweenFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures(in: root)
        let plans = MKVPropEditRunner.buildPlans(files: files, patch: .init(isForced: true), mkvpropeditURL: tool)
        let runner = MKVPropEditRunner { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return (0, false, "", "")
        }
        let result = await Task { await runner.run(plans: plans) }.value
        #expect(result.wasCancelled)
        #expect(result.results.map(\.outcome) == [.success])
    }

    @Test("Cancellation during execution stops the next file")
    func cancellation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try fixtures(in: root)
        let plans = MKVPropEditRunner.buildPlans(files: files, patch: .init(isForced: true), mkvpropeditURL: tool)
        let runner = MKVPropEditRunner { _, arguments in
            #expect(arguments == plans[0].arguments)
            withUnsafeCurrentTask { $0?.cancel() }
            try Task.checkCancellation()
            return (0, false, "", "")
        }
        let result = await Task { await runner.run(plans: plans) }.value
        #expect(result.wasCancelled)
        #expect(result.results.map(\.outcome) == [.cancelled])
    }
}
