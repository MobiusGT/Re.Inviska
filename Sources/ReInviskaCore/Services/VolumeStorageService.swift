import Foundation

/// Locality and internal-storage flags for a mounted macOS volume.
public struct VolumeCharacteristics: Equatable, Sendable {
    public let isLocal: Bool
    public let isInternal: Bool

    public init(isLocal: Bool, isInternal: Bool) {
        self.isLocal = isLocal
        self.isInternal = isInternal
    }

    public var isLocalInternalVolume: Bool {
        isLocal && isInternal
    }
}

/// Testable seam for querying macOS volume locality (`volumeIsLocal` / `volumeIsInternal`).
public protocol VolumeLocalityChecking: Sendable {
    func volumeCharacteristics(for url: URL) -> VolumeCharacteristics?
}

/// Live macOS volume inspector backed by `URLResourceValues`.
public struct SystemVolumeLocalityChecker: VolumeLocalityChecking, Sendable {
    public init() {}

    public func volumeCharacteristics(for url: URL) -> VolumeCharacteristics? {
        guard let probeURL = Self.nearestExistingAncestor(for: url) else {
            return nil
        }
        guard let values = try? probeURL.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey]),
              let isLocal = values.volumeIsLocal,
              let isInternal = values.volumeIsInternal else {
            return nil
        }
        return VolumeCharacteristics(isLocal: isLocal, isInternal: isInternal)
    }

    /// Queries destination volume free space using `volumeAvailableCapacityForImportantUsage`
    /// (falling back to `volumeAvailableCapacity` when unavailable).
    public static func availableCapacityForImportantUsage(at url: URL) -> Int64? {
        guard let probeURL = nearestExistingAncestor(for: url) else {
            return nil
        }
        let values = try? probeURL.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        )
        return usableCapacity(
            important: values?.volumeAvailableCapacityForImportantUsage,
            standard: values?.volumeAvailableCapacity.map(Int64.init)
        )
    }

    /// macOS reports `0` for important usage on volumes other than APFS, so `0` defers to the standard capacity.
    internal static func usableCapacity(important: Int64?, standard: Int64?) -> Int64? {
        if let important, important > 0 {
            return important
        }
        return standard ?? important
    }

    /// Walks up parent components until an existing filesystem path is found so prospective
    /// (not-yet-created) output subdirectories still resolve to their target volume.
    internal static func nearestExistingAncestor(for url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let fm = FileManager.default
        var current = url.standardizedFileURL
        guard current.path.hasPrefix("/") else { return nil }

        while !fm.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent().standardizedFileURL
            if parent.path == current.path {
                return nil
            }
            current = parent
        }
        return current
    }
}

/// Evaluates safe extraction concurrency (`1` vs `2`) and destination volume capacity.
public struct VolumeStorageService: Sendable {
    public let localityChecker: any VolumeLocalityChecking
    public let availableDiskBytesProvider: @Sendable (URL) -> Int64?

    public init(
        localityChecker: any VolumeLocalityChecking = SystemVolumeLocalityChecker(),
        availableDiskBytesProvider: @escaping @Sendable (URL) -> Int64? = SystemVolumeLocalityChecker.availableCapacityForImportantUsage(at:)
    ) {
        self.localityChecker = localityChecker
        self.availableDiskBytesProvider = availableDiskBytesProvider
    }

    /// Returns `2` only when `allowConcurrentSSD == true` AND every source and destination volume
    /// reports `volumeIsLocal == true && volumeIsInternal == true`; otherwise returns `1`.
    public func recommendedConcurrency(
        forSourceURLs sourceURLs: [URL],
        destinationURLs: [URL],
        allowConcurrentSSD: Bool
    ) -> Int {
        guard allowConcurrentSSD else { return 1 }

        let allURLs = sourceURLs + destinationURLs
        guard !allURLs.isEmpty else { return 1 }

        for url in allURLs {
            guard url.isFileURL,
                  let characteristics = localityChecker.volumeCharacteristics(for: url),
                  characteristics.isLocalInternalVolume else {
                return 1
            }
        }
        return 2
    }

    /// Queries free disk bytes on the destination volume for `url`.
    public func availableDiskBytes(for url: URL) -> Int64? {
        guard url.isFileURL else { return nil }
        return availableDiskBytesProvider(url)
    }
}
