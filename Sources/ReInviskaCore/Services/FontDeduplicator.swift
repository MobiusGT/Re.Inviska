import CryptoKit
import Foundation

/// Outcome of committing a staged font attachment through `FontDeduplicator`.
public enum FontDeduplicationDisposition: Equatable, Sendable {
    /// New unique font bytes written into the shared `Fonts/` folder.
    case kept(sha256: String, destinationURL: URL)
    /// Duplicate bytes (matching an earlier file in this batch or an identical file already on disk) removed.
    case deduplicated(sha256: String, existingURL: URL)
    /// Different bytes collided with an existing file under `.skip` policy; staged file removed.
    case skipped(sha256: String, existingURL: URL)

    public var sha256: String {
        switch self {
        case .kept(let hash, _), .deduplicated(let hash, _), .skipped(let hash, _):
            hash
        }
    }

    /// URL of the on-disk font file representing this attachment when available (`nil` when `.skipped`
    /// because the existing file on disk has different bytes).
    public var effectiveFontURL: URL? {
        switch self {
        case .kept(_, let url), .deduplicated(_, let url):
            url
        case .skipped:
            nil
        }
    }
}

/// Batch-scoped SHA-256 font deduplicator using streaming `CryptoKit.SHA256` reads (64 KB chunks).
/// Never trusts filename equality alone: identical bytes under different names are deduplicated,
/// while distinct bytes under identical names follow the active `ExistingFileBehavior` collision policy.
public actor FontDeduplicator {
    public static let hashChunkSize: Int = 64 * 1024

    public static let fontExtensions: Set<String> = [
        "ttf", "otf", "ttc", "otc", "woff", "woff2"
    ]

    public static let fontMIMETypes: Set<String> = [
        "application/x-truetype-font",
        "application/x-font-ttf",
        "application/x-font-truetype",
        "application/x-font-opentype",
        "application/vnd.ms-opentype",
        "application/font-sfnt",
        "application/font-woff",
        "application/font-woff2",
        "application/x-font-woff",
        "application/x-font-otf",
        "application/font-ttf",
        "application/font-otf"
    ]

    private struct BatchHashKey: Hashable, Sendable {
        let outputBasePath: String
        let sha256Hex: String
    }

    private var keptByHash: [BatchHashKey: URL] = [:]
    public private(set) var deduplicatedCount: Int = 0
    public private(set) var keptCount: Int = 0
    public private(set) var skippedCount: Int = 0

    public init() {}

    /// Returns `true` when `attachment` is a font by file extension or MIME type.
    public nonisolated static func isFontAttachment(_ attachment: MKVAttachment) -> Bool {
        isFontAttachment(fileName: attachment.fileName, contentType: attachment.contentType)
    }

    /// Returns `true` when `fileName` has a known font extension or `contentType` is a font MIME type.
    public nonisolated static func isFontAttachment(fileName: String, contentType: String?) -> Bool {
        let ext = (fileName as NSString).pathExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !ext.isEmpty, fontExtensions.contains(ext) {
            return true
        }
        guard let rawMIME = contentType?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawMIME.isEmpty else {
            return false
        }
        let mime = rawMIME
            .split(separator: ";", maxSplits: 1)
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if mime.hasPrefix("font/") {
            return true
        }
        return fontMIMETypes.contains(mime)
    }

    /// Streams `url` in 64 KB chunks through `CryptoKit.SHA256` and returns a lowercase 64-char hex digest.
    public nonisolated static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: hashChunkSize)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Looks up the kept URL recorded for `sha256Hex` in this batch (optionally scoped to `batchOutputBase`).
    public func keptURL(forSHA256 sha256Hex: String, in batchOutputBase: URL? = nil) -> URL? {
        let normalizedHash = sha256Hex.lowercased()
        if let batchOutputBase {
            let basePath = URL(fileURLWithPath: batchOutputBase.path, isDirectory: true).standardizedFileURL.path
            return keptByHash[BatchHashKey(outputBasePath: basePath, sha256Hex: normalizedHash)]
        }
        return keptByHash.first(where: { $0.key.sha256Hex == normalizedHash })?.value
    }

    /// Commits a staged font file from a private temp directory into `<batchOutputBase>/Fonts/`.
    /// - If `sha256` was already recorded in this batch, deletes `stagedURL` and returns `.deduplicated`.
    /// - Otherwise verifies directory containment and link/special-file safety at the target path:
    ///   - If a regular file already exists at the target path with the identical SHA-256, deletes `stagedURL`
    ///     and returns `.deduplicated` without creating a ` (1)` copy.
    ///   - Otherwise applies `collisionBehavior` (`.skip`, `.autoRename`, `.overwrite`) and moves cleanly.
    ///     `.overwrite` auto-renames instead when the existing file belongs to this batch.
    public func commitStagedFont(
        stagedURL: URL,
        attachment: MKVAttachment,
        batchOutputBase: URL,
        collisionBehavior: ExistingFileBehavior
    ) throws -> FontDeduplicationDisposition {
        try commitStagedFont(
            stagedURL: stagedURL,
            fileName: attachment.fileName,
            attachmentID: attachment.id,
            batchOutputBase: batchOutputBase,
            collisionBehavior: collisionBehavior
        )
    }

    /// Commits a staged font file by filename and attachment ID into `<batchOutputBase>/Fonts/`.
    public func commitStagedFont(
        stagedURL: URL,
        fileName: String,
        attachmentID: Int = 0,
        batchOutputBase: URL,
        collisionBehavior: ExistingFileBehavior
    ) throws -> FontDeduplicationDisposition {
        let fm = FileManager.default
        let sha256 = try Self.sha256Hex(ofFileAt: stagedURL)
        let rootOutDir = URL(fileURLWithPath: batchOutputBase.path, isDirectory: true).standardizedFileURL
        let key = BatchHashKey(outputBasePath: rootOutDir.path, sha256Hex: sha256)

        if let existingKept = keptByHash[key],
           fm.fileExists(atPath: existingKept.path) {
            try? fm.removeItem(at: stagedURL)
            deduplicatedCount += 1
            return .deduplicated(sha256: sha256, existingURL: existingKept)
        }

        try fm.createDirectory(at: rootOutDir, withIntermediateDirectories: true)
        let sharedFontsDir = rootOutDir.appendingPathComponent("Fonts", isDirectory: true).standardizedFileURL
        try Self.createContainedDirectory(sharedFontsDir, within: rootOutDir)

        let sanitizedName = FilenameFormatter.attachmentFilename(
            for: MKVAttachment(id: attachmentID, fileName: fileName)
        )
        let targetURL = FilenameFormatter.containedOutputURL(
            in: sharedFontsDir,
            fileName: sanitizedName,
            fallbackFileName: "attachment_\(attachmentID)"
        )

        let existingState = try Self.inspectOutputFile(at: targetURL)
        switch existingState {
        case .missing:
            try Self.moveStagedFile(from: stagedURL, to: targetURL, replacing: false)
            keptByHash[key] = targetURL
            keptCount += 1
            return .kept(sha256: sha256, destinationURL: targetURL)

        case .regularSingleLink:
            let existingHash = try Self.sha256Hex(ofFileAt: targetURL)
            if existingHash == sha256 {
                try? fm.removeItem(at: stagedURL)
                keptByHash[key] = targetURL
                deduplicatedCount += 1
                return .deduplicated(sha256: sha256, existingURL: targetURL)
            }

            // Overwrite applies to fonts already on disk, never to another font from this batch.
            let writtenInThisBatch = keptByHash.contains { entry in
                entry.key.outputBasePath == rootOutDir.path
                    && entry.value.path.lowercased() == targetURL.path.lowercased()
            }
            let effectiveBehavior = collisionBehavior == .overwrite && writtenInThisBatch
                ? ExistingFileBehavior.autoRename
                : collisionBehavior

            switch effectiveBehavior {
            case .skip:
                try? fm.removeItem(at: stagedURL)
                skippedCount += 1
                return .skipped(sha256: sha256, existingURL: targetURL)

            case .overwrite:
                try Self.moveStagedFile(from: stagedURL, to: targetURL, replacing: true)
                keptByHash[key] = targetURL
                keptCount += 1
                return .kept(sha256: sha256, destinationURL: targetURL)

            case .autoRename:
                let uniqueURL = FilenameFormatter.uniqueOutputURL(for: targetURL) { candidate in
                    fm.fileExists(atPath: candidate.path)
                }
                guard uniqueURL.deletingLastPathComponent().standardizedFileURL.path == sharedFontsDir.path else {
                    throw MKVExtractRunnerError.outputDirectoryEscapesContainment(path: uniqueURL.path)
                }
                // Defensively catch dangling symlinks or special files at the newly chosen auto-rename path.
                let candidateState = try Self.inspectOutputFile(at: uniqueURL)
                guard candidateState == .missing else {
                    throw MKVExtractRunnerError.unsafeOutputFile(path: uniqueURL.path)
                }
                try Self.moveStagedFile(from: stagedURL, to: uniqueURL, replacing: false)
                keptByHash[key] = uniqueURL
                keptCount += 1
                return .kept(sha256: sha256, destinationURL: uniqueURL)
            }
        }
    }

    // MARK: - Containment & Link-Safe File Helpers

    private enum OutputFileState {
        case missing
        case regularSingleLink
    }

    /// Inspects `url` without following symlinks; throws `MKVExtractRunnerError.unsafeOutputFile`
    /// for symlinks (including dangling symlinks), hard links (`referenceCount != 1`), directories, or special files.
    private nonisolated static func inspectOutputFile(at url: URL) throws -> OutputFileState {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  attributes[.referenceCount] as? Int == 1 else {
                throw MKVExtractRunnerError.unsafeOutputFile(path: url.path)
            }
            return .regularSingleLink
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        }
    }

    internal nonisolated static func createContainedDirectory(_ directory: URL, within root: URL) throws {
        let rootComponents = root.standardizedFileURL.pathComponents
        let directoryComponents = directory.standardizedFileURL.pathComponents
        guard directoryComponents.starts(with: rootComponents) else {
            throw MKVExtractRunnerError.outputDirectoryEscapesContainment(path: directory.path)
        }

        let resolvedRoot = root.resolvingSymlinksInPath().path
        let rootPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        var current = root.standardizedFileURL
        for component in directoryComponents.dropFirst(rootComponents.count) {
            current = current.appendingPathComponent(component, isDirectory: true)
            try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
            let resolvedCurrent = current.resolvingSymlinksInPath().path
            guard resolvedCurrent.hasPrefix(rootPrefix) else {
                throw MKVExtractRunnerError.outputDirectoryEscapesContainment(path: current.path)
            }
        }
    }

    private nonisolated static func moveStagedFile(
        from stagedURL: URL,
        to destinationURL: URL,
        replacing: Bool
    ) throws {
        let fm = FileManager.default
        if replacing {
            do {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: stagedURL)
                return
            } catch {
                // Fall back cleanly across volumes: copy to sibling temp inside destination folder, then replace.
                let parent = destinationURL.deletingLastPathComponent()
                let siblingTemp = parent.appendingPathComponent(".reinviska-tmp-\(UUID().uuidString)")
                defer { try? fm.removeItem(at: siblingTemp) }
                try fm.copyItem(at: stagedURL, to: siblingTemp)
                _ = try fm.replaceItemAt(destinationURL, withItemAt: siblingTemp)
                try? fm.removeItem(at: stagedURL)
            }
        } else {
            do {
                try fm.moveItem(at: stagedURL, to: destinationURL)
            } catch {
                try fm.copyItem(at: stagedURL, to: destinationURL)
                try? fm.removeItem(at: stagedURL)
            }
        }
    }
}
