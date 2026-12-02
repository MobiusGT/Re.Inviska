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

    private let versionProbe: VersionProbe

    public init(versionProbe: @escaping VersionProbe = ToolDiscoveryService.defaultVersionProbe) {
        self.versionProbe = versionProbe
    }

    /// Discovers `mkvmerge` and `mkvextract` following exact Re:Inviska priority order:
    /// 1. Custom user directory
    /// 2. App-managed official install (`~/Library/Application Support/ReInviska/MKVToolNix.app/Contents/MacOS`)
    /// 3. Apple Silicon Homebrew (`/opt/homebrew/bin`)
    /// 4. `/Applications/MKVToolNix.app/Contents/MacOS` and `/Applications/MKVToolNix*.app/Contents/MacOS` (newest first)
    /// 5. `/opt/local/bin`
    public func discover(configuration: ToolDiscoveryConfiguration) async -> ToolDiscoveryResult {
        let fm = FileManager.default
        let homebrewAvailable = fm.isExecutableFile(atPath: configuration.homebrewExecutableURL.path)

        let candidates = Self.candidateDirectories(configuration: configuration)

        // Prefer the highest-priority directory that contains BOTH mkvmerge and mkvextract.
        for candidate in candidates {
            let mergeURL = candidate.directory.appendingPathComponent("mkvmerge", isDirectory: false)
            let extractURL = candidate.directory.appendingPathComponent("mkvextract", isDirectory: false)
            if fm.isExecutableFile(atPath: mergeURL.path) && fm.isExecutableFile(atPath: extractURL.path) {
                let mergeLine = await versionProbe(mergeURL)
                let extractLine = await versionProbe(extractURL)
                let version = mergeLine.flatMap { SemanticVersion.extractFirst(from: $0)?.rawString }
                    ?? extractLine.flatMap { SemanticVersion.extractFirst(from: $0)?.rawString }
                return ToolDiscoveryResult(
                    mkvmergeURL: mergeURL,
                    mkvextractURL: extractURL,
                    source: candidate.source,
                    installedVersion: version,
                    mkvmergeVersionLine: mergeLine,
                    mkvextractVersionLine: extractLine,
                    homebrewAvailable: homebrewAvailable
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

        return ToolDiscoveryResult(
            mkvmergeURL: foundMerge?.url,
            mkvextractURL: foundExtract?.url,
            source: foundMerge?.source ?? foundExtract?.source ?? .notFound,
            installedVersion: version,
            mkvmergeVersionLine: mergeLine,
            mkvextractVersionLine: extractLine,
            homebrewAvailable: homebrewAvailable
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
