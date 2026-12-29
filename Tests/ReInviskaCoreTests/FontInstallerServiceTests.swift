import Foundation
import os
import ReInviskaCore
import Testing

@Suite("FontInstallerService", .timeLimit(.minutes(1)))
struct FontInstallerServiceTests {
    private static func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-fontinst-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Copies valid fonts into isolated temp directory, sanitizes filenames, and invokes registrar")
    func copySanitizeAndRegister() async throws {
        let root = try Self.makeTempDir("basic")
        defer { try? FileManager.default.removeItem(at: root) }
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let fontsDir = root.appendingPathComponent("fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let fontA = srcDir.appendingPathComponent("NotoSans.ttf")
        let fontB = srcDir.appendingPathComponent("Display.otf")
        try Data("FAKE-TTF-BYTES-A".utf8).write(to: fontA)
        try Data("FAKE-OTF-BYTES-B".utf8).write(to: fontB)

        let recordedURLs = OSAllocatedUnfairLock<[URL]>(initialState: [])
        let service = FontInstallerService(
            targetFontsDirectory: fontsDir,
            registerFonts: { urls in
                recordedURLs.withLock { $0.append(contentsOf: urls) }
                return [:]
            }
        )

        let summary = try await service.installFonts([
            FontInstallCandidate(sourceURL: fontA, preferredFileName: "NotoSans.ttf", contentType: "font/ttf"),
            FontInstallCandidate(sourceURL: fontB, preferredFileName: "../.hidden:Evil.otf", contentType: "font/otf")
        ])

        #expect(summary.installedCount == 2)
        #expect(summary.failedCount == 0)
        #expect(summary.rejectedCount == 0)

        let installedPaths = summary.installedURLs.map(\.lastPathComponent)
        #expect(installedPaths == ["NotoSans.ttf", "__.hidden_Evil.otf"])

        for url in summary.installedURLs {
            #expect(FileManager.default.fileExists(atPath: url.path))
            #expect(url.deletingLastPathComponent().standardizedFileURL.path == fontsDir.standardizedFileURL.path)
            #expect(!FilenameFormatter.hasLeadingDot(url.lastPathComponent))
        }

        let registered = recordedURLs.withLock { $0 }
        #expect(registered == summary.installedURLs)
    }

    @Test("Rejects non-font files without copying or invoking registrar")
    func rejectsNonFontFiles() async throws {
        let root = try Self.makeTempDir("nonfont")
        defer { try? FileManager.default.removeItem(at: root) }
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let fontsDir = root.appendingPathComponent("fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let textFile = srcDir.appendingPathComponent("readme.txt")
        let scriptFile = srcDir.appendingPathComponent("run.sh")
        let coverFile = srcDir.appendingPathComponent("cover.jpg")
        for file in [textFile, scriptFile, coverFile] {
            try Data("not a font".utf8).write(to: file)
        }

        let registerCalls = OSAllocatedUnfairLock<Int>(initialState: 0)
        let service = FontInstallerService(
            targetFontsDirectory: fontsDir,
            registerFonts: { _ in
                registerCalls.withLock { $0 += 1 }
                return [:]
            }
        )

        let summary = try await service.installFonts(from: [textFile, scriptFile, coverFile])
        #expect(summary.installedCount == 0)
        #expect(summary.rejectedCount == 3)
        #expect(registerCalls.withLock { $0 } == 0)
        let dirContents = (try? FileManager.default.contentsOfDirectory(atPath: fontsDir.path)) ?? []
        #expect(dirContents.isEmpty)
    }

    @Test("Rejects symlinked sources, destination symlinks, destination hard links, and symlinked target folder")
    func symlinkAndHardLinkSafety() async throws {
        let root = try Self.makeTempDir("links")
        defer { try? FileManager.default.removeItem(at: root) }
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let fontsDir = root.appendingPathComponent("fonts", isDirectory: true)
        let outsideDir = root.appendingPathComponent("outside", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: fontsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let realFont = srcDir.appendingPathComponent("Real.ttf")
        try Data("REAL-FONT".utf8).write(to: realFont)

        // 1. Symlink source rejected.
        let symlinkSource = srcDir.appendingPathComponent("Alias.ttf")
        try fm.createSymbolicLink(at: symlinkSource, withDestinationURL: realFont)

        // 2. Destination symlink planted inside fontsDir rejected without touching outside target.
        let outsideTarget = outsideDir.appendingPathComponent("victim.txt")
        try Data("KEEP-ME".utf8).write(to: outsideTarget)
        let plantedSymlink = fontsDir.appendingPathComponent("SymlinkDest.ttf")
        try fm.createSymbolicLink(at: plantedSymlink, withDestinationURL: outsideTarget)

        // 3. Destination hard link rejected.
        let hardLinkPartner = outsideDir.appendingPathComponent("partner.ttf")
        try Data("ORIGINAL-HARDLINK".utf8).write(to: hardLinkPartner)
        let plantedHardLink = fontsDir.appendingPathComponent("HardLinkDest.ttf")
        try fm.linkItem(at: hardLinkPartner, to: plantedHardLink)

        let service = FontInstallerService(
            targetFontsDirectory: fontsDir,
            registerFonts: { _ in [:] }
        )

        let summary = try await service.installFonts([
            FontInstallCandidate(sourceURL: symlinkSource),
            FontInstallCandidate(sourceURL: realFont, preferredFileName: "SymlinkDest.ttf"),
            FontInstallCandidate(sourceURL: realFont, preferredFileName: "HardLinkDest.ttf")
        ], collisionBehavior: .overwrite)

        #expect(summary.installedCount == 0)
        #expect(summary.rejectedCount == 3)
        #expect(try Data(contentsOf: outsideTarget) == Data("KEEP-ME".utf8))
        #expect(try Data(contentsOf: hardLinkPartner) == Data("ORIGINAL-HARDLINK".utf8))

        // 4. Target fonts directory itself being a symlink throws unsafeDestinationFile.
        let symlinkFontsDir = root.appendingPathComponent("FontsAlias", isDirectory: true)
        try fm.createSymbolicLink(at: symlinkFontsDir, withDestinationURL: outsideDir)
        let symlinkService = FontInstallerService(
            targetFontsDirectory: symlinkFontsDir,
            registerFonts: { _ in [:] }
        )
        await #expect(throws: FontInstallerError.unsafeDestinationFile(path: symlinkFontsDir.standardizedFileURL.path)) {
            _ = try await symlinkService.installFonts(from: [realFont])
        }
    }

    @Test("Handles identical existing fonts and distinct-byte collisions under skip, autoRename, and overwrite")
    func collisionHandlingAndRegistrarFailures() async throws {
        let root = try Self.makeTempDir("collisions")
        defer { try? FileManager.default.removeItem(at: root) }
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        let fontsDir = root.appendingPathComponent("fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fontsDir, withIntermediateDirectories: true)

        let fontV1 = srcDir.appendingPathComponent("Roboto.ttf")
        let fontV2 = srcDir.appendingPathComponent("Roboto_new.ttf")
        try Data("FONT-VERSION-1".utf8).write(to: fontV1)
        try Data("FONT-VERSION-2".utf8).write(to: fontV2)

        let existingDest = fontsDir.appendingPathComponent("Roboto.ttf")
        try Data("FONT-VERSION-1".utf8).write(to: existingDest)

        let service = FontInstallerService(
            targetFontsDirectory: fontsDir,
            registerFonts: { _ in [:] }
        )

        // 1. Identical bytes -> alreadyInstalled.
        let identical = try await service.installFonts(from: [fontV1], collisionBehavior: .autoRename)
        #expect(identical.alreadyInstalledCount == 1)
        #expect(identical.installedCount == 0)

        // 2. Distinct bytes + skip -> skipped, original untouched.
        let skipped = try await service.installFonts(
            [FontInstallCandidate(sourceURL: fontV2, preferredFileName: "Roboto.ttf")],
            collisionBehavior: .skip
        )
        #expect(skipped.skippedCount == 1)
        #expect(try Data(contentsOf: existingDest) == Data("FONT-VERSION-1".utf8))

        // 3. Distinct bytes + autoRename -> installed as Roboto (1).ttf.
        let renamed = try await service.installFonts(
            [FontInstallCandidate(sourceURL: fontV2, preferredFileName: "Roboto.ttf")],
            collisionBehavior: .autoRename
        )
        #expect(renamed.installedCount == 1)
        #expect(renamed.installedURLs.first?.lastPathComponent == "Roboto (1).ttf")
        #expect(try Data(contentsOf: existingDest) == Data("FONT-VERSION-1".utf8))

        // 4. Distinct bytes + overwrite -> replaces existingDest atomically.
        let overwritten = try await service.installFonts(
            [FontInstallCandidate(sourceURL: fontV2, preferredFileName: "Roboto.ttf")],
            collisionBehavior: .overwrite
        )
        #expect(overwritten.installedCount == 1)
        #expect(try Data(contentsOf: existingDest) == Data("FONT-VERSION-2".utf8))

        // 5. Registrar error maps to failed status.
        let fontV3 = srcDir.appendingPathComponent("Broken.ttf")
        try Data("BROKEN-FONT".utf8).write(to: fontV3)
        let failingService = FontInstallerService(
            targetFontsDirectory: fontsDir,
            registerFonts: { urls in
                Dictionary(uniqueKeysWithValues: urls.map { ($0, "CoreText rejected font") })
            }
        )
        let failed = try await failingService.installFonts(from: [fontV3])
        #expect(failed.failedCount == 1)
        #expect(failed.installedCount == 0)
    }

    @Test("Registration failures reported under two spellings of one path do not trap")
    func duplicateRegistrationFailures() async throws {
        let root = try Self.makeTempDir("duplicates")
        defer { try? FileManager.default.removeItem(at: root) }
        let font = root.appendingPathComponent("Broken.ttf")
        try Data("BROKEN".utf8).write(to: font)
        let service = FontInstallerService(
            targetFontsDirectory: root.appendingPathComponent("fonts", isDirectory: true),
            registerFonts: { urls in
                var failures: [URL: String] = [:]
                for url in urls {
                    let folder = url.deletingLastPathComponent().path
                    failures[url] = "rejected"
                    failures[URL(fileURLWithPath: "\(folder)/./\(url.lastPathComponent)")] = "rejected"
                }
                #expect(failures.count == urls.count * 2)
                return failures
            }
        )

        let summary = try await service.installFonts(from: [font])
        #expect(summary.failedCount == 1)
    }
}
