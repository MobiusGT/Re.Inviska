import Foundation

public struct ToolDiscoveryConfiguration: Sendable {
    public let customDirectory: URL?
    public let managedBinDirectory: URL
    public let homebrewBinDirectory: URL
    public let applicationsDirectory: URL
    public let macPortsBinDirectory: URL
    public let homebrewExecutableURL: URL

    public init(
        customDirectory: URL? = nil,
        managedBinDirectory: URL = AppConstants.managedMKVToolNixBinDirectory,
        homebrewBinDirectory: URL = URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true),
        applicationsDirectory: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
        macPortsBinDirectory: URL = URL(fileURLWithPath: "/opt/local/bin", isDirectory: true),
        homebrewExecutableURL: URL = URL(fileURLWithPath: "/opt/homebrew/bin/brew", isDirectory: false)
    ) {
        self.customDirectory = customDirectory
        self.managedBinDirectory = managedBinDirectory
        self.homebrewBinDirectory = homebrewBinDirectory
        self.applicationsDirectory = applicationsDirectory
        self.macPortsBinDirectory = macPortsBinDirectory
        self.homebrewExecutableURL = homebrewExecutableURL
    }
}

public struct ToolDiscoveryService: Sendable {
    public typealias VersionProbe = @Sendable (URL) async -> String?

    /// Minimum recommended MKVToolNix version (`v60.0.0`), guaranteeing `timestamps_v2`,
    /// `--gui-mode`, and modern `mkvmerge -J` Matroska track flag fields.
    public static let minimumRecommendedVersion = MKVToolNixVersion(major: 60, minor: 0, patch: 0)

    private let versionProbe: VersionProbe

    public init(versionProbe: @escaping VersionProbe = ToolDiscoveryService.defaultVersionProbe) {
        self.versionProbe = versionProbe
    }

    /// Parses `(major, minor, patch)` from `mkvextract --version` / `mkvmerge --version` output
    /// (e.g., `mkvextract v104.0 ('Chimera') 64-bit` or `mkvextract v17.0.0 ('Beethoven') 64-bit`),
    /// as well as standalone version strings like `v60.0.0` or `60.0`.
    public static func parseVersion(from output: String) -> MKVToolNixVersion? {
        guard let firstLine = output
            .split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) else {
            return nil
        }

        let tokens = firstLine.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return nil }

        // Prefer the first `v`-prefixed version token (standard `mkvmerge`/`mkvextract` format).
        for token in tokens {
            if token.hasPrefix("v") || token.hasPrefix("V"),
               let parsed = parseVersionToken(String(token.dropFirst())) {
                return parsed
            }
        }

        // Allow a standalone bare version string (e.g. `"60.0"` or `"60.0.0"`).
        if tokens.count == 1 {
            return parseVersionToken(tokens[0])
        }

        return nil
    }

    private static func parseVersionToken(_ raw: String) -> MKVToolNixVersion? {
        guard !raw.isEmpty else { return nil }
        // Strip an optional prerelease suffix such as `-rc1`, requiring at least one char after `-`.
        let core: Substring
        if let dashIndex = raw.firstIndex(of: "-") {
            let suffix = raw[raw.index(after: dashIndex)...]
            guard !suffix.isEmpty,
                  suffix.unicodeScalars.allSatisfy({
                      ($0 >= "0" && $0 <= "9") || ($0 >= "A" && $0 <= "Z")
                          || ($0 >= "a" && $0 <= "z") || $0 == "." || $0 == "_" || $0 == "-"
                  }) else {
                return nil
            }
            core = raw[..<dashIndex]
        } else {
            core = raw[...]
        }

        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }

        var numbers: [Int] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty,
                  part.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }),
                  let value = Int(part) else {
                return nil
            }
            numbers.append(value)
        }

        let patch = numbers.count == 3 ? numbers[2] : 0
        return MKVToolNixVersion(major: numbers[0], minor: numbers[1], patch: patch)
    }

    /// Returns `true` when `version` meets or exceeds `minimumRecommendedVersion` (`v60.0.0`).
    public static func isVersionSupported(_ version: MKVToolNixVersion) -> Bool {
        version >= minimumRecommendedVersion
    }

    /// Returns a human-readable warning when tools are installed but older than `minimumRecommendedVersion`
    /// or when their version cannot be parsed; returns `nil` when supported or when tools are not installed.
    public static func versionWarning(
        for version: MKVToolNixVersion?,
        toolsPresent: Bool = true
    ) -> String? {
        guard toolsPresent else { return nil }
        guard let version else {
            return "Could not determine the installed MKVToolNix version (minimum recommended: v\(minimumRecommendedVersion))."
        }
        guard !isVersionSupported(version) else { return nil }
        return "Installed MKVToolNix v\(version) is older than the recommended minimum v\(minimumRecommendedVersion) (required for timestamps_v2, --gui-mode, and full track flag support)."
    }

    /// Evaluates version compatibility from probed `mkvmerge` and `mkvextract` version lines
    /// (selecting the older version if the two binaries report mismatched versions).
    public static func evaluateVersion(
        mkvmergeVersionLine: String?,
        mkvextractVersionLine: String?,
        installedVersion: String? = nil,
        toolsPresent: Bool = true
    ) -> (parsedVersion: MKVToolNixVersion?, isSupported: Bool, warning: String?) {
        guard toolsPresent else {
            return (nil, false, nil)
        }
        let mergeVersion = mkvmergeVersionLine.flatMap(parseVersion(from:))
        let extractVersion = mkvextractVersionLine.flatMap(parseVersion(from:))

        let effectiveVersion: MKVToolNixVersion?
        if let mergeVersion, let extractVersion {
            effectiveVersion = min(mergeVersion, extractVersion)
        } else {
            effectiveVersion = mergeVersion
                ?? extractVersion
                ?? installedVersion.flatMap(parseVersion(from:))
        }

        let supported = effectiveVersion.map(isVersionSupported) ?? false
        let warning = versionWarning(for: effectiveVersion, toolsPresent: true)
        return (effectiveVersion, supported, warning)
    }

    /// Discovers `mkvmerge`, `mkvextract` and optional `mkvpropedit` following exact Re:Inviska priority order:
    /// 1. Custom user directory
    /// 2. App-managed official install (`~/Library/Application Support/ReInviska/MKVToolNix.app/Contents/MacOS`)
    /// 3. Apple Silicon Homebrew (`/opt/homebrew/bin`)
    /// 4. `/Applications/MKVToolNix.app/Contents/MacOS` and `/Applications/MKVToolNix*.app/Contents/MacOS` (newest first)
    /// 5. `/opt/local/bin`
    public func discover(configuration: ToolDiscoveryConfiguration) async -> ToolDiscoveryResult {
        let fm = FileManager.default
        let homebrewAvailable = fm.isExecutableFile(atPath: configuration.homebrewExecutableURL.path)

        let candidates = Self.candidateDirectories(configuration: configuration)

        // Header editing is optional and must never change the chosen extraction pair.
        let propEditURL = candidates.lazy.map {
            $0.directory.appendingPathComponent("mkvpropedit", isDirectory: false)
        }.first {
            var directory: ObjCBool = false
            return fm.fileExists(atPath: $0.path, isDirectory: &directory)
                && !directory.boolValue && fm.isExecutableFile(atPath: $0.path)
        }

        // Prefer the highest-priority directory that contains BOTH mkvmerge and mkvextract.
        for candidate in candidates {
            let mergeURL = candidate.directory.appendingPathComponent("mkvmerge", isDirectory: false)
            let extractURL = candidate.directory.appendingPathComponent("mkvextract", isDirectory: false)
            if fm.isExecutableFile(atPath: mergeURL.path) && fm.isExecutableFile(atPath: extractURL.path) {
                let mergeLine = await versionProbe(mergeURL)
                let extractLine = await versionProbe(extractURL)
                let version = mergeLine.flatMap { SemanticVersion.extractFirst(from: $0)?.rawString }
                    ?? extractLine.flatMap { SemanticVersion.extractFirst(from: $0)?.rawString }
                let versionCheck = Self.evaluateVersion(
                    mkvmergeVersionLine: mergeLine,
                    mkvextractVersionLine: extractLine,
                    installedVersion: version,
                    toolsPresent: true
                )
                return ToolDiscoveryResult(
                    mkvmergeURL: mergeURL,
                    mkvextractURL: extractURL,
                    mkvpropeditURL: propEditURL,
                    source: candidate.source,
                    installedVersion: version,
                    mkvmergeVersionLine: mergeLine,
                    mkvextractVersionLine: extractLine,
                    homebrewAvailable: homebrewAvailable,
                    parsedVersion: versionCheck.parsedVersion,
                    isVersionSupported: versionCheck.isSupported,
                    versionWarning: versionCheck.warning
                )
            }
        }

        // Partial fallback: detect if only one of the two binaries exists anywhere in priority order.
        var foundMerge: (url: URL, source: ToolSource)?
        var foundExtract: (url: URL, source: ToolSource)?

        for candidate in candidates {
            if foundMerge == nil {
                let mergeURL = candidate.directory.appendingPathComponent("mkvmerge", isDirectory: false)
                if fm.isExecutableFile(atPath: mergeURL.path) {
                    foundMerge = (mergeURL, candidate.source)
                }
            }
            if foundExtract == nil {
                let extractURL = candidate.directory.appendingPathComponent("mkvextract", isDirectory: false)
                if fm.isExecutableFile(atPath: extractURL.path) {
                    foundExtract = (extractURL, candidate.source)
                }
            }
            if foundMerge != nil && foundExtract != nil {
                break
            }
        }

        let mergeLine: String? = if let url = foundMerge?.url { await versionProbe(url) } else { nil }
        let extractLine: String? = if let url = foundExtract?.url { await versionProbe(url) } else { nil }
        let version = mergeLine.flatMap { SemanticVersion.extractFirst(from: $0)?.rawString }
            ?? extractLine.flatMap { SemanticVersion.extractFirst(from: $0)?.rawString }
        let toolsPresent = foundMerge != nil || foundExtract != nil
        let versionCheck = Self.evaluateVersion(
            mkvmergeVersionLine: mergeLine,
            mkvextractVersionLine: extractLine,
            installedVersion: version,
            toolsPresent: toolsPresent
        )

        return ToolDiscoveryResult(
            mkvmergeURL: foundMerge?.url,
            mkvextractURL: foundExtract?.url,
            mkvpropeditURL: propEditURL,
            source: foundMerge?.source ?? foundExtract?.source ?? .notFound,
            installedVersion: version,
            mkvmergeVersionLine: mergeLine,
            mkvextractVersionLine: extractLine,
            homebrewAvailable: homebrewAvailable,
            parsedVersion: versionCheck.parsedVersion,
            isVersionSupported: versionCheck.isSupported,
            versionWarning: versionCheck.warning
        )
    }

    public static func candidateDirectories(
        configuration: ToolDiscoveryConfiguration
    ) -> [(source: ToolSource, directory: URL)] {
        var result: [(source: ToolSource, directory: URL)] = []

        // 1. Custom user directory (also accept selecting an .app bundle directly)
        if let custom = configuration.customDirectory {
            result.append((.customDirectory, custom))
            if custom.pathExtension.lowercased() == "app" {
                result.append((.customDirectory, custom.appendingPathComponent("Contents/MacOS", isDirectory: true)))
            }
        }

        // 2. App-managed official install
        result.append((.appManaged, configuration.managedBinDirectory))

        // 3. Apple Silicon Homebrew
        result.append((.homebrew, configuration.homebrewBinDirectory))

        // 4. /Applications/MKVToolNix*.app/Contents/MacOS (newest first)
        for appBinDir in discoverApplicationsBundleDirectories(in: configuration.applicationsDirectory) {
            result.append((.applicationsFolder, appBinDir))
        }

        // 5. MacPorts
        result.append((.macPorts, configuration.macPortsBinDirectory))

        return result
    }

    public static func discoverApplicationsBundleDirectories(in applicationsDirectory: URL) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: applicationsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let matchingBundles = entries.filter { url in
            let name = url.lastPathComponent
            return name.hasPrefix("MKVToolNix") && name.hasSuffix(".app")
        }

        let sorted = matchingBundles.sorted { lhs, rhs in
            let lhsVersion = bundleVersion(for: lhs)
            let rhsVersion = bundleVersion(for: rhs)
            if let lv = lhsVersion, let rv = rhsVersion, lv != rv {
                return lv > rv
            }
            if lhsVersion != nil && rhsVersion == nil {
                return true
            }
            if lhsVersion == nil && rhsVersion != nil {
                return false
            }

            let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }

            return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedDescending
        }

        return sorted.map { $0.appendingPathComponent("Contents/MacOS", isDirectory: true) }
    }

    private static func bundleVersion(for appBundleURL: URL) -> SemanticVersion? {
        if let bundle = Bundle(url: appBundleURL),
           let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
           let parsed = SemanticVersion(shortVersion) {
            return parsed
        }
        return SemanticVersion.extractFirst(from: appBundleURL.lastPathComponent)
    }

    public static func computeInstallState(
        discovery: ToolDiscoveryResult,
        latestOfficialVersion: String?
    ) -> ToolInstallState {
        guard discovery.isReady else {
            return .notFound
        }
        if let latestStr = latestOfficialVersion,
           let latest = SemanticVersion(latestStr),
           let installedStr = discovery.installedVersion,
           let installed = SemanticVersion(installedStr),
           latest > installed {
            return .updateAvailable(latest: latestStr)
        }
        return .installed
    }

    public static let defaultVersionProbe: VersionProbe = { binaryURL in
        guard let execution = try? await ProcessRunner.runAndCapture(
            executableURL: binaryURL,
            arguments: ["--version"]
        ), execution.exitCode == 0 else {
            return nil
        }
        let output = execution.stdoutString.trimmingCharacters(in: .whitespacesAndNewlines)
        return output.split(whereSeparator: \.isNewline).first.map(String.init)
    }
}
