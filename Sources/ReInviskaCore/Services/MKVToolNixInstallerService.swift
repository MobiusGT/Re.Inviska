import Foundation
import os

public enum MKVToolNixInstallerError: LocalizedError, Sendable {
    case networkFailure(String)
    case invalidReleaseXML(String)
    case dmgNotFound(version: String)
    case downloadFailed(String)
    case mountFailed(String)
    case appBundleNotFoundInDMG
    case missingBinariesInBundle
    case verificationFailed(String)
    case homebrewNotInstalled
    case homebrewFailed(String)

    public var errorDescription: String? {
        switch self {
        case .networkFailure(let message):
            return "Network error contacting mkvtoolnix.download: \(message)"
        case .invalidReleaseXML(let message):
            return "Could not read official MKVToolNix release metadata: \(message)"
        case .dmgNotFound(let version):
            return "Could not find an Apple Silicon (arm64) or universal macOS DMG for MKVToolNix v\(version)."
        case .downloadFailed(let message):
            return "Failed to download MKVToolNix DMG: \(message)"
        case .mountFailed(let message):
            return "Failed to mount MKVToolNix DMG: \(message)"
        case .appBundleNotFoundInDMG:
            return "No MKVToolNix.app bundle was found inside the downloaded disk image."
        case .missingBinariesInBundle:
            return "The downloaded MKVToolNix.app bundle does not contain executable mkvmerge and mkvextract binaries."
        case .verificationFailed(let message):
            return "Verification of installed MKVToolNix tools failed: \(message)"
        case .homebrewNotInstalled:
            return "Apple Silicon Homebrew (/opt/homebrew/bin/brew) is not installed."
        case .homebrewFailed(let message):
            return "Homebrew installation failed: \(message)"
        }
    }
}

public struct MKVToolNixInstallerService: Sendable {
    public static let latestReleaseXMLURL = URL(string: "https://mkvtoolnix.download/latest-release.xml.gz")!
    public static let macOSReleasesRootURL = URL(string: "https://mkvtoolnix.download/macos/releases/")!

    private let managedAppURL: URL
    private let urlSession: URLSession

    public init(
        managedAppURL: URL = AppConstants.managedMKVToolNixAppURL,
        urlSession: URLSession = .shared
    ) {
        self.managedAppURL = managedAppURL
        self.urlSession = urlSession
    }

    // MARK: - Pure Parsers (Unit-Tested)

    /// Decompresses gzip if needed and parses `<version>` from MKVToolNix `latest-release.xml(.gz)` via `XMLParser`.
    public static func parseLatestVersion(fromXMLData data: Data) throws -> String {
        let xmlData: Data
        do {
            xmlData = try GzipDecompressor.decompressIfNeeded(data)
        } catch {
            throw MKVToolNixInstallerError.invalidReleaseXML(error.localizedDescription)
        }

        let delegate = ReleaseXMLParserDelegate()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "XML parsing error"
            throw MKVToolNixInstallerError.invalidReleaseXML(reason)
        }

        guard let version = delegate.resolvedVersion, !version.isEmpty else {
            throw MKVToolNixInstallerError.invalidReleaseXML("No <version> element found.")
        }
        return version
    }

    /// Parses a directory listing HTML from `https://mkvtoolnix.download/macos/releases/<version>/`
    /// and selects the highest-revision `MKVToolNix-<version>-<rev>-arm64.dmg` (or `-arm64.dmg` without rev).
    /// Falls back to a universal DMG ONLY if no `arm64` DMG is listed (never Intel/x86_64).
    public static func parseDMGDownloadURL(
        fromDirectoryHTML html: String,
        version: String,
        baseDirectoryURL: URL
    ) -> URL? {
        let hrefs = extractHrefs(from: html)
        let versionVariants = normalizedVersionVariants(for: version)

        var arm64Candidates: [(revision: Int, href: String)] = []
        var universalCandidates: [(revision: Int, href: String)] = []

        for href in hrefs {
            let decodedFileName = URL(string: href, relativeTo: baseDirectoryURL)?.lastPathComponent
                ?? href.components(separatedBy: "/").last
                ?? href
            let lower = decodedFileName.lowercased()
            guard lower.hasSuffix(".dmg") else { continue }
            guard !lower.contains("x86_64"), !lower.contains("amd64"), !lower.contains("intel"), !lower.contains("i386") else {
                continue
            }

            for variant in versionVariants {
                let escaped = NSRegularExpression.escapedPattern(for: variant)

                if let rev = matchRevision(
                    in: decodedFileName,
                    pattern: #"^MKVToolNix-"# + escaped + #"(?:-(\d+))?-arm64\.dmg$"#
                ) {
                    arm64Candidates.append((rev, href))
                    break
                }

                if let rev = matchRevision(
                    in: decodedFileName,
                    pattern: #"^MKVToolNix-"# + escaped + #"(?:-(\d+))?(?:-universal)?\.dmg$"#
                ) {
                    universalCandidates.append((rev, href))
                    break
                }
            }
        }

        if let bestArm64 = arm64Candidates.max(by: { $0.revision < $1.revision }) {
            return URL(string: bestArm64.href, relativeTo: baseDirectoryURL)?.absoluteURL
        }

        if let bestUniversal = universalCandidates.max(by: { $0.revision < $1.revision }) {
            return URL(string: bestUniversal.href, relativeTo: baseDirectoryURL)?.absoluteURL
        }

        return nil
    }

    /// Parses the mount point path from `hdiutil attach ... -plist` XML output.
    public static func parseHDIUtilMountPoint(fromPlistData data: Data) throws -> URL {
        guard let plist = try PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else {
            throw MKVToolNixInstallerError.mountFailed("Unexpected plist structure from hdiutil.")
        }

        for entity in entities {
            if let mountPoint = entity["mount-point"] as? String, !mountPoint.isEmpty {
                return URL(fileURLWithPath: mountPoint, isDirectory: true)
            }
        }

        throw MKVToolNixInstallerError.mountFailed("No mount-point found in hdiutil output.")
    }

    // MARK: - Network & Official 1-Click Installer

    public func fetchLatestOfficialVersion() async throws -> String {
        var request = URLRequest(url: Self.latestReleaseXMLURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw MKVToolNixInstallerError.networkFailure(error.localizedDescription)
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw MKVToolNixInstallerError.networkFailure("HTTP \(http.statusCode) fetching latest-release.xml.gz")
        }

        return try Self.parseLatestVersion(fromXMLData: data)
    }

    public func resolveDMGDownloadURL(for version: String) async throws -> URL {
        let variants = Self.normalizedVersionVariants(for: version)
        var lastHTTPStatus: Int?

        for variant in variants {
            let directoryURL = Self.macOSReleasesRootURL.appendingPathComponent("\(variant)/", isDirectory: true)
            var request = URLRequest(url: directoryURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 20

            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await urlSession.data(for: request)
            } catch {
                throw MKVToolNixInstallerError.networkFailure(error.localizedDescription)
            }

            if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    lastHTTPStatus = 404
                    continue
                }
                guard (200...299).contains(http.statusCode) else {
                    throw MKVToolNixInstallerError.networkFailure("HTTP \(http.statusCode) listing \(directoryURL.absoluteString)")
                }
            }

            let html = String(decoding: data, as: UTF8.self)
            if let url = Self.parseDMGDownloadURL(
                fromDirectoryHTML: html,
                version: variant,
                baseDirectoryURL: directoryURL
            ) {
                return url
            }
        }

        if lastHTTPStatus == 404 {
            throw MKVToolNixInstallerError.dmgNotFound(version: version)
        }
        throw MKVToolNixInstallerError.dmgNotFound(version: version)
    }

    /// Executes the complete zero-prerequisite official MKVToolNix install/update workflow.
    public func installOrUpdateOfficial(
        onProgress: @Sendable @escaping (InstallerProgress) -> Void
    ) async throws -> String {
        onProgress(InstallerProgress(stage: .checkingRelease))
        let latestVersion = try await fetchLatestOfficialVersion()

        onProgress(InstallerProgress(stage: .resolvingDownload))
        let dmgURL = try await resolveDMGDownloadURL(for: latestVersion)

        onProgress(InstallerProgress(stage: .downloading(bytesWritten: 0, totalBytes: -1)))
        let downloadedDMG = try await downloadDMG(from: dmgURL) { written, total in
            onProgress(InstallerProgress(stage: .downloading(bytesWritten: written, totalBytes: total)))
        }
        defer { try? FileManager.default.removeItem(at: downloadedDMG) }

        onProgress(InstallerProgress(stage: .mounting))
        let mountPoint = try await mountDMG(at: downloadedDMG)

        // Guarantee unmount even if installation or verification throws or cancels.
        var installedVersion: String = latestVersion
        do {
            onProgress(InstallerProgress(stage: .installing))
            let sourceApp = try findMKVToolNixApp(in: mountPoint)
            try installAppAtomically(from: sourceApp, to: managedAppURL)
            await stripQuarantineAttribute(at: managedAppURL)

            onProgress(InstallerProgress(stage: .verifying))
            installedVersion = try await verifyInstalledBinaries(in: managedAppURL) ?? latestVersion
        } catch {
            await detachDMG(at: mountPoint)
            throw error
        }

        await detachDMG(at: mountPoint)
        onProgress(InstallerProgress(stage: .completed(version: installedVersion)))
        return installedVersion
    }

    public func installOrUpdateViaHomebrew(
        onLine: @Sendable @escaping (String) -> Void
    ) async throws {
        let brewURL = URL(fileURLWithPath: "/opt/homebrew/bin/brew", isDirectory: false)
        guard FileManager.default.isExecutableFile(atPath: brewURL.path) else {
            throw MKVToolNixInstallerError.homebrewNotInstalled
        }

        let check = try await ProcessRunner.runAndCapture(
            executableURL: brewURL,
            arguments: ["list", "--formula", "mkvtoolnix"]
        )
        let subcommand = check.exitCode == 0 ? "upgrade" : "install"
        onLine("Running: /opt/homebrew/bin/brew \(subcommand) mkvtoolnix")

        let result = try await ProcessRunner.runStreaming(
            executableURL: brewURL,
            arguments: [subcommand, "mkvtoolnix"],
            onLine: onLine
        )

        if result.exitCode != 0 && !result.wasCancelled {
            throw MKVToolNixInstallerError.homebrewFailed("brew \(subcommand) mkvtoolnix exited with code \(result.exitCode).")
        }
    }

    // MARK: - Private Helpers

    private func downloadDMG(
        from remoteURL: URL,
        onBytes: @Sendable @escaping (Int64, Int64) -> Void
    ) async throws -> URL {
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReInviska-MKVToolNix-\(UUID().uuidString).dmg")

        let downloader = StreamingDMGDownloader(destinationURL: destinationURL, onBytes: onBytes)
        return try await downloader.download(from: remoteURL)
    }

    private func mountDMG(at dmgURL: URL) async throws -> URL {
        let result = try await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/hdiutil"),
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-noverify", "-plist"]
        )
        guard result.exitCode == 0 else {
            let err = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MKVToolNixInstallerError.mountFailed(err.isEmpty ? "hdiutil exited with code \(result.exitCode)" : err)
        }
        return try Self.parseHDIUtilMountPoint(fromPlistData: result.stdout)
    }

    private func detachDMG(at mountPoint: URL) async {
        // Run detached so hdiutil detach completes even if the install task was cancelled.
        await Task.detached(priority: .utility) {
            _ = try? await ProcessRunner.runAndCapture(
                executableURL: URL(fileURLWithPath: "/usr/bin/hdiutil"),
                arguments: ["detach", mountPoint.path, "-force"]
            )
        }.value
    }

    private func findMKVToolNixApp(in mountPoint: URL) throws -> URL {
        let entries = try FileManager.default.contentsOfDirectory(
            at: mountPoint,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        guard let appURL = entries.first(where: {
            let name = $0.lastPathComponent
            return name.hasPrefix("MKVToolNix") && name.hasSuffix(".app")
        }) else {
            throw MKVToolNixInstallerError.appBundleNotFoundInDMG
        }
        return appURL
    }

    /// Stages the bundle in the same directory, verifies binaries exist, and swaps atomically.
    public func installAppAtomically(from sourceAppURL: URL, to destinationAppURL: URL) throws {
        let fm = FileManager.default
        let parentDir = destinationAppURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let stagingURL = parentDir.appendingPathComponent(".MKVToolNix.app.staging-\(UUID().uuidString)", isDirectory: true)
        defer {
            if fm.fileExists(atPath: stagingURL.path) {
                try? fm.removeItem(at: stagingURL)
            }
        }

        try fm.copyItem(at: sourceAppURL, to: stagingURL)

        let binDir = stagingURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let stagedMerge = binDir.appendingPathComponent("mkvmerge")
        let stagedExtract = binDir.appendingPathComponent("mkvextract")
        guard fm.isExecutableFile(atPath: stagedMerge.path) && fm.isExecutableFile(atPath: stagedExtract.path) else {
            throw MKVToolNixInstallerError.missingBinariesInBundle
        }

        if fm.fileExists(atPath: destinationAppURL.path) {
            _ = try fm.replaceItemAt(
                destinationAppURL,
                withItemAt: stagingURL,
                backupItemName: nil,
                options: [.usingNewMetadataOnly]
            )
        } else {
            try fm.moveItem(at: stagingURL, to: destinationAppURL)
        }
    }

    private func stripQuarantineAttribute(at appURL: URL) async {
        _ = try? await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-dr", "com.apple.quarantine", appURL.path]
        )
    }

    private func verifyInstalledBinaries(in appURL: URL) async throws -> String? {
        let binDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let mergeURL = binDir.appendingPathComponent("mkvmerge")
        let extractURL = binDir.appendingPathComponent("mkvextract")

        let mergeRes = try await ProcessRunner.runAndCapture(executableURL: mergeURL, arguments: ["--version"])
        guard mergeRes.exitCode == 0 else {
            throw MKVToolNixInstallerError.verificationFailed("mkvmerge --version failed (exit code \(mergeRes.exitCode)).")
        }

        let extractRes = try await ProcessRunner.runAndCapture(executableURL: extractURL, arguments: ["--version"])
        guard extractRes.exitCode == 0 else {
            throw MKVToolNixInstallerError.verificationFailed("mkvextract --version failed (exit code \(extractRes.exitCode)).")
        }

        return SemanticVersion.extractFirst(from: mergeRes.stdoutString)?.rawString
    }

    private static func normalizedVersionVariants(for version: String) -> [String] {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        var variants = [trimmed]
        let parts = trimmed.split(separator: ".")
        if parts.count == 3, parts[2] == "0" {
            variants.append("\(parts[0]).\(parts[1])")
        } else if parts.count == 2 {
            variants.append("\(trimmed).0")
        }
        return variants
    }

    private static func extractHrefs(from html: String) -> [String] {
        let pattern = #"href\s*=\s*["']([^"']+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        return regex.matches(in: html, options: [], range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: html) else { return nil }
            return String(html[r])
        }
    }

    private static func matchRevision(in fileName: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(fileName.startIndex..<fileName.endIndex, in: fileName)
        guard let match = regex.firstMatch(in: fileName, options: [], range: range) else {
            return nil
        }
        if match.numberOfRanges > 1,
           match.range(at: 1).location != NSNotFound,
           let revRange = Range(match.range(at: 1), in: fileName),
           let rev = Int(fileName[revRange]) {
            return rev
        }
        return -1
    }
}

// MARK: - XMLParser Delegate

private final class ReleaseXMLParserDelegate: NSObject, XMLParserDelegate {
    private var elementStack: [String] = []
    private var currentText = ""
    private var latestSourceVersion: String?
    private var fallbackVersion: String?

    var resolvedVersion: String? {
        latestSourceVersion ?? fallbackVersion
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        elementStack.append(elementName.lowercased())
        currentText = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText.append(string)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementStack.last == "version" && !trimmed.isEmpty {
            if elementStack.count >= 2 && elementStack[elementStack.count - 2] == "latest-source" {
                if latestSourceVersion == nil {
                    latestSourceVersion = trimmed
                }
            } else if fallbackVersion == nil {
                fallbackVersion = trimmed
            }
        }
        _ = elementStack.popLast()
        currentText = ""
    }
}

// MARK: - Streaming URLSession Download Wrapper

private final class StreamingDMGDownloader: NSObject, URLSessionDownloadDelegate, Sendable {
    private let destinationURL: URL
    private let onBytes: @Sendable (Int64, Int64) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State: Sendable {
        var continuation: CheckedContinuation<URL, Error>?
        var didComplete = false
    }

    init(destinationURL: URL, onBytes: @Sendable @escaping (Int64, Int64) -> Void) {
        self.destinationURL = destinationURL
        self.onBytes = onBytes
    }

    func download(from remoteURL: URL) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: remoteURL)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.withLock { $0.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
            session.invalidateAndCancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        onBytes(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        defer { session.finishTasksAndInvalidate() }

        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            finish(with: .success(destinationURL))
        } catch {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed(error.localizedDescription)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if let error {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed(error.localizedDescription)))
        }
    }

    private func finish(with result: Result<URL, Error>) {
        let continuation: CheckedContinuation<URL, Error>? = state.withLock { s in
            guard !s.didComplete else { return nil }
            s.didComplete = true
            let cont = s.continuation
            s.continuation = nil
            return cont
        }
        continuation?.resume(with: result)
    }
}
