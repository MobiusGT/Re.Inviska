import Foundation

public enum ToolSource: String, Equatable, Sendable {
    case customDirectory = "Custom Directory"
    case appManaged = "App-Managed"
    case homebrew = "Homebrew (Apple Silicon)"
    case applicationsFolder = "Applications Folder"
    case macPorts = "MacPorts"
    case notFound = "Not Installed"
}

public enum ToolInstallState: Equatable, Sendable {
    case installed
    case updateAvailable(latest: String)
    case notFound

    public var displayTitle: String {
        switch self {
        case .installed: "Installed"
        case .updateAvailable: "Update Available"
        case .notFound: "Not Found"
        }
    }
}

/// Parsed `(major, minor, patch)` version of an installed MKVToolNix CLI (`mkvmerge` / `mkvextract`).
public struct MKVToolNixVersion: Equatable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public var tuple: (major: Int, minor: Int, patch: Int) {
        (major, minor, patch)
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: MKVToolNixVersion, rhs: MKVToolNixVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

public struct ToolDiscoveryResult: Equatable, Sendable {
    public let mkvmergeURL: URL?
    public let mkvextractURL: URL?
    public let mkvpropeditURL: URL?
    public let source: ToolSource
    public let installedVersion: String?
    public let parsedVersion: MKVToolNixVersion?
    public let mkvmergeVersionLine: String?
    public let mkvextractVersionLine: String?
    public let homebrewAvailable: Bool
    public let isVersionSupported: Bool
    public let versionWarning: String?

    public init(
        mkvmergeURL: URL?,
        mkvextractURL: URL?,
        mkvpropeditURL: URL? = nil,
        source: ToolSource,
        installedVersion: String?,
        mkvmergeVersionLine: String? = nil,
        mkvextractVersionLine: String? = nil,
        homebrewAvailable: Bool = false,
        parsedVersion: MKVToolNixVersion? = nil,
        isVersionSupported: Bool? = nil,
        versionWarning: String? = nil
    ) {
        let toolsPresent = mkvmergeURL != nil || mkvextractURL != nil
        let evaluated = ToolDiscoveryService.evaluateVersion(
            mkvmergeVersionLine: mkvmergeVersionLine,
            mkvextractVersionLine: mkvextractVersionLine,
            installedVersion: installedVersion,
            toolsPresent: toolsPresent
        )
        let resolvedVersion = parsedVersion ?? evaluated.parsedVersion
        let resolvedSupported = isVersionSupported
            ?? (toolsPresent ? resolvedVersion.map(ToolDiscoveryService.isVersionSupported) ?? false : false)
        let resolvedWarning = versionWarning
            ?? (isVersionSupported == true ? nil : ToolDiscoveryService.versionWarning(
                for: resolvedVersion,
                toolsPresent: toolsPresent
            ))

        self.mkvmergeURL = mkvmergeURL
        self.mkvextractURL = mkvextractURL
        self.mkvpropeditURL = mkvpropeditURL
        self.source = source
        self.installedVersion = installedVersion
        self.parsedVersion = resolvedVersion
        self.mkvmergeVersionLine = mkvmergeVersionLine
        self.mkvextractVersionLine = mkvextractVersionLine
        self.homebrewAvailable = homebrewAvailable
        self.isVersionSupported = resolvedSupported
        self.versionWarning = resolvedWarning
    }

    public var isReady: Bool {
        mkvmergeURL != nil && mkvextractURL != nil
    }
}

public struct InstallerProgress: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case idle
        case checkingRelease
        case resolvingDownload
        case downloading(bytesWritten: Int64, totalBytes: Int64)
        case mounting
        case installing
        case verifying
        case completed(version: String)
        case failed(String)
    }

    public let stage: Stage

    public init(stage: Stage = .idle) {
        self.stage = stage
    }

    public var isActive: Bool {
        switch stage {
        case .checkingRelease, .resolvingDownload, .downloading, .mounting, .installing, .verifying:
            return true
        case .idle, .completed, .failed:
            return false
        }
    }

    public var fractionCompleted: Double? {
        switch stage {
        case .downloading(let written, let total) where total > 0:
            return min(max(Double(written) / Double(total), 0), 1)
        default:
            return nil
        }
    }

    public var statusText: String {
        switch stage {
        case .idle:
            return ""
        case .checkingRelease:
            return "Checking latest MKVToolNix release…"
        case .resolvingDownload:
            return "Finding Apple Silicon DMG download…"
        case .downloading(let written, let total):
            let writtenMB = Double(written) / 1_048_576.0
            if total > 0 {
                let totalMB = Double(total) / 1_048_576.0
                return String(format: "Downloading MKVToolNix… %.1f MB / %.1f MB", writtenMB, totalMB)
            } else {
                return String(format: "Downloading MKVToolNix… %.1f MB", writtenMB)
            }
        case .mounting:
            return "Mounting MKVToolNix disk image…"
        case .installing:
            return "Installing MKVToolNix.app to Application Support…"
        case .verifying:
            return "Verifying mkvmerge and mkvextract…"
        case .completed(let version):
            return "Installed MKVToolNix v\(version) successfully."
        case .failed(let message):
            return message
        }
    }
}
