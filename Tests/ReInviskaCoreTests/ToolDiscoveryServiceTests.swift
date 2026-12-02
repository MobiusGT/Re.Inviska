import Foundation
import ReInviskaCore
import Testing

@Suite("ToolDiscoveryService")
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
        for name in ["mkvmerge", "mkvextract"] {
            let file = directory.appendingPathComponent(name)
            try "#!/bin/sh\necho ok\n".write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
    }
}
