import CryptoKit
import Foundation
import ReInviskaCore
import Testing

@Suite("FontDeduplicator")
struct FontDeduplicatorTests {
    @Test(
        "Classifies font attachments by extension and MIME type while excluding non-font attachments",
        arguments: [
            ("Roboto-Regular.ttf", nil, true),
            ("NotoSans.OTF", nil, true),
            ("Hiragino.ttc", nil, true),
            ("CJK.otc", nil, true),
            ("WebFont.woff", nil, true),
            ("WebFont2.woff2", nil, true),
            ("font_no_ext", "application/x-truetype-font", true),
            ("font_mime_param", "font/otf; charset=binary", true),
            ("ms_opentype", "application/vnd.ms-opentype", true),
            ("cover.jpg", "image/jpeg", false),
            ("notes.txt", "text/plain", false),
            ("metadata.xml", nil, false)
        ] as [(String, String?, Bool)]
    )
    func fontClassification(fileName: String, contentType: String?, expected: Bool) {
        let attachment = MKVAttachment(id: 1, fileName: fileName, contentType: contentType, isSelected: true)
        #expect(FontDeduplicator.isFontAttachment(attachment) == expected)
    }

    @Test("Streams multi-chunk SHA-256 identically to CryptoKit.SHA256")
    func streamingSHA256MatchesCryptoKit() throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-sha-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        // 200 KB spans >3 chunks of 64 KB
        let payload = Data((0..<(200 * 1024)).map { UInt8($0 & 0xFF) })
        let fileURL = workDir.appendingPathComponent("large.ttf")
        try payload.write(to: fileURL)

        let expectedHex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let streamedHex = try FontDeduplicator.sha256Hex(ofFileAt: fileURL)
        #expect(streamedHex == expectedHex)
    }

    @Test("Deduplicates identical bytes even under different filenames into shared Fonts/")
    func identicalBytesDifferentFilenamesDeduplicated() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-dedup-same-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        let stageDir = workDir.appendingPathComponent("stage", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let fontBytes = Data("IDENTICAL_FONT_PAYLOAD_V1".utf8)
        let stage1 = stageDir.appendingPathComponent("stage1.ttf")
        let stage2 = stageDir.appendingPathComponent("stage2.ttf")
        try fontBytes.write(to: stage1)
        try fontBytes.write(to: stage2)

        let deduplicator = FontDeduplicator()
        let first = try await deduplicator.commitStagedFont(
            stagedURL: stage1,
            fileName: "Roboto-Regular.ttf",
            attachmentID: 1,
            batchOutputBase: outDir,
            collisionBehavior: .autoRename
        )
        let second = try await deduplicator.commitStagedFont(
            stagedURL: stage2,
            fileName: "Renamed_Roboto_Copy.ttf",
            attachmentID: 2,
            batchOutputBase: outDir,
            collisionBehavior: .autoRename
        )

        let expectedKeptURL = outDir.appendingPathComponent("Fonts/Roboto-Regular.ttf").standardizedFileURL
        guard case .kept(let hash1, let dest1) = first else {
            Issue.record("Expected first commit to be .kept, got \(first)")
            return
        }
        #expect(dest1 == expectedKeptURL)
        #expect(second == .deduplicated(sha256: hash1, existingURL: expectedKeptURL))
        #expect(fm.fileExists(atPath: expectedKeptURL.path))
        #expect(!fm.fileExists(atPath: stage2.path))
        #expect(!fm.fileExists(atPath: outDir.appendingPathComponent("Fonts/Renamed_Roboto_Copy.ttf").path))
        #expect(await deduplicator.keptCount == 1)
        #expect(await deduplicator.deduplicatedCount == 1)
        #expect(await deduplicator.keptURL(forSHA256: hash1, in: outDir) == expectedKeptURL)
    }

    @Test(
        "Distinct bytes with identical filenames are never conflated and honor collision policies",
        arguments: ExistingFileBehavior.allCases
    )
    func distinctBytesSameFilenameHonorsCollisionPolicy(behavior: ExistingFileBehavior) async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-dedup-diff-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        let stageDir = workDir.appendingPathComponent("stage", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let bytesV1 = Data("FONT_VERSION_ONE".utf8)
        let bytesV2 = Data("FONT_VERSION_TWO_DIFFERENT".utf8)
        let stage1 = stageDir.appendingPathComponent("v1.ttf")
        let stage2 = stageDir.appendingPathComponent("v2.ttf")
        try bytesV1.write(to: stage1)
        try bytesV2.write(to: stage2)

        let deduplicator = FontDeduplicator()
        let first = try await deduplicator.commitStagedFont(
            stagedURL: stage1,
            fileName: "CustomFont.ttf",
            attachmentID: 1,
            batchOutputBase: outDir,
            collisionBehavior: behavior
        )
        let second = try await deduplicator.commitStagedFont(
            stagedURL: stage2,
            fileName: "CustomFont.ttf",
            attachmentID: 2,
            batchOutputBase: outDir,
            collisionBehavior: behavior
        )

        let primaryURL = outDir.appendingPathComponent("Fonts/CustomFont.ttf").standardizedFileURL
        let renamedURL = outDir.appendingPathComponent("Fonts/CustomFont (1).ttf").standardizedFileURL
        #expect(first.effectiveFontURL == primaryURL)

        switch behavior {
        case .autoRename:
            guard case .kept(_, let dest2) = second else {
                Issue.record("Expected .autoRename to keep renamed copy, got \(second)")
                return
            }
            #expect(dest2 == renamedURL)
            #expect(try Data(contentsOf: primaryURL) == bytesV1)
            #expect(try Data(contentsOf: renamedURL) == bytesV2)
        case .skip:
            guard case .skipped(_, let existing) = second else {
                Issue.record("Expected .skip to skip distinct collision, got \(second)")
                return
            }
            #expect(existing == primaryURL)
            #expect(second.effectiveFontURL == nil)
            #expect(try Data(contentsOf: primaryURL) == bytesV1)
            #expect(!fm.fileExists(atPath: stage2.path))
            #expect(!fm.fileExists(atPath: renamedURL.path))
        case .overwrite:
            // Overwrite must never replace another font extracted by the same batch.
            guard case .kept(_, let dest2) = second else {
                Issue.record("Expected .overwrite to keep both batch fonts, got \(second)")
                return
            }
            #expect(dest2 == renamedURL)
            #expect(try Data(contentsOf: primaryURL) == bytesV1)
            #expect(try Data(contentsOf: renamedURL) == bytesV2)
            #expect(await deduplicator.keptURL(forSHA256: first.sha256, in: outDir) == primaryURL)
        }
    }

    @Test("Overwrite replaces a font from an earlier run but keeps batch fonts whose names differ only by case")
    func overwriteIsLimitedToEarlierRuns() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-dedup-case-\(UUID().uuidString)", isDirectory: true)
        let fontsDir = workDir.appendingPathComponent("out/Fonts", isDirectory: true)
        try fm.createDirectory(at: fontsDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }
        try Data("EARLIER RUN".utf8).write(to: fontsDir.appendingPathComponent("Arial.ttf"))

        let deduplicator = FontDeduplicator()
        func commit(_ name: String, _ bytes: String) async throws -> FontDeduplicationDisposition {
            let staged = workDir.appendingPathComponent(UUID().uuidString)
            try Data(bytes.utf8).write(to: staged)
            return try await deduplicator.commitStagedFont(
                stagedURL: staged,
                fileName: name,
                batchOutputBase: workDir.appendingPathComponent("out", isDirectory: true),
                collisionBehavior: .overwrite
            )
        }

        let first = try await commit("Arial.ttf", "ONE")
        let second = try await commit("arial.ttf", "TWO")
        let repeated = try await commit("Arial.ttf", "ONE")

        #expect(first.effectiveFontURL?.lastPathComponent == "Arial.ttf")
        #expect(try Data(contentsOf: #require(first.effectiveFontURL)) == Data("ONE".utf8))
        #expect(try Data(contentsOf: #require(second.effectiveFontURL)) == Data("TWO".utf8))
        #expect(repeated.effectiveFontURL == first.effectiveFontURL)
        #expect(try fm.contentsOfDirectory(atPath: fontsDir.path).count == 2)
    }

    @Test("Reuses a pre-existing identical file in Fonts/ without creating a (1) copy")
    func preexistingIdenticalFileReusedWithoutRename() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-dedup-pre-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        let fontsDir = outDir.appendingPathComponent("Fonts", isDirectory: true)
        let stageDir = workDir.appendingPathComponent("stage", isDirectory: true)
        try fm.createDirectory(at: fontsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let bytes = Data("ALREADY_EXTRACTED_FONT_BYTES".utf8)
        let existingURL = fontsDir.appendingPathComponent("Inter.ttf").standardizedFileURL
        try bytes.write(to: existingURL)

        let stagedURL = stageDir.appendingPathComponent("Inter.ttf")
        try bytes.write(to: stagedURL)

        let deduplicator = FontDeduplicator()
        let result = try await deduplicator.commitStagedFont(
            stagedURL: stagedURL,
            fileName: "Inter.ttf",
            attachmentID: 1,
            batchOutputBase: outDir,
            collisionBehavior: .autoRename
        )

        guard case .deduplicated(_, let matchedURL) = result else {
            Issue.record("Expected .deduplicated against pre-existing identical file, got \(result)")
            return
        }
        #expect(matchedURL == existingURL)
        #expect(!fm.fileExists(atPath: fontsDir.appendingPathComponent("Inter (1).ttf").path))
        #expect(!fm.fileExists(atPath: stagedURL.path))
    }

    @Test(
        "Rejects symlinked Fonts/ folder, symlink/hard-link targets, and dangling auto-rename targets",
        arguments: ["fontsDirSymlink", "targetSymlink", "targetDangling", "targetHardLink", "autoRenameDangling"]
    )
    func containmentAndLinkGuards(kind: String) async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-dedup-sec-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        let fontsDir = outDir.appendingPathComponent("Fonts", isDirectory: true)
        let stageDir = workDir.appendingPathComponent("stage", isDirectory: true)
        let outside = workDir.appendingPathComponent("outside")
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let staged = stageDir.appendingPathComponent("Font.ttf")
        try Data("NEW_FONT_BYTES".utf8).write(to: staged)

        let expectedError: MKVExtractRunnerError
        switch kind {
        case "fontsDirSymlink":
            try fm.createDirectory(at: outside, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: fontsDir, withDestinationURL: outside)
            expectedError = .outputDirectoryEscapesContainment(path: fontsDir.standardizedFileURL.path)

        case "targetSymlink":
            try fm.createDirectory(at: fontsDir, withIntermediateDirectories: false)
            try Data("outside".utf8).write(to: outside)
            let target = fontsDir.appendingPathComponent("Font.ttf").standardizedFileURL
            try fm.createSymbolicLink(at: target, withDestinationURL: outside)
            expectedError = .unsafeOutputFile(path: target.path)

        case "targetDangling":
            try fm.createDirectory(at: fontsDir, withIntermediateDirectories: false)
            let target = fontsDir.appendingPathComponent("Font.ttf").standardizedFileURL
            try fm.createSymbolicLink(at: target, withDestinationURL: outside)
            expectedError = .unsafeOutputFile(path: target.path)

        case "targetHardLink":
            try fm.createDirectory(at: fontsDir, withIntermediateDirectories: false)
            try Data("outside".utf8).write(to: outside)
            let target = fontsDir.appendingPathComponent("Font.ttf").standardizedFileURL
            try fm.linkItem(at: outside, to: target)
            expectedError = .unsafeOutputFile(path: target.path)

        case "autoRenameDangling":
            try fm.createDirectory(at: fontsDir, withIntermediateDirectories: false)
            try Data("DIFFERENT_EXISTING".utf8).write(to: fontsDir.appendingPathComponent("Font.ttf"))
            let renamedTarget = fontsDir.appendingPathComponent("Font (1).ttf").standardizedFileURL
            try fm.createSymbolicLink(at: renamedTarget, withDestinationURL: outside)
            expectedError = .unsafeOutputFile(path: renamedTarget.path)

        default:
            Issue.record("Unexpected kind \(kind)")
            return
        }

        let deduplicator = FontDeduplicator()
        await #expect(throws: expectedError) {
            _ = try await deduplicator.commitStagedFont(
                stagedURL: staged,
                fileName: "Font.ttf",
                attachmentID: 1,
                batchOutputBase: outDir,
                collisionBehavior: .autoRename
            )
        }
    }

    @Test("Sanitizes traversal and dotfile attachment names strictly inside shared Fonts/")
    func traversalAndDotfileContainment() async throws {
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("reinviska-dedup-trav-\(UUID().uuidString)", isDirectory: true)
        let outDir = workDir.appendingPathComponent("out", isDirectory: true)
        let stageDir = workDir.appendingPathComponent("stage", isDirectory: true)
        try fm.createDirectory(at: stageDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: workDir) }

        let staged1 = stageDir.appendingPathComponent("s1.ttf")
        let staged2 = stageDir.appendingPathComponent("s2.ttf")
        try Data("FONT_ONE".utf8).write(to: staged1)
        try Data("FONT_TWO".utf8).write(to: staged2)

        let deduplicator = FontDeduplicator()
        let res1 = try await deduplicator.commitStagedFont(
            stagedURL: staged1,
            fileName: "../../.zshrc.ttf",
            attachmentID: 1,
            batchOutputBase: outDir,
            collisionBehavior: .autoRename
        )
        let res2 = try await deduplicator.commitStagedFont(
            stagedURL: staged2,
            fileName: ".\u{034F}hidden.ttf",
            attachmentID: 2,
            batchOutputBase: outDir,
            collisionBehavior: .autoRename
        )

        let sharedFontsDir = outDir.appendingPathComponent("Fonts", isDirectory: true).standardizedFileURL
        for url in [try #require(res1.effectiveFontURL), try #require(res2.effectiveFontURL)] {
            #expect(url.deletingLastPathComponent().standardizedFileURL == sharedFontsDir)
            #expect(!FilenameFormatter.hasLeadingDot(url.lastPathComponent))
            #expect(!url.pathComponents.contains(".."))
        }
    }
}
