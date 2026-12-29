import Foundation
@testable import ReInviskaCore
import Testing

@Suite("VolumeStorageService")
struct VolumeStorageServiceTests {
    private struct StubLocalityChecker: VolumeLocalityChecking {
        let map: [String: VolumeCharacteristics]

        func volumeCharacteristics(for url: URL) -> VolumeCharacteristics? {
            let path = url.standardizedFileURL.path
            // Longest-prefix match so nested mount paths override `/`.
            let matched = map
                .filter { path.hasPrefix($0.key) }
                .max { $0.key.count < $1.key.count }
            return matched?.value
        }
    }

    struct ConcurrencyCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let sources: [String]
        let destinations: [String]
        let volumes: [String: VolumeCharacteristics]
        let allowConcurrentSSD: Bool
        let expectedConcurrency: Int
    }

    static let concurrencyCases: [ConcurrencyCase] = [
        ConcurrencyCase(
            testDescription: "all internal local SSD paths with preference enabled -> 2",
            sources: ["/Internal/A.mkv", "/Internal/B.mkv"],
            destinations: ["/Internal/Out"],
            volumes: ["/Internal": VolumeCharacteristics(isLocal: true, isInternal: true)],
            allowConcurrentSSD: true,
            expectedConcurrency: 2
        ),
        ConcurrencyCase(
            testDescription: "internal local SSD with preference disabled -> 1",
            sources: ["/Internal/A.mkv", "/Internal/B.mkv"],
            destinations: ["/Internal/Out"],
            volumes: ["/Internal": VolumeCharacteristics(isLocal: true, isInternal: true)],
            allowConcurrentSSD: false,
            expectedConcurrency: 1
        ),
        ConcurrencyCase(
            testDescription: "external USB drive source (local but not internal) -> 1",
            sources: ["/Volumes/USB/A.mkv"],
            destinations: ["/Internal/Out"],
            volumes: [
                "/Internal": VolumeCharacteristics(isLocal: true, isInternal: true),
                "/Volumes/USB": VolumeCharacteristics(isLocal: true, isInternal: false)
            ],
            allowConcurrentSSD: true,
            expectedConcurrency: 1
        ),
        ConcurrencyCase(
            testDescription: "external USB drive destination -> 1",
            sources: ["/Internal/A.mkv"],
            destinations: ["/Volumes/USB/Out"],
            volumes: [
                "/Internal": VolumeCharacteristics(isLocal: true, isInternal: true),
                "/Volumes/USB": VolumeCharacteristics(isLocal: true, isInternal: false)
            ],
            allowConcurrentSSD: true,
            expectedConcurrency: 1
        ),
        ConcurrencyCase(
            testDescription: "network SMB volume (non-local, non-internal) -> 1",
            sources: ["/Volumes/NAS/A.mkv"],
            destinations: ["/Volumes/NAS/Out"],
            volumes: ["/Volumes/NAS": VolumeCharacteristics(isLocal: false, isInternal: false)],
            allowConcurrentSSD: true,
            expectedConcurrency: 1
        ),
        ConcurrencyCase(
            testDescription: "mixed batch (one internal SSD + one external volume) -> 1",
            sources: ["/Internal/A.mkv", "/Volumes/HDD/B.mkv"],
            destinations: ["/Internal/Out"],
            volumes: [
                "/Internal": VolumeCharacteristics(isLocal: true, isInternal: true),
                "/Volumes/HDD": VolumeCharacteristics(isLocal: true, isInternal: false)
            ],
            allowConcurrentSSD: true,
            expectedConcurrency: 1
        ),
        ConcurrencyCase(
            testDescription: "unknown volume metadata returns safe fallback -> 1",
            sources: ["/Unknown/A.mkv"],
            destinations: ["/Internal/Out"],
            volumes: ["/Internal": VolumeCharacteristics(isLocal: true, isInternal: true)],
            allowConcurrentSSD: true,
            expectedConcurrency: 1
        ),
        ConcurrencyCase(
            testDescription: "empty URLs return safe fallback -> 1",
            sources: [],
            destinations: [],
            volumes: ["/Internal": VolumeCharacteristics(isLocal: true, isInternal: true)],
            allowConcurrentSSD: true,
            expectedConcurrency: 1
        )
    ]

    @Test("recommendedConcurrency honors local && internal SSD check and preference", arguments: concurrencyCases)
    func recommendedConcurrency(_ testCase: ConcurrencyCase) {
        let service = VolumeStorageService(
            localityChecker: StubLocalityChecker(map: testCase.volumes)
        )
        let concurrency = service.recommendedConcurrency(
            forSourceURLs: testCase.sources.map { URL(fileURLWithPath: $0) },
            destinationURLs: testCase.destinations.map { URL(fileURLWithPath: $0, isDirectory: true) },
            allowConcurrentSSD: testCase.allowConcurrentSSD
        )
        #expect(concurrency == testCase.expectedConcurrency)
    }

    @Test("Non-file URLs force concurrency 1 and return nil available disk bytes")
    func nonFileURLsRejectedSafely() {
        let service = VolumeStorageService(
            localityChecker: StubLocalityChecker(map: [
                "/": VolumeCharacteristics(isLocal: true, isInternal: true)
            ]),
            availableDiskBytesProvider: { _ in 50_000_000_000 }
        )
        let remoteURL = URL(string: "https://example.com/video.mkv")!
        #expect(service.recommendedConcurrency(
            forSourceURLs: [remoteURL],
            destinationURLs: [URL(fileURLWithPath: "/tmp")],
            allowConcurrentSSD: true
        ) == 1)
        #expect(service.availableDiskBytes(for: remoteURL) == nil)
    }

    @Test("SystemVolumeLocalityChecker resolves prospective non-existent subdirectories to nearest existing ancestor")
    func systemCheckerProspectiveSubdirectory() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("reinviska-vol-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let prospectiveChild = tempDir
            .appendingPathComponent("NotCreatedYet", isDirectory: true)
            .appendingPathComponent("Nested", isDirectory: true)
        let capacity = SystemVolumeLocalityChecker.availableCapacityForImportantUsage(at: prospectiveChild)
        #expect(capacity != nil)
        #expect((capacity ?? 0) > 0)

        let characteristics = SystemVolumeLocalityChecker().volumeCharacteristics(for: prospectiveChild)
        #expect(characteristics != nil)
        #expect(characteristics?.isLocal == true)
    }

    @Test("Zero important-usage capacity falls back to the standard capacity", arguments: [
        (0, 65_000_000, 65_000_000),   // exFAT, FAT32 and HFS+
        (nil, 42, 42),
        (90, 40, 90),
        (0, 0, 0),
        (0, nil, 0),
        (nil, nil, nil)
    ] as [(Int64?, Int64?, Int64?)])
    func usableCapacity(important: Int64?, standard: Int64?, expected: Int64?) {
        #expect(SystemVolumeLocalityChecker.usableCapacity(important: important, standard: standard) == expected)
    }
}
