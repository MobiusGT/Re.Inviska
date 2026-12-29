import Foundation
import ReInviskaCore
import Testing

@Suite("ToolDiscoveryService", .timeLimit(.minutes(1)))
struct ToolDiscoveryServiceTests {
    @Test("Follows exact 5-tier priority order and picks newest Applications bundle")
    func discoveryPriorityOrder() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("reinviska-discovery-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let customDir = root.appendingPathComponent("custom", isDirectory: true)
        let managedDir = root.appendingPathComponent("managed/MKVToolNix.app/Contents/MacOS", isDirectory: true)
        let brewDir = root.appendingPathComponent("brew/bin", isDirectory: true)
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let oldAppBin = appsDir.appendingPathComponent("MKVToolNix-88.0.app/Contents/MacOS", isDirectory: true)
        let newAppBin = appsDir.appendingPathComponent("MKVToolNix-99.0.app/Contents/MacOS", isDirectory: true)
        let macPortsDir = root.appendingPathComponent("macports/bin", isDirectory: true)

        for dir in [customDir, managedDir, brewDir, oldAppBin, newAppBin, macPortsDir] {
            try createFakeTools(in: dir)
        }

        let service = ToolDiscoveryService { url in
            if url.path.contains("MKVToolNix-99.0") {
                return "mkvmerge v99.0 ('Buka') 64-bit"
            }
            return "mkvmerge v95.0 ('Test') 64-bit"
        }

        // 1. Custom directory wins over everything
        let r1 = await service.discover(configuration: ToolDiscoveryConfiguration(
            customDirectory: customDir,
            managedBinDirectory: managedDir,
            homebrewBinDirectory: brewDir,
            applicationsDirectory: appsDir,
            macPortsBinDirectory: macPortsDir,
            homebrewExecutableURL: root.appendingPathComponent("missing-brew")
        ))
        #expect(r1.source == .customDirectory)
        #expect(r1.isReady == true)
        #expect(r1.mkvpropeditURL == customDir.appendingPathComponent("mkvpropedit"))

        // 2. App-managed wins when no custom dir
        let r2 = await service.discover(configuration: ToolDiscoveryConfiguration(
            customDirectory: nil,
            managedBinDirectory: managedDir,
            homebrewBinDirectory: brewDir,
            applicationsDirectory: appsDir,
            macPortsBinDirectory: macPortsDir,
            homebrewExecutableURL: root.appendingPathComponent("missing-brew")
        ))
        #expect(r2.source == .appManaged)

        // 3. Homebrew wins when managed missing
        let r3 = await service.discover(configuration: ToolDiscoveryConfiguration(
            customDirectory: nil,
            managedBinDirectory: root.appendingPathComponent("missing-managed"),
            homebrewBinDirectory: brewDir,
            applicationsDirectory: appsDir,
            macPortsBinDirectory: macPortsDir,
            homebrewExecutableURL: root.appendingPathComponent("missing-brew")
        ))
        #expect(r3.source == .homebrew)

        // 4. Applications folder picks newest MKVToolNix-99.0.app over 88.0
        let r4 = await service.discover(configuration: ToolDiscoveryConfiguration(
            customDirectory: nil,
            managedBinDirectory: root.appendingPathComponent("missing-managed"),
            homebrewBinDirectory: root.appendingPathComponent("missing-brew-bin"),
            applicationsDirectory: appsDir,
            macPortsBinDirectory: macPortsDir,
            homebrewExecutableURL: root.appendingPathComponent("missing-brew")
        ))
        #expect(r4.source == .applicationsFolder)
        #expect(r4.mkvmergeURL?.path.contains("MKVToolNix-99.0.app") == true)
        #expect(r4.installedVersion == "99.0")
        let expectedEditor = newAppBin.appendingPathComponent("mkvpropedit").resolvingSymlinksInPath()
        #expect(r4.mkvpropeditURL?.resolvingSymlinksInPath() == expectedEditor)

        // 5. MacPorts fallback
        let r5 = await service.discover(configuration: ToolDiscoveryConfiguration(
            customDirectory: nil,
            managedBinDirectory: root.appendingPathComponent("missing-managed"),
            homebrewBinDirectory: root.appendingPathComponent("missing-brew-bin"),
            applicationsDirectory: root.appendingPathComponent("missing-apps"),
            macPortsBinDirectory: macPortsDir,
            homebrewExecutableURL: root.appendingPathComponent("missing-brew")
        ))
        #expect(r5.source == .macPorts)
    }

    @Test("A custom app bundle can lack mkvpropedit without losing extraction readiness")
    func optionalEditor() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Custom.app")
        let bin = bundle.appendingPathComponent("Contents/MacOS")
        try createFakeTools(in: bin)
        let editor = bin.appendingPathComponent("mkvpropedit")
        let config = ToolDiscoveryConfiguration(
            customDirectory: bundle, managedBinDirectory: root, homebrewBinDirectory: root,
            applicationsDirectory: root, macPortsBinDirectory: root, homebrewExecutableURL: root
        )
        let service = ToolDiscoveryService { _ in "v99.0" }
        let complete = await service.discover(configuration: config)
        #expect(complete.mkvpropeditURL == editor)
        try fm.removeItem(at: editor)
        let partial = await service.discover(configuration: config)
        #expect(partial.mkvpropeditURL == nil)
        #expect(partial.isReady)
        #expect(partial.source == .customDirectory)
    }

    @Test("Computes tool install states cleanly")
    func installStates() {
        let ready = ToolDiscoveryResult(
            mkvmergeURL: URL(fileURLWithPath: "/opt/homebrew/bin/mkvmerge"),
            mkvextractURL: URL(fileURLWithPath: "/opt/homebrew/bin/mkvextract"),
            source: .homebrew,
            installedVersion: "98.0"
        )
        #expect(ToolDiscoveryService.computeInstallState(discovery: ready, latestOfficialVersion: "99.0") == .updateAvailable(latest: "99.0"))
        #expect(ToolDiscoveryService.computeInstallState(discovery: ready, latestOfficialVersion: "98.0.0") == .installed)
        #expect(ToolDiscoveryService.computeInstallState(discovery: ready, latestOfficialVersion: nil) == .installed)

        let missing = ToolDiscoveryResult(mkvmergeURL: nil, mkvextractURL: nil, source: .notFound, installedVersion: nil)
        #expect(ToolDiscoveryService.computeInstallState(discovery: missing, latestOfficialVersion: "99.0") == .notFound)
    }

    private func createFakeTools(in directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["mkvmerge", "mkvextract", "mkvpropedit"] {
            let file = directory.appendingPathComponent(name)
            try "#!/bin/sh\necho ok\n".write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
    }

    // MARK: v1.2.0 Wave 1 — Version parsing & minimum-version check

    struct VersionParseCase: Sendable, CustomTestStringConvertible {
        let input: String
        let expected: MKVToolNixVersion?
        let expectedSupported: Bool?

        var testDescription: String { input.isEmpty ? "<empty>" : input }
    }

    @Test(
        "Parses mkvextract/mkvmerge 2-part, 3-part, and standalone versions and rejects malformed output",
        arguments: [
            VersionParseCase(
                input: "mkvextract v104.0 ('Chimera') 64-bit",
                expected: MKVToolNixVersion(major: 104, minor: 0, patch: 0),
                expectedSupported: true
            ),
            VersionParseCase(
                input: "mkvmerge v104.0 ('Chimera') 64-bit",
                expected: MKVToolNixVersion(major: 104, minor: 0, patch: 0),
                expectedSupported: true
            ),
            VersionParseCase(
                input: "mkvextract v60.0 ('Clouds in My Coffee') 64-bit",
                expected: MKVToolNixVersion(major: 60, minor: 0, patch: 0),
                expectedSupported: true
            ),
            VersionParseCase(
                input: "mkvextract v60.0.0 ('Clouds in My Coffee') 64-bit",
                expected: MKVToolNixVersion(major: 60, minor: 0, patch: 0),
                expectedSupported: true
            ),
            VersionParseCase(
                input: "mkvmerge v60.0.1 ('Patch') 64-bit",
                expected: MKVToolNixVersion(major: 60, minor: 0, patch: 1),
                expectedSupported: true
            ),
            VersionParseCase(
                input: "mkvextract v59.9.9 ('Before Minimum') 64-bit",
                expected: MKVToolNixVersion(major: 59, minor: 9, patch: 9),
                expectedSupported: false
            ),
            VersionParseCase(
                input: "mkvextract v17.0.0 ('Beethoven') 64-bit",
                expected: MKVToolNixVersion(major: 17, minor: 0, patch: 0),
                expectedSupported: false
            ),
            VersionParseCase(
                input: "mkvextract v60.1.0-rc1 ('RC') 64-bit\nBuilt on macOS",
                expected: MKVToolNixVersion(major: 60, minor: 1, patch: 0),
                expectedSupported: true
            ),
            VersionParseCase(
                input: "v60.0",
                expected: MKVToolNixVersion(major: 60, minor: 0, patch: 0),
                expectedSupported: true
            ),
            VersionParseCase(
                input: "59.0.0",
                expected: MKVToolNixVersion(major: 59, minor: 0, patch: 0),
                expectedSupported: false
            ),
            VersionParseCase(input: "", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "   \n  ", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract 64-bit", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract v", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract v60", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract v-60.0", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract v1.2.3.4", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract v1..2", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract v1.a.2", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "error code 1.2", expected: nil, expectedSupported: nil),
            VersionParseCase(input: "mkvextract v9999999999999999999999.0", expected: nil, expectedSupported: nil)
        ]
    )
    func versionParsingAndSupportCheck(testCase: VersionParseCase) {
        let parsed = ToolDiscoveryService.parseVersion(from: testCase.input)
        #expect(parsed == testCase.expected)

        if let expected = testCase.expected, let supported = testCase.expectedSupported {
            #expect(ToolDiscoveryService.isVersionSupported(expected) == supported)
            let warning = ToolDiscoveryService.versionWarning(for: expected, toolsPresent: true)
            #expect((warning == nil) == supported)
        }
    }

    @Test("Discovery exposes parsedVersion, isVersionSupported, and warning metadata accurately")
    func discoveryVersionCompatibilityMetadata() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("reinviska-ver-\(UUID().uuidString)", isDirectory: true)
        let binDir = root.appendingPathComponent("bin", isDirectory: true)
        try createFakeTools(in: binDir)
        defer { try? fm.removeItem(at: root) }

        let config = ToolDiscoveryConfiguration(
            customDirectory: binDir,
            managedBinDirectory: root.appendingPathComponent("missing-managed"),
            homebrewBinDirectory: root.appendingPathComponent("missing-brew"),
            applicationsDirectory: root.appendingPathComponent("missing-apps"),
            macPortsBinDirectory: root.appendingPathComponent("missing-ports"),
            homebrewExecutableURL: root.appendingPathComponent("missing-brew-exe")
        )

        // 1. Outdated version (< v60.0.0)
        let oldService = ToolDiscoveryService { _ in "mkvextract v59.0 ('Old') 64-bit" }
        let oldResult = await oldService.discover(configuration: config)
        #expect(oldResult.isReady == true)
        #expect(oldResult.parsedVersion == MKVToolNixVersion(major: 59, minor: 0, patch: 0))
        #expect(oldResult.isVersionSupported == false)
        #expect(oldResult.versionWarning?.contains("60.0.0") == true)

        // 2. Threshold version (== v60.0.0)
        let minService = ToolDiscoveryService { _ in "mkvmerge v60.0 ('Clouds in My Coffee') 64-bit" }
        let minResult = await minService.discover(configuration: config)
        #expect(minResult.parsedVersion == ToolDiscoveryService.minimumRecommendedVersion)
        #expect(minResult.isVersionSupported == true)
        #expect(minResult.versionWarning == nil)

        // 3. Mismatched binaries (newer mkvmerge, outdated mkvextract -> flags the older one)
        let mismatchService = ToolDiscoveryService { url in
            if url.lastPathComponent == "mkvmerge" {
                return "mkvmerge v104.0 ('Chimera') 64-bit"
            }
            return "mkvextract v58.0.1 ('Legacy') 64-bit"
        }
        let mismatchResult = await mismatchService.discover(configuration: config)
        #expect(mismatchResult.parsedVersion == MKVToolNixVersion(major: 58, minor: 0, patch: 1))
        #expect(mismatchResult.isVersionSupported == false)
        #expect(mismatchResult.versionWarning != nil)

        // 4. Malformed --version output while tools exist -> unsupported with diagnostic warning
        let malformedService = ToolDiscoveryService { _ in "unexpected banner output" }
        let malformedResult = await malformedService.discover(configuration: config)
        #expect(malformedResult.isReady == true)
        #expect(malformedResult.parsedVersion == nil)
        #expect(malformedResult.isVersionSupported == false)
        #expect(malformedResult.versionWarning != nil)

        // 5. Missing binaries -> nil parsedVersion, no version warning
        let missingConfig = ToolDiscoveryConfiguration(
            customDirectory: nil,
            managedBinDirectory: root.appendingPathComponent("missing-managed"),
            homebrewBinDirectory: root.appendingPathComponent("missing-brew"),
            applicationsDirectory: root.appendingPathComponent("missing-apps"),
            macPortsBinDirectory: root.appendingPathComponent("missing-ports"),
            homebrewExecutableURL: root.appendingPathComponent("missing-brew-exe")
        )
        let missingResult = await minService.discover(configuration: missingConfig)
        #expect(missingResult.isReady == false)
        #expect(missingResult.parsedVersion == nil)
        #expect(missingResult.isVersionSupported == false)
        #expect(missingResult.versionWarning == nil)
    }
}
