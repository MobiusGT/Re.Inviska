import CryptoKit
import Darwin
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
            return "Could not read MKVToolNix release metadata: \(message)"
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
    public static let allowedHost = "mkvtoolnix.download"
    public static let releasesPathPrefix = "/macos/releases/"
    public static let latestReleaseXMLURL = URL(string: "https://mkvtoolnix.download/latest-release.xml.gz")!
    public static let macOSReleasesRootURL = URL(string: "https://mkvtoolnix.download/macos/releases/")!

    /// Official MKVToolNix Apple Developer Team IDs:
    /// - `H4MM26UAYB` (v98+)
    /// - `YZ9DVS8D8C` (<=v97)
    public static let officialAppleTeamIDs: Set<String> = ["H4MM26UAYB", "YZ9DVS8D8C"]

    public static let maxMetadataResponseBytes: Int = 2 * 1024 * 1024
    public static let maxDMGDownloadBytes: Int64 = 512 * 1024 * 1024

    private static let activeMountPoints = OSAllocatedUnfairLock(initialState: Set<String>())

    private let managedAppURL: URL
    private let urlSession: URLSession

    public init(
        managedAppURL: URL = AppConstants.managedMKVToolNixAppURL,
        urlSession: URLSession = .shared
    ) {
        self.managedAppURL = managedAppURL
        self.urlSession = urlSession
    }

    // MARK: - Shutdown Cleanup

    /// Synchronously detaches any disk images mounted by this service so quitting mid-install never leaks `/Volumes` mounts.
    public static func detachAllActiveMountsSync() {
        let mountPoints = activeMountPoints.withLock { current -> [String] in
            let list = Array(current)
            current.removeAll()
            return list
        }
        for path in mountPoints where !path.isEmpty {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = ["detach", path, "-force"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            if (try? process.run()) != nil {
                let deadline = Date().addingTimeInterval(2.0)
                while process.isRunning && Date() < deadline {
                    usleep(20_000)
                }
                if process.isRunning {
                    process.terminate()
                }
            }
        }
    }

    // MARK: - Pure Validators & Parsers (Unit-Tested)

    /// Validates release versions against `^\d+(?:\.\d+){1,3}$` to prevent path traversal via `<version>`.
    public static func isValidReleaseVersion(_ version: String) -> Bool {
        let pattern = #"^\d+(?:\.\d+){1,3}$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(version.startIndex..<version.endIndex, in: version)
        return regex.firstMatch(in: version, options: [], range: range) != nil
    }

    /// Validates that `url` uses HTTPS on `mkvtoolnix.download` with default port, no userinfo,
    /// no `..` traversal components, and (when required) resides under `/macos/releases/`.
    public static func isAllowedOfficialDownloadURL(_ url: URL, requireReleasesPath: Bool = true) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == allowedHost,
              url.port == nil,
              url.user == nil,
              url.password == nil else {
            return false
        }

        if url.pathComponents.contains("..") {
            return false
        }

        let rawPath = url.path
        if rawPath.contains("/../") || rawPath.hasSuffix("/..") || rawPath == ".." {
            return false
        }

        if requireReleasesPath {
            let standardizedPath = url.standardized.path
            guard standardizedPath.hasPrefix(releasesPathPrefix) else {
                return false
            }
        }

        return true
    }

    /// Decompresses gzip if needed, parses `<version>` via `XMLParser`, and validates its format.
    public static func parseLatestVersion(fromXMLData data: Data) throws -> String {
        let xmlData: Data
        do {
            xmlData = try GzipDecompressor.decompressIfNeeded(
                data,
                maxOutputBytes: GzipDecompressor.defaultMaxOutputBytes
            )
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

        guard isValidReleaseVersion(version) else {
            throw MKVToolNixInstallerError.invalidReleaseXML("Invalid release version format: '\(version)'.")
        }

        return version
    }

    /// Parses a directory listing HTML from `https://mkvtoolnix.download/macos/releases/<version>/`
    /// and selects the highest-revision `MKVToolNix-<version>-<rev>-arm64.dmg` (or `-arm64.dmg` without rev).
    /// Falls back to a universal DMG ONLY if no `arm64` DMG is listed (never Intel/x86_64).
    /// Rejects any candidate URL that does not resolve to HTTPS on `mkvtoolnix.download` inside `baseDirectoryURL`.
    public static func parseDMGDownloadURL(
        fromDirectoryHTML html: String,
        version: String,
        baseDirectoryURL: URL
    ) -> URL? {
        let trimmedVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidReleaseVersion(trimmedVersion),
              isAllowedOfficialDownloadURL(baseDirectoryURL, requireReleasesPath: true) else {
            return nil
        }

        let expectedBaseDirPath = normalizedDirectoryPath(baseDirectoryURL)
        let hrefs = extractHrefs(from: html)
        let versionVariants = normalizedVersionVariants(for: trimmedVersion)

        var arm64Candidates: [(revision: Int, url: URL)] = []
        var universalCandidates: [(revision: Int, url: URL)] = []

        for href in hrefs {
            guard let resolvedURL = URL(string: href, relativeTo: baseDirectoryURL)?.absoluteURL else {
                continue
            }
            guard isAllowedOfficialDownloadURL(resolvedURL, requireReleasesPath: true) else {
                continue
            }
            let resolvedParentPath = normalizedDirectoryPath(resolvedURL.deletingLastPathComponent())
            guard resolvedParentPath == expectedBaseDirPath else {
                continue
            }

            let decodedFileName = resolvedURL.lastPathComponent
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
                    arm64Candidates.append((rev, resolvedURL))
                    break
                }

                if let rev = matchRevision(
                    in: decodedFileName,
                    pattern: #"^MKVToolNix-"# + escaped + #"(?:-(\d+))?(?:-universal)?\.dmg$"#
                ) {
                    universalCandidates.append((rev, resolvedURL))
                    break
                }
            }
        }

        if let bestArm64 = arm64Candidates.max(by: { $0.revision < $1.revision }) {
            return bestArm64.url
        }

        if let bestUniversal = universalCandidates.max(by: { $0.revision < $1.revision }) {
            return bestUniversal.url
        }

        return nil
    }

    /// Parses an official `<dmg>.sha256` or `sha256sums.txt` checksum document for `fileName`.
    /// Supports GNU coreutils (`<hex>  <name>`, `<hex> *<name>`, `<hex>  ./<name>`),
    /// BSD (`SHA256 (<name>) = <hex>`), and bare single-hash `<dmg>.sha256` files (when `allowBareHash == true`).
    public static func parseSHA256Checksum(
        from text: String,
        forFileName fileName: String,
        allowBareHash: Bool
    ) -> String? {
        let targetBase = (fileName as NSString).lastPathComponent
        guard !targetBase.isEmpty else { return nil }

        var bareHashCandidate: String?
        var sawNamedLine = false

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            // BSD format: SHA256 (MKVToolNix-99.0-0-arm64.dmg) = <64-hex>
            if let bsdMatch = parseBSDChecksumLine(line) {
                sawNamedLine = true
                if bsdMatch.fileBaseName == targetBase {
                    return bsdMatch.hex
                }
                continue
            }

            // GNU format or bare hash
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard let first = parts.first else { continue }
            let hashToken = String(first)
            guard isValidSHA256Hex(hashToken) else { continue }

            if parts.count == 1 {
                if allowBareHash && bareHashCandidate == nil {
                    bareHashCandidate = hashToken.lowercased()
                }
                continue
            }

            sawNamedLine = true
            var namePart = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if namePart.hasPrefix("*") {
                namePart.removeFirst()
            }
            while namePart.hasPrefix("./") {
                namePart.removeFirst(2)
            }
            let entryBase = (namePart as NSString).lastPathComponent
            if entryBase == targetBase {
                return hashToken.lowercased()
            }
        }

        if allowBareHash && !sawNamedLine {
            return bareHashCandidate
        }
        return nil
    }

    /// Streams `fileURL` in 1 MB chunks and computes its lowercase hex SHA-256 digest.
    public static func computeSHA256Hex(forFileAt fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 1_048_576
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty {
                break
            }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Verifies that the file at `fileURL` matches `expectedSHA256Hex` (64 hex chars).
    public static func verifyDMGChecksum(at fileURL: URL, expectedSHA256Hex: String) throws {
        let normalizedExpected = expectedSHA256Hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isValidSHA256Hex(normalizedExpected) else {
            throw MKVToolNixInstallerError.verificationFailed("Official SHA-256 checksum has an invalid format.")
        }

        let actual: String
        do {
            actual = try computeSHA256Hex(forFileAt: fileURL)
        } catch {
            throw MKVToolNixInstallerError.verificationFailed("Could not hash downloaded DMG: \(error.localizedDescription)")
        }

        guard actual == normalizedExpected else {
            throw MKVToolNixInstallerError.verificationFailed(
                "Downloaded DMG SHA-256 checksum mismatch (expected \(normalizedExpected), got \(actual))."
            )
        }
    }

    /// Extracts `TeamIdentifier=<ID>` from `codesign -dv --verbose=4` output, returning `nil` for `not set` or missing values.
    public static func parseCodeSignTeamIdentifier(fromOutput output: String) -> String? {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty && value.lowercased() != "not set" {
                    return value
                }
                return nil
            }
        }
        return nil
    }

    /// Extracts all `Authority=<name>` entries from `codesign -dv --verbose=4` output.
    public static func parseCodeSignAuthorities(fromOutput output: String) -> [String] {
        var authorities: [String] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("Authority=") {
                let value = String(line.dropFirst("Authority=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty && value != "(unavailable)" {
                    authorities.append(value)
                }
            }
        }
        return authorities
    }

    /// Validates parsed `codesign -dv --verbose=4` output and Gatekeeper `spctl` assessment against
    /// official MKVToolNix Developer ID Team IDs (`H4MM26UAYB` for v98+, `YZ9DVS8D8C` for <=v97).
    public static func evaluateCodeSignatureDetails(
        codesignDetailsOutput: String,
        spctlAccepted: Bool
    ) throws -> String {
        if codesignDetailsOutput.contains("Signature=adhoc") {
            throw MKVToolNixInstallerError.verificationFailed(
                "MKVToolNix.app uses an untrusted ad-hoc signature instead of an official Apple Developer ID signature."
            )
        }

        guard let teamID = parseCodeSignTeamIdentifier(fromOutput: codesignDetailsOutput) else {
            throw MKVToolNixInstallerError.verificationFailed(
                "MKVToolNix.app does not carry an Apple Developer Team Identifier."
            )
        }

        guard officialAppleTeamIDs.contains(teamID) else {
            throw MKVToolNixInstallerError.verificationFailed(
                "Unexpected MKVToolNix signing Team ID '\(teamID)' (expected H4MM26UAYB or YZ9DVS8D8C). You may use the Homebrew installer in Settings as an alternative."
            )
        }

        let authorities = parseCodeSignAuthorities(fromOutput: codesignDetailsOutput)
        let hasDeveloperIDAuthority = authorities.contains { $0.hasPrefix("Developer ID Application:") }
        guard hasDeveloperIDAuthority || spctlAccepted else {
            throw MKVToolNixInstallerError.verificationFailed(
                "MKVToolNix.app is not signed with a trusted Apple Developer ID or notarized certificate."
            )
        }

        return teamID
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

    /// Verifies that `bundleURL` is a real directory (not a symlink), that every symlink inside it
    /// resolves strictly within the bundle, and that `mkvmerge` & `mkvextract` are regular executables inside it.
    public static func validateBundleStructureAndSymlinks(in bundleURL: URL) throws {
        let fm = FileManager.default
        let rootValues = try bundleURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true && rootValues.isSymbolicLink != true else {
            throw MKVToolNixInstallerError.verificationFailed("App bundle is not a regular directory.")
        }

        let resolvedRoot = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"

        if let enumerator = fm.enumerator(
            at: bundleURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey],
            options: []
        ) {
            while let nextObject = enumerator.nextObject() {
                guard let itemURL = nextObject as? URL else { continue }
                let values = try itemURL.resourceValues(forKeys: [.isSymbolicLinkKey])
                if values.isSymbolicLink == true {
                    let destination = try fm.destinationOfSymbolicLink(atPath: itemURL.path)
                    let lexicalTarget: URL
                    if destination.hasPrefix("/") {
                        lexicalTarget = URL(fileURLWithPath: destination).standardizedFileURL
                    } else {
                        let resolvedParent = itemURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
                        lexicalTarget = resolvedParent.appendingPathComponent(destination).standardizedFileURL
                    }

                    let resolvedTarget = itemURL.resolvingSymlinksInPath().standardizedFileURL
                    let lexicalPath = lexicalTarget.path
                    let resolvedPath = resolvedTarget.path

                    let lexicalContained = (lexicalPath == resolvedRoot || lexicalPath.hasPrefix(rootPrefix))
                    let resolvedContained = (resolvedPath == resolvedRoot || resolvedPath.hasPrefix(rootPrefix))
                    guard lexicalContained && resolvedContained else {
                        throw MKVToolNixInstallerError.verificationFailed(
                            "App bundle contains a symlink escaping the bundle: \(itemURL.lastPathComponent)"
                        )
                    }
                }
            }
        }

        let binDir = bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
        for tool in ["mkvmerge", "mkvextract"] {
            let toolURL = binDir.appendingPathComponent(tool, isDirectory: false)
            let resolvedToolURL = toolURL.resolvingSymlinksInPath().standardizedFileURL
            let resolvedToolPath = resolvedToolURL.path
            guard resolvedToolPath.hasPrefix(rootPrefix) else {
                throw MKVToolNixInstallerError.verificationFailed(
                    "\(tool) resolves outside the MKVToolNix.app bundle."
                )
            }
            let toolValues = try? resolvedToolURL.resourceValues(forKeys: [.isRegularFileKey])
            guard toolValues?.isRegularFile == true,
                  fm.isExecutableFile(atPath: resolvedToolPath) else {
                throw MKVToolNixInstallerError.missingBinariesInBundle
            }
        }
    }

    // MARK: - Network & Official 1-Click Installer

    public func fetchLatestOfficialVersion() async throws -> String {
        let (data, statusCode) = try await fetchPinnedData(
            from: Self.latestReleaseXMLURL,
            requireReleasesPath: false,
            maxBytes: Self.maxMetadataResponseBytes
        )
        guard (200...299).contains(statusCode) else {
            throw MKVToolNixInstallerError.networkFailure("HTTP \(statusCode) fetching latest-release.xml.gz")
        }

        return try Self.parseLatestVersion(fromXMLData: data)
    }

    public func resolveDMGDownloadURL(for version: String) async throws -> URL {
        let trimmedVersion = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidReleaseVersion(trimmedVersion) else {
            throw MKVToolNixInstallerError.invalidReleaseXML("Invalid release version format: '\(version)'.")
        }

        let variants = Self.normalizedVersionVariants(for: trimmedVersion)

        for variant in variants {
            let directoryURL = Self.macOSReleasesRootURL.appendingPathComponent("\(variant)/", isDirectory: true)
            let (data, statusCode) = try await fetchPinnedData(
                from: directoryURL,
                requireReleasesPath: true,
                maxBytes: Self.maxMetadataResponseBytes
            )

            if statusCode == 404 {
                continue
            }
            guard (200...299).contains(statusCode) else {
                throw MKVToolNixInstallerError.networkFailure("HTTP \(statusCode) listing \(directoryURL.absoluteString)")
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

        throw MKVToolNixInstallerError.dmgNotFound(version: trimmedVersion)
    }

    /// Fetches the official SHA-256 checksum for `dmgURL` from `<dmgURL>.sha256`,
    /// falling back to `sha256sums.txt` in the exact same release directory.
    public func fetchOfficialSHA256Checksum(for dmgURL: URL) async throws -> String {
        guard Self.isAllowedOfficialDownloadURL(dmgURL, requireReleasesPath: true) else {
            throw MKVToolNixInstallerError.verificationFailed("Refused checksum lookup for untrusted URL: \(dmgURL.absoluteString)")
        }

        let dmgFileName = dmgURL.lastPathComponent
        let releaseDirURL = dmgURL.deletingLastPathComponent()

        if let perFileChecksumURL = URL(string: dmgURL.absoluteString + ".sha256"),
           Self.isAllowedOfficialDownloadURL(perFileChecksumURL, requireReleasesPath: true) {
            let (data, statusCode) = try await fetchPinnedData(
                from: perFileChecksumURL,
                requireReleasesPath: true,
                maxBytes: 1 * 1024 * 1024
            )
            if (200...299).contains(statusCode) {
                let text = String(decoding: data, as: UTF8.self)
                if let digest = Self.parseSHA256Checksum(from: text, forFileName: dmgFileName, allowBareHash: true) {
                    return digest
                }
                throw MKVToolNixInstallerError.verificationFailed(
                    "Official checksum file \(perFileChecksumURL.lastPathComponent) did not contain a valid SHA-256 digest for \(dmgFileName)."
                )
            } else if statusCode != 404 {
                throw MKVToolNixInstallerError.verificationFailed(
                    "HTTP \(statusCode) fetching official checksum \(perFileChecksumURL.lastPathComponent)."
                )
            }
        }

        let sumsURL = releaseDirURL.appendingPathComponent("sha256sums.txt", isDirectory: false)
        guard Self.isAllowedOfficialDownloadURL(sumsURL, requireReleasesPath: true) else {
            throw MKVToolNixInstallerError.verificationFailed("Invalid sha256sums.txt URL.")
        }

        let (sumsData, sumsStatus) = try await fetchPinnedData(
            from: sumsURL,
            requireReleasesPath: true,
            maxBytes: 1 * 1024 * 1024
        )
        guard (200...299).contains(sumsStatus) else {
            throw MKVToolNixInstallerError.verificationFailed(
                "Could not fetch official SHA-256 checksums for \(dmgFileName) (HTTP \(sumsStatus))."
            )
        }

        let sumsText = String(decoding: sumsData, as: UTF8.self)
        guard let digest = Self.parseSHA256Checksum(from: sumsText, forFileName: dmgFileName, allowBareHash: false) else {
            throw MKVToolNixInstallerError.verificationFailed(
                "No SHA-256 checksum entry found for \(dmgFileName) in sha256sums.txt."
            )
        }
        return digest
    }

    /// Executes the complete zero-prerequisite official MKVToolNix install/update workflow:
    /// 1. Fetch & validate release version over pinned HTTPS
    /// 2. Resolve arm64/universal DMG URL & fetch official SHA-256 checksum from the same directory
    /// 3. Download DMG over pinned HTTPS and verify SHA-256 BEFORE mounting
    /// 4. Mount DMG with full `hdiutil` verification (no `-noverify`)
    /// 5. Validate bundle structure, symlink containment, and official Apple Developer ID signature BEFORE staging
    /// 6. Stage into Application Support, verify `mkvmerge`/`mkvextract --version` in staging, and atomically swap
    public func installOrUpdateOfficial(
        onProgress: @Sendable @escaping (InstallerProgress) -> Void
    ) async throws -> String {
        onProgress(InstallerProgress(stage: .checkingRelease))
        let latestVersion = try await fetchLatestOfficialVersion()

        onProgress(InstallerProgress(stage: .resolvingDownload))
        let dmgURL = try await resolveDMGDownloadURL(for: latestVersion)
        let expectedSHA256 = try await fetchOfficialSHA256Checksum(for: dmgURL)

        onProgress(InstallerProgress(stage: .downloading(bytesWritten: 0, totalBytes: -1)))
        let downloadedDMG = try await downloadDMG(from: dmgURL) { written, total in
            onProgress(InstallerProgress(stage: .downloading(bytesWritten: written, totalBytes: total)))
        }
        defer { try? FileManager.default.removeItem(at: downloadedDMG) }

        onProgress(InstallerProgress(stage: .verifying))
        try Self.verifyDMGChecksum(at: downloadedDMG, expectedSHA256Hex: expectedSHA256)

        onProgress(InstallerProgress(stage: .mounting))
        let mountPoint = try await mountDMG(at: downloadedDMG)

        // Guarantee unmount even if installation, verification, or cancellation throws.
        var installedVersion: String = latestVersion
        do {
            onProgress(InstallerProgress(stage: .verifying))
            let sourceApp = try findMKVToolNixApp(in: mountPoint)
            try Self.validateBundleStructureAndSymlinks(in: sourceApp)
            try await verifyOfficialCodeSignature(of: sourceApp)

            onProgress(InstallerProgress(stage: .installing))
            let stagingURL = try stageAppBundle(from: sourceApp, nextTo: managedAppURL)
            defer {
                if FileManager.default.fileExists(atPath: stagingURL.path) {
                    try? FileManager.default.removeItem(at: stagingURL)
                }
            }

            try Self.validateBundleStructureAndSymlinks(in: stagingURL)
            if hasQuarantineAttribute(at: stagingURL) {
                await stripQuarantineAttributeSafely(at: stagingURL)
            }

            onProgress(InstallerProgress(stage: .verifying))
            installedVersion = try await verifyInstalledBinaries(in: stagingURL) ?? latestVersion

            onProgress(InstallerProgress(stage: .installing))
            try Self.commitStagedApp(from: stagingURL, to: managedAppURL)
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

    /// Stages the bundle in the same directory, verifies symlink containment and binaries, and swaps atomically.
    public func installAppAtomically(from sourceAppURL: URL, to destinationAppURL: URL) throws {
        let stagingURL = try stageAppBundle(from: sourceAppURL, nextTo: destinationAppURL)
        defer {
            if FileManager.default.fileExists(atPath: stagingURL.path) {
                try? FileManager.default.removeItem(at: stagingURL)
            }
        }

        try Self.validateBundleStructureAndSymlinks(in: stagingURL)
        try Self.commitStagedApp(from: stagingURL, to: destinationAppURL)
    }

    /// Verifies `MKVToolNix.app` using `codesign --verify --deep --strict`, `codesign -dv --verbose=4`,
    /// and `spctl --assess --type exec`.
    public func verifyOfficialCodeSignature(of appURL: URL) async throws {
        let normalizedPath = URL(fileURLWithPath: appURL.path).standardizedFileURL.path

        let verifyResult = try await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/codesign"),
            arguments: ["--verify", "--deep", "--strict", "--verbose=2", normalizedPath]
        )
        guard verifyResult.exitCode == 0 else {
            let reason = verifyResult.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MKVToolNixInstallerError.verificationFailed(
                reason.isEmpty
                    ? "Code signature verification failed (exit code \(verifyResult.exitCode))."
                    : "Code signature verification failed: \(reason)"
            )
        }

        let detailsResult = try await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/codesign"),
            arguments: ["-dv", "--verbose=4", normalizedPath]
        )
        guard detailsResult.exitCode == 0 else {
            throw MKVToolNixInstallerError.verificationFailed(
                "Could not inspect MKVToolNix.app signing identity (exit code \(detailsResult.exitCode))."
            )
        }

        let spctlResult = try? await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/spctl"),
            arguments: ["--assess", "--type", "exec", "--verbose=4", normalizedPath]
        )
        let spctlAccepted = (spctlResult?.exitCode == 0)

        let combinedDetails = detailsResult.stdoutString + "\n" + detailsResult.stderrString
        _ = try Self.evaluateCodeSignatureDetails(
            codesignDetailsOutput: combinedDetails,
            spctlAccepted: spctlAccepted
        )
    }

    // MARK: - Private Network Helpers

    private func fetchPinnedData(
        from url: URL,
        requireReleasesPath: Bool,
        maxBytes: Int
    ) async throws -> (data: Data, statusCode: Int) {
        guard Self.isAllowedOfficialDownloadURL(url, requireReleasesPath: requireReleasesPath) else {
            throw MKVToolNixInstallerError.networkFailure("Blocked untrusted URL: \(url.absoluteString)")
        }

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20

        let redirectDelegate = OfficialRedirectDelegate(requireReleasesPath: requireReleasesPath)

        let asyncBytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (asyncBytes, response) = try await urlSession.bytes(for: request, delegate: redirectDelegate)
        } catch {
            if let blockedURL = redirectDelegate.blockedRedirectURL {
                throw MKVToolNixInstallerError.networkFailure("Blocked redirect to untrusted URL: \(blockedURL.absoluteString)")
            }
            throw MKVToolNixInstallerError.networkFailure(error.localizedDescription)
        }

        if let blockedURL = redirectDelegate.blockedRedirectURL {
            throw MKVToolNixInstallerError.networkFailure("Blocked redirect to untrusted URL: \(blockedURL.absoluteString)")
        }

        guard let http = response as? HTTPURLResponse else {
            throw MKVToolNixInstallerError.networkFailure("Expected HTTP response from mkvtoolnix.download.")
        }

        if (300...399).contains(http.statusCode) {
            throw MKVToolNixInstallerError.networkFailure("Blocked redirect response (HTTP \(http.statusCode)).")
        }

        if let finalURL = http.url,
           !Self.isAllowedOfficialDownloadURL(finalURL, requireReleasesPath: requireReleasesPath) {
            throw MKVToolNixInstallerError.networkFailure("Blocked untrusted final URL: \(finalURL.absoluteString)")
        }

        if http.expectedContentLength > Int64(maxBytes) {
            throw MKVToolNixInstallerError.networkFailure(
                "Response from \(url.lastPathComponent) exceeds maximum allowed size (\(maxBytes) bytes)."
            )
        }

        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(http.expectedContentLength), maxBytes))
        }

        do {
            for try await byte in asyncBytes {
                if data.count >= maxBytes {
                    throw MKVToolNixInstallerError.networkFailure(
                        "Response from \(url.lastPathComponent) exceeds maximum allowed size (\(maxBytes) bytes)."
                    )
                }
                data.append(byte)
            }
        } catch let installerError as MKVToolNixInstallerError {
            throw installerError
        } catch {
            throw MKVToolNixInstallerError.networkFailure(error.localizedDescription)
        }

        return (data, http.statusCode)
    }

    func downloadDMG(
        from remoteURL: URL,
        maxDownloadBytes: Int64 = maxDMGDownloadBytes,
        onBytes: @Sendable @escaping (Int64, Int64) -> Void
    ) async throws -> URL {
        guard Self.isAllowedOfficialDownloadURL(remoteURL, requireReleasesPath: true) else {
            throw MKVToolNixInstallerError.downloadFailed("Blocked untrusted download URL: \(remoteURL.absoluteString)")
        }

        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReInviska-MKVToolNix-\(UUID().uuidString).dmg")

        let downloader = StreamingDMGDownloader(
            destinationURL: destinationURL,
            baseConfiguration: urlSession.configuration,
            maxDownloadBytes: maxDownloadBytes,
            onBytes: onBytes
        )
        return try await downloader.download(from: remoteURL)
    }

    // MARK: - Private Mounting & Staging Helpers

    private func mountDMG(at dmgURL: URL) async throws -> URL {
        let normalizedDMGPath = URL(fileURLWithPath: dmgURL.path).standardizedFileURL.path
        let result = try await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/hdiutil"),
            arguments: ["attach", normalizedDMGPath, "-nobrowse", "-readonly", "-plist"]
        )
        guard result.exitCode == 0 else {
            let err = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MKVToolNixInstallerError.mountFailed(err.isEmpty ? "hdiutil exited with code \(result.exitCode)" : err)
        }
        let mountPoint = try Self.parseHDIUtilMountPoint(fromPlistData: result.stdout)
        Self.activeMountPoints.withLock { _ = $0.insert(mountPoint.path) }
        return mountPoint
    }

    private func detachDMG(at mountPoint: URL) async {
        // Run detached so hdiutil detach completes even if the install task was cancelled.
        await Task.detached(priority: .utility) {
            _ = try? await ProcessRunner.runAndCapture(
                executableURL: URL(fileURLWithPath: "/usr/bin/hdiutil"),
                arguments: ["detach", mountPoint.path, "-force"]
            )
            Self.activeMountPoints.withLock { _ = $0.remove(mountPoint.path) }
        }.value
    }

    private func findMKVToolNixApp(in mountPoint: URL) throws -> URL {
        let entries = try FileManager.default.contentsOfDirectory(
            at: mountPoint,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        guard let appURL = entries.first(where: { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("MKVToolNix") && name.hasSuffix(".app") else {
                return false
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }) else {
            throw MKVToolNixInstallerError.appBundleNotFoundInDMG
        }
        return appURL
    }

    private func stageAppBundle(from sourceAppURL: URL, nextTo destinationAppURL: URL) throws -> URL {
        let fm = FileManager.default
        let sourceValues = try sourceAppURL.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard sourceValues.isDirectory == true && sourceValues.isSymbolicLink != true else {
            throw MKVToolNixInstallerError.verificationFailed("Source app bundle is not a regular directory.")
        }

        let parentDir = destinationAppURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let stagingURL = parentDir.appendingPathComponent(".MKVToolNix.app.staging-\(UUID().uuidString)", isDirectory: true)
        try fm.copyItem(at: sourceAppURL, to: stagingURL)
        return stagingURL
    }

    private static func commitStagedApp(from stagingURL: URL, to destinationAppURL: URL) throws {
        let fm = FileManager.default
        var st = stat()
        let existsAtDest = (Darwin.lstat(destinationAppURL.path, &st) == 0)

        if existsAtDest {
            if (st.st_mode & S_IFMT) == S_IFLNK {
                // Remove dangling or live symlink directly before moving staged bundle into place.
                try fm.removeItem(at: destinationAppURL)
                try fm.moveItem(at: stagingURL, to: destinationAppURL)
            } else {
                _ = try fm.replaceItemAt(
                    destinationAppURL,
                    withItemAt: stagingURL,
                    backupItemName: nil,
                    options: [.usingNewMetadataOnly]
                )
            }
        } else {
            try fm.moveItem(at: stagingURL, to: destinationAppURL)
        }
    }

    private func hasQuarantineAttribute(at appURL: URL) -> Bool {
        Darwin.getxattr(appURL.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
    }

    private func stripQuarantineAttributeSafely(at stagingURL: URL) async {
        // Only invoked after codesign verification and symlink containment checks pass;
        // `-s` prevents following symlinks and `--` ends option parsing.
        _ = try? await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/xattr"),
            arguments: ["-drs", "com.apple.quarantine", "--", stagingURL.path]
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

    // MARK: - Private Parsing Helpers

    private static func normalizedDirectoryPath(_ url: URL) -> String {
        var path = url.standardized.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }

    private static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9")
                || (scalar >= "a" && scalar <= "f")
                || (scalar >= "A" && scalar <= "F")
        }
    }

    private static func parseBSDChecksumLine(_ line: String) -> (fileBaseName: String, hex: String)? {
        let pattern = #"^SHA256\s*\((.+)\)\s*=\s*([0-9A-Fa-f]{64})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, options: [], range: range),
              match.numberOfRanges == 3,
              let nameRange = Range(match.range(at: 1), in: line),
              let hexRange = Range(match.range(at: 2), in: line) else {
            return nil
        }
        var rawName = String(line[nameRange]).trimmingCharacters(in: .whitespaces)
        while rawName.hasPrefix("./") {
            rawName.removeFirst(2)
        }
        let baseName = (rawName as NSString).lastPathComponent
        return (baseName, String(line[hexRange]).lowercased())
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

// MARK: - HTTPS Host & Redirect Pinning Delegate

private final class OfficialRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private let requireReleasesPath: Bool
    private let blockedURLState = OSAllocatedUnfairLock<URL?>(initialState: nil)

    init(requireReleasesPath: Bool) {
        self.requireReleasesPath = requireReleasesPath
    }

    var blockedRedirectURL: URL? {
        blockedURLState.withLock { $0 }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url,
              MKVToolNixInstallerService.isAllowedOfficialDownloadURL(
                  targetURL,
                  requireReleasesPath: requireReleasesPath
              ) else {
            if let targetURL = request.url {
                blockedURLState.withLock { $0 = targetURL }
            }
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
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
    private let protocolClasses: [AnyClass]?
    private let additionalHeaders: [String: String]?
    private let maxDownloadBytes: Int64
    private let onBytes: @Sendable (Int64, Int64) -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    private struct State: Sendable {
        var continuation: CheckedContinuation<URL, Error>?
        var pendingResult: Result<URL, Error>?
        var didComplete = false
        var cancelled = false
    }

    init(
        destinationURL: URL,
        baseConfiguration: URLSessionConfiguration,
        maxDownloadBytes: Int64,
        onBytes: @Sendable @escaping (Int64, Int64) -> Void
    ) {
        self.destinationURL = destinationURL
        self.protocolClasses = baseConfiguration.protocolClasses
        if let rawHeaders = baseConfiguration.httpAdditionalHeaders {
            var stringHeaders: [String: String] = [:]
            for (k, v) in rawHeaders {
                if let ks = k as? String, let vs = v as? String {
                    stringHeaders[ks] = vs
                }
            }
            self.additionalHeaders = stringHeaders.isEmpty ? nil : stringHeaders
        } else {
            self.additionalHeaders = nil
        }
        self.maxDownloadBytes = maxDownloadBytes
        self.onBytes = onBytes
    }

    func download(from remoteURL: URL) async throws -> URL {
        guard MKVToolNixInstallerService.isAllowedOfficialDownloadURL(remoteURL, requireReleasesPath: true) else {
            throw MKVToolNixInstallerError.downloadFailed("Blocked untrusted download URL: \(remoteURL.absoluteString)")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 3600
        if let protocolClasses {
            config.protocolClasses = protocolClasses
        }
        if let additionalHeaders {
            config.httpAdditionalHeaders = additionalHeaders
        }

        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: remoteURL)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let immediateResult: Result<URL, Error>? = state.withLock { s in
                    if s.didComplete {
                        return s.pendingResult ?? .failure(CancellationError())
                    }
                    if s.cancelled || Task.isCancelled {
                        s.didComplete = true
                        s.cancelled = true
                        s.pendingResult = .failure(CancellationError())
                        return .failure(CancellationError())
                    }
                    s.continuation = continuation
                    return nil
                }

                if let immediateResult {
                    task.cancel()
                    session.invalidateAndCancel()
                    continuation.resume(with: immediateResult)
                } else {
                    task.resume()
                }
            }
        } onCancel: {
            let contToResume: CheckedContinuation<URL, Error>? = state.withLock { s in
                s.cancelled = true
                guard !s.didComplete else { return nil }
                s.didComplete = true
                s.pendingResult = .failure(CancellationError())
                let cont = s.continuation
                s.continuation = nil
                return cont
            }
            task.cancel()
            session.invalidateAndCancel()
            contToResume?.resume(throwing: CancellationError())
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url,
              MKVToolNixInstallerService.isAllowedOfficialDownloadURL(targetURL, requireReleasesPath: true) else {
            let targetDesc = request.url?.absoluteString ?? "unknown URL"
            completionHandler(nil)
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed("Blocked redirect to untrusted URL: \(targetDesc)")))
            task.cancel()
            session.invalidateAndCancel()
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesExpectedToWrite > maxDownloadBytes || totalBytesWritten > maxDownloadBytes {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed("DMG download exceeds maximum allowed size (\(maxDownloadBytes) bytes).")))
            downloadTask.cancel()
            session.invalidateAndCancel()
            return
        }
        onBytes(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        defer { session.finishTasksAndInvalidate() }

        guard let http = downloadTask.response as? HTTPURLResponse else {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed("Expected an HTTPS response for DMG download.")))
            return
        }

        guard (200...299).contains(http.statusCode) else {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed("HTTP \(http.statusCode)")))
            return
        }

        if let finalURL = http.url,
           !MKVToolNixInstallerService.isAllowedOfficialDownloadURL(finalURL, requireReleasesPath: true) {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed("Blocked untrusted final URL: \(finalURL.absoluteString)")))
            return
        }

        do {
            let fm = FileManager.default
            let attrs = try fm.attributesOfItem(atPath: location.path)
            let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if fileSize > maxDownloadBytes {
                finish(with: .failure(MKVToolNixInstallerError.downloadFailed("Downloaded DMG exceeds maximum allowed size.")))
                return
            }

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
            let nsErr = error as NSError
            if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                finish(with: .failure(CancellationError()))
            } else {
                finish(with: .failure(MKVToolNixInstallerError.downloadFailed(error.localizedDescription)))
            }
        } else {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed("Download finished without producing a file.")))
        }
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        if let error {
            finish(with: .failure(MKVToolNixInstallerError.downloadFailed(error.localizedDescription)))
        } else {
            finish(with: .failure(CancellationError()))
        }
    }

    private func finish(with result: Result<URL, Error>) {
        let continuation: CheckedContinuation<URL, Error>? = state.withLock { s in
            guard !s.didComplete else { return nil }
            s.didComplete = true
            s.pendingResult = result
            let cont = s.continuation
            s.continuation = nil
            return cont
        }
        continuation?.resume(with: result)
    }
}
