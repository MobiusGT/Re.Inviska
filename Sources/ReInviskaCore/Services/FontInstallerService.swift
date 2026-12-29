import CoreText
import Foundation
import os

/// Errors thrown by `FontInstallerService` when validation or containment fails.
public enum FontInstallerError: Error, LocalizedError, Equatable, Sendable {
    case invalidTargetDirectory(path: String)
    case destinationEscapesContainment(path: String)
    case unsafeDestinationFile(path: String)

    public var errorDescription: String? {
        switch self {
        case .invalidTargetDirectory(let path):
            "Invalid target fonts directory: \(path)"
        case .destinationEscapesContainment(let path):
            "Refusing to install font at \(path): destination escapes the fonts folder."
        case .unsafeDestinationFile(let path):
            "Refusing to overwrite a link or special file at \(path)."
        }
    }
}

/// Candidate font file to install into the user's Fonts folder.
public struct FontInstallCandidate: Equatable, Sendable {
    public let sourceURL: URL
    public let preferredFileName: String?
    public let contentType: String?

    public init(
        sourceURL: URL,
        preferredFileName: String? = nil,
        contentType: String? = nil
    ) {
        self.sourceURL = sourceURL
        self.preferredFileName = preferredFileName
        self.contentType = contentType
    }
}

/// Outcome for a single candidate font file during installation.
public enum FontInstallItemStatus: Equatable, Sendable {
    case installed(destinationURL: URL)
    case alreadyInstalled(destinationURL: URL)
    case skipped(reason: String)
    case rejected(reason: String)
    case failed(reason: String)
}

/// Per-file result produced by `FontInstallerService`.
public struct FontInstallItemResult: Equatable, Sendable {
    public let sourceURL: URL
    public let destinationURL: URL?
    public let status: FontInstallItemStatus

    public init(sourceURL: URL, destinationURL: URL?, status: FontInstallItemStatus) {
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.status = status
    }
}

/// Aggregated summary of a batch font installation request.
public struct FontInstallSummary: Equatable, Sendable {
    public let results: [FontInstallItemResult]

    public init(results: [FontInstallItemResult]) {
        self.results = results
    }

    public var installedURLs: [URL] {
        results.compactMap { result in
            if case .installed(let url) = result.status {
                return url
            }
            return nil
        }
    }

    public var installedCount: Int {
        results.count { if case .installed = $0.status { true } else { false } }
    }

    public var alreadyInstalledCount: Int {
        results.count { if case .alreadyInstalled = $0.status { true } else { false } }
    }

    public var skippedCount: Int {
        results.count { if case .skipped = $0.status { true } else { false } }
    }

    public var rejectedCount: Int {
        results.count { if case .rejected = $0.status { true } else { false } }
    }

    public var failedCount: Int {
        results.count { if case .failed = $0.status { true } else { false } }
    }
}

/// Copies selected font attachments safely into a target Fonts folder (default `~/Library/Fonts`)
/// and registers them persistently for the current user via CoreText (`CTFontManagerRegisterFontURLs`).
public struct FontInstallerService: Sendable {
    /// Closure registering copied font URLs and returning a map of `URL -> failure message`
    /// for any font that failed registration (empty map indicates full success).
    public typealias FontRegistrar = @Sendable ([URL]) async -> [URL: String]

    public let targetFontsDirectory: URL
    private let registerFonts: FontRegistrar

    public static var defaultUserFontsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Fonts", isDirectory: true)
    }

    public init(
        targetFontsDirectory: URL = FontInstallerService.defaultUserFontsDirectory,
        registerFonts: @escaping FontRegistrar = FontInstallerService.liveRegisterPersistentFonts(_:)
    ) {
        self.targetFontsDirectory = targetFontsDirectory
        self.registerFonts = registerFonts
    }

    /// Installs font files at `urls` into `targetFontsDirectory` and registers newly installed files.
    public func installFonts(
        from urls: [URL],
        collisionBehavior: ExistingFileBehavior = .autoRename
    ) async throws -> FontInstallSummary {
        let candidates = urls.map { FontInstallCandidate(sourceURL: $0) }
        return try await installFonts(candidates, collisionBehavior: collisionBehavior)
    }

    /// Installs font candidates into `targetFontsDirectory` using `FilenameFormatter.sanitize`,
    /// `containedOutputURL`, and link/special-file safety checks, then batch-registers them.
    public func installFonts(
        _ candidates: [FontInstallCandidate],
        collisionBehavior: ExistingFileBehavior = .autoRename
    ) async throws -> FontInstallSummary {
        guard !candidates.isEmpty else {
            return FontInstallSummary(results: [])
        }

        let fm = FileManager.default
        guard targetFontsDirectory.isFileURL else {
            throw FontInstallerError.invalidTargetDirectory(path: targetFontsDirectory.absoluteString)
        }
        let standardizedTargetDir = URL(
            fileURLWithPath: targetFontsDirectory.path,
            isDirectory: true
        ).standardizedFileURL
        guard standardizedTargetDir.path.hasPrefix("/") else {
            throw FontInstallerError.invalidTargetDirectory(path: targetFontsDirectory.path)
        }

        // Refuse to install through a leaf symlink planted at the fonts directory itself.
        if let attrs = try? fm.attributesOfItem(atPath: standardizedTargetDir.path) {
            guard attrs[.type] as? FileAttributeType == .typeDirectory else {
                throw FontInstallerError.unsafeDestinationFile(path: standardizedTargetDir.path)
            }
        } else {
            try fm.createDirectory(at: standardizedTargetDir, withIntermediateDirectories: true)
        }
        let resolvedTargetDir = standardizedTargetDir.resolvingSymlinksInPath().standardizedFileURL

        struct PendingRegistration {
            let resultIndex: Int
            let sourceURL: URL
            let destinationURL: URL
        }

        var results: [FontInstallItemResult] = []
        results.reserveCapacity(candidates.count)
        var pendingRegistrations: [PendingRegistration] = []

        for (idx, candidate) in candidates.enumerated() {
            let sourceURL = candidate.sourceURL
            let displayFileName = candidate.preferredFileName ?? sourceURL.lastPathComponent

            guard sourceURL.isFileURL else {
                results.append(FontInstallItemResult(
                    sourceURL: sourceURL,
                    destinationURL: nil,
                    status: .rejected(reason: "Source is not a local file URL.")
                ))
                continue
            }

            let standardizedSource = sourceURL.standardizedFileURL
            guard FontDeduplicator.isFontAttachment(
                fileName: displayFileName,
                contentType: candidate.contentType
            ) else {
                results.append(FontInstallItemResult(
                    sourceURL: sourceURL,
                    destinationURL: nil,
                    status: .rejected(reason: "\(displayFileName) is not a supported font file.")
                ))
                continue
            }

            // Reject missing, symlinked, directory, or special source files without following symlinks.
            do {
                let sourceAttrs = try fm.attributesOfItem(atPath: standardizedSource.path)
                guard sourceAttrs[.type] as? FileAttributeType == .typeRegular else {
                    results.append(FontInstallItemResult(
                        sourceURL: sourceURL,
                        destinationURL: nil,
                        status: .rejected(reason: "Source is a link or non-regular file.")
                    ))
                    continue
                }
            } catch {
                results.append(FontInstallItemResult(
                    sourceURL: sourceURL,
                    destinationURL: nil,
                    status: .failed(reason: "Source font could not be read: \(error.localizedDescription)")
                ))
                continue
            }

            // Sanitize filename and enforce single-child containment inside targetFontsDirectory.
            let rawName = FilenameFormatter.attachmentFilename(
                for: MKVAttachment(id: idx, fileName: displayFileName)
            )
            guard FontDeduplicator.isFontAttachment(fileName: rawName, contentType: candidate.contentType) else {
                results.append(FontInstallItemResult(
                    sourceURL: sourceURL,
                    destinationURL: nil,
                    status: .rejected(reason: "Sanitized filename \(rawName) is not a valid font filename.")
                ))
                continue
            }

            let targetURL = FilenameFormatter.containedOutputURL(
                in: standardizedTargetDir,
                fileName: rawName,
                fallbackFileName: "font_\(idx).ttf"
            )
            let resolvedParent = targetURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            guard resolvedParent.path == resolvedTargetDir.path else {
                results.append(FontInstallItemResult(
                    sourceURL: sourceURL,
                    destinationURL: nil,
                    status: .rejected(reason: FontInstallerError.destinationEscapesContainment(path: targetURL.path).localizedDescription)
                ))
                continue
            }

            do {
                let state = try Self.inspectDestinationFile(at: targetURL)
                switch state {
                case .missing:
                    try fm.copyItem(at: standardizedSource, to: targetURL)
                    let resultIdx = results.count
                    results.append(FontInstallItemResult(
                        sourceURL: sourceURL,
                        destinationURL: targetURL,
                        status: .installed(destinationURL: targetURL)
                    ))
                    pendingRegistrations.append(PendingRegistration(
                        resultIndex: resultIdx,
                        sourceURL: sourceURL,
                        destinationURL: targetURL
                    ))

                case .regularSingleLink:
                    let sourceHash = try FontDeduplicator.sha256Hex(ofFileAt: standardizedSource)
                    let existingHash = try FontDeduplicator.sha256Hex(ofFileAt: targetURL)
                    if sourceHash == existingHash {
                        results.append(FontInstallItemResult(
                            sourceURL: sourceURL,
                            destinationURL: targetURL,
                            status: .alreadyInstalled(destinationURL: targetURL)
                        ))
                        continue
                    }

                    switch collisionBehavior {
                    case .skip:
                        results.append(FontInstallItemResult(
                            sourceURL: sourceURL,
                            destinationURL: targetURL,
                            status: .skipped(reason: "Existing font has different contents.")
                        ))

                    case .overwrite:
                        try Self.atomicCopyReplacing(from: standardizedSource, to: targetURL)
                        let resultIdx = results.count
                        results.append(FontInstallItemResult(
                            sourceURL: sourceURL,
                            destinationURL: targetURL,
                            status: .installed(destinationURL: targetURL)
                        ))
                        pendingRegistrations.append(PendingRegistration(
                            resultIndex: resultIdx,
                            sourceURL: sourceURL,
                            destinationURL: targetURL
                        ))

                    case .autoRename:
                        let uniqueURL = FilenameFormatter.uniqueOutputURL(for: targetURL) { candidateURL in
                            fm.fileExists(atPath: candidateURL.path)
                        }
                        guard uniqueURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                            == resolvedTargetDir.path else {
                            throw FontInstallerError.destinationEscapesContainment(path: uniqueURL.path)
                        }
                        let uniqueState = try Self.inspectDestinationFile(at: uniqueURL)
                        guard uniqueState == .missing else {
                            throw FontInstallerError.unsafeDestinationFile(path: uniqueURL.path)
                        }
                        try fm.copyItem(at: standardizedSource, to: uniqueURL)
                        let resultIdx = results.count
                        results.append(FontInstallItemResult(
                            sourceURL: sourceURL,
                            destinationURL: uniqueURL,
                            status: .installed(destinationURL: uniqueURL)
                        ))
                        pendingRegistrations.append(PendingRegistration(
                            resultIndex: resultIdx,
                            sourceURL: sourceURL,
                            destinationURL: uniqueURL
                        ))
                    }
                }
            } catch let error as FontInstallerError {
                results.append(FontInstallItemResult(
                    sourceURL: sourceURL,
                    destinationURL: targetURL,
                    status: .rejected(reason: error.localizedDescription)
                ))
            } catch {
                results.append(FontInstallItemResult(
                    sourceURL: sourceURL,
                    destinationURL: targetURL,
                    status: .failed(reason: error.localizedDescription)
                ))
            }
        }

        if !pendingRegistrations.isEmpty {
            let urlsToRegister = pendingRegistrations.map(\.destinationURL)
            let failures = await registerFonts(urlsToRegister)
            if !failures.isEmpty {
                let normalizedFailures: [String: String] = Dictionary(
                    failures.map { ($0.key.standardizedFileURL.path, $0.value) },
                    uniquingKeysWith: { first, _ in first }
                )
                for pending in pendingRegistrations {
                    let key = pending.destinationURL.standardizedFileURL.path
                    if let message = normalizedFailures[key] {
                        results[pending.resultIndex] = FontInstallItemResult(
                            sourceURL: pending.sourceURL,
                            destinationURL: pending.destinationURL,
                            status: .failed(reason: message)
                        )
                    }
                }
            }
        }

        return FontInstallSummary(results: results)
    }

    // MARK: - CoreText Persistent Registration

    /// Registers `urls` persistently for the current user via `CTFontManagerRegisterFontURLs`.
    /// Already-registered errors (`CTFontManagerError.alreadyRegistered`) are treated as success.
    public static func liveRegisterPersistentFonts(_ urls: [URL]) async -> [URL: String] {
        guard !urls.isEmpty else { return [:] }
        let standardizedURLs = urls.map(\.standardizedFileURL)

        return await withCheckedContinuation { continuation in
            let state = OSAllocatedUnfairLock(initialState: RegistrationCollector())

            CTFontManagerRegisterFontURLs(standardizedURLs as CFArray, .persistent, true) { @Sendable errors, done in
                let nsErrors = (errors as NSArray).compactMap { $0 as? NSError }
                var collectedFailures: [URL: String] = [:]

                for nsError in nsErrors {
                    if nsError.domain == (kCTFontManagerErrorDomain as String),
                       nsError.code == CTFontManagerError.alreadyRegistered.rawValue {
                        continue
                    }
                    let failedURLs = (nsError.userInfo[kCTFontManagerErrorFontURLsKey as String] as? [URL])
                        ?? standardizedURLs
                    let message = nsError.localizedDescription
                    for failedURL in failedURLs {
                        collectedFailures[failedURL.standardizedFileURL] = message
                    }
                }

                let failuresSnapshot = collectedFailures
                let finishedFailures: [URL: String]? = state.withLock { collector in
                    for (url, message) in failuresSnapshot {
                        collector.failures[url] = message
                    }
                    guard done, !collector.resumed else { return nil }
                    collector.resumed = true
                    return collector.failures
                }

                if let finishedFailures {
                    continuation.resume(returning: finishedFailures)
                }
                return true
            }
        }
    }

    private struct RegistrationCollector: Sendable {
        var failures: [URL: String] = [:]
        var resumed: Bool = false
    }

    // MARK: - Link-Safe Destination Helpers

    private enum DestinationState {
        case missing
        case regularSingleLink
    }

    private static func inspectDestinationFile(at url: URL) throws -> DestinationState {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  attributes[.referenceCount] as? Int == 1 else {
                throw FontInstallerError.unsafeDestinationFile(path: url.path)
            }
            return .regularSingleLink
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        }
    }

    private static func atomicCopyReplacing(from sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        let parent = destinationURL.deletingLastPathComponent()
        let siblingTemp = parent.appendingPathComponent(".reinviska-font-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: siblingTemp) }
        try fm.copyItem(at: sourceURL, to: siblingTemp)
        _ = try fm.replaceItemAt(destinationURL, withItemAt: siblingTemp)
    }
}
