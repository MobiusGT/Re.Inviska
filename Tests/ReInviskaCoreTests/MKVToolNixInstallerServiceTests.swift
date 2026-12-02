import Compression
import Foundation
import ReInviskaCore
import Testing

@Suite("MKVToolNixInstallerService")
struct MKVToolNixInstallerServiceTests {
    @Test("Parses plain release XML via XMLParser")
    func parsesPlainReleaseXML() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <mkvtoolnix-releases>
          <latest-source>
            <version>99.0</version>
          </latest-source>
        </mkvtoolnix-releases>
        """
        let version = try MKVToolNixInstallerService.parseLatestVersion(fromXMLData: Data(xml.utf8))
        #expect(version == "99.0")
    }

    @Test("Decompresses RFC 1952 gzip XML and parses <version>")
    func parsesGzipCompressedReleaseXML() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <mkvtoolnix-releases>
          <latest-source>
            <version>104.0.0</version>
          </latest-source>
        </mkvtoolnix-releases>
        """
        let gzipped = makeRFC1952Gzip(from: Data(xml.utf8), fileName: "latest-release.xml")
        #expect(GzipDecompressor.isGzipCompressed(gzipped))

        let version = try MKVToolNixInstallerService.parseLatestVersion(fromXMLData: gzipped)
        #expect(version == "104.0.0")
    }

    @Test("Decompresses real /usr/bin/gzip compressed XML stream")
    func parsesRealSystemGzipXML() async throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <mkvtoolnix-releases>
          <latest-source>
            <version>99.5</version>
          </latest-source>
        </mkvtoolnix-releases>
        """
        let tempXML = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-release-\(UUID().uuidString).xml")
        let tempGZ = URL(fileURLWithPath: tempXML.path + ".gz")
        try Data(xml.utf8).write(to: tempXML)
        defer {
            try? FileManager.default.removeItem(at: tempXML)
            try? FileManager.default.removeItem(at: tempGZ)
        }

        let res = try await ProcessRunner.runAndCapture(
            executableURL: URL(fileURLWithPath: "/usr/bin/gzip"),
            arguments: ["-c", tempXML.path]
        )
        #expect(res.exitCode == 0)
        #expect(GzipDecompressor.isGzipCompressed(res.stdout))

        let parsed = try MKVToolNixInstallerService.parseLatestVersion(fromXMLData: res.stdout)
        #expect(parsed == "99.5")
    }

    @Test("Selects highest-revision arm64 DMG from release directory HTML")
    func selectsHighestRevisionArm64DMG() {
        let html = """
        <html><body>
          <a href="MKVToolNix-99.0-0-arm64.dmg">MKVToolNix-99.0-0-arm64.dmg</a>
          <a href="MKVToolNix-99.0-2-arm64.dmg">MKVToolNix-99.0-2-arm64.dmg</a>
          <a href="MKVToolNix-99.0-2-arm64.dmg.sha256">sha256</a>
          <a href="MKVToolNix-99.0-1-arm64.dmg">MKVToolNix-99.0-1-arm64.dmg</a>
          <a href="MKVToolNix-99.0-3-x86_64.dmg">MKVToolNix-99.0-3-x86_64.dmg</a>
          <a href="MKVToolNix-99.0-5.dmg">MKVToolNix-99.0-5.dmg</a>
        </body></html>
        """
        let baseURL = URL(string: "https://mkvtoolnix.download/macos/releases/99.0/")!
        let selected = MKVToolNixInstallerService.parseDMGDownloadURL(
            fromDirectoryHTML: html,
            version: "99.0",
            baseDirectoryURL: baseURL
        )
        #expect(selected?.absoluteString == "https://mkvtoolnix.download/macos/releases/99.0/MKVToolNix-99.0-2-arm64.dmg")
    }

    @Test("Matches arm64 DMG without revision suffix and normalizes .0 patch")
    func matchesArm64WithoutRevision() {
        let html = """
        <a href="MKVToolNix-104.0-arm64.dmg">MKVToolNix-104.0-arm64.dmg</a>
        <a href="MKVToolNix-104.0-arm64.dmg.sha512">sha512</a>
        """
        let baseURL = URL(string: "https://mkvtoolnix.download/macos/releases/104.0/")!
        let selected = MKVToolNixInstallerService.parseDMGDownloadURL(
            fromDirectoryHTML: html,
            version: "104.0.0",
            baseDirectoryURL: baseURL
        )
        #expect(selected?.absoluteString == "https://mkvtoolnix.download/macos/releases/104.0/MKVToolNix-104.0-arm64.dmg")
    }

    @Test("Falls back to universal DMG only when no arm64 DMG exists")
    func universalFallbackAndRejectsIntelOnly() {
        let universalHTML = """
        <a href="MKVToolNix-89.0-0.dmg">MKVToolNix-89.0-0.dmg</a>
        <a href="MKVToolNix-89.0-1-universal.dmg">MKVToolNix-89.0-1-universal.dmg</a>
        <a href="MKVToolNix-89.0-2-x86_64.dmg">MKVToolNix-89.0-2-x86_64.dmg</a>
        """
        let baseURL = URL(string: "https://mkvtoolnix.download/macos/releases/89.0/")!
        let selected = MKVToolNixInstallerService.parseDMGDownloadURL(
            fromDirectoryHTML: universalHTML,
            version: "89.0",
            baseDirectoryURL: baseURL
        )
        #expect(selected?.absoluteString == "https://mkvtoolnix.download/macos/releases/89.0/MKVToolNix-89.0-1-universal.dmg")

        let intelOnlyHTML = """
        <a href="MKVToolNix-89.0-0-x86_64.dmg">MKVToolNix-89.0-0-x86_64.dmg</a>
        <a href="MKVToolNix-89.0-1-intel.dmg">MKVToolNix-89.0-1-intel.dmg</a>
        """
        let none = MKVToolNixInstallerService.parseDMGDownloadURL(
            fromDirectoryHTML: intelOnlyHTML,
            version: "89.0",
            baseDirectoryURL: baseURL
        )
        #expect(none == nil)
    }

    @Test("Parses hdiutil attach -plist mount point")
    func parsesHDIUtilPlist() throws {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>system-entities</key>
          <array>
            <dict>
              <key>content-hint</key>
              <string>GUID_partition_scheme</string>
              <key>dev-entry</key>
              <string>/dev/disk9</string>
            </dict>
            <dict>
              <key>content-hint</key>
              <string>Apple_HFS</string>
              <key>dev-entry</key>
              <string>/dev/disk9s1</string>
              <key>mount-point</key>
              <string>/Volumes/MKVToolNix-99.0</string>
            </dict>
          </array>
        </dict>
        </plist>
        """
        let mountURL = try MKVToolNixInstallerService.parseHDIUtilMountPoint(fromPlistData: Data(plist.utf8))
        #expect(mountURL.path == "/Volumes/MKVToolNix-99.0")
    }

    @Test("SemanticVersion comparison and CLI version extraction")
    func semanticVersionBehavior() {
        #expect(SemanticVersion("99.0") == SemanticVersion("99.0.0"))
        #expect(SemanticVersion("99.1")! > SemanticVersion("99.0")!)
        #expect(SemanticVersion("100.0")! > SemanticVersion("99.9")!)
        #expect(SemanticVersion.extractFirst(from: "mkvmerge v99.0 ('Buka') 64-bit")?.rawString == "99.0")
        #expect(SemanticVersion.extractFirst(from: "mkvextract v104.0.1 ('Test') 64-bit")?.rawString == "104.0.1")
    }

    @Test("Atomic app replacement swaps valid bundle and preserves existing on invalid bundle")
    func atomicAppInstall() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("reinviska-atomic-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let v1Bundle = try createMockAppBundle(at: tempRoot.appendingPathComponent("v1.app"), marker: "v1", includeBinaries: true)
        let v2Bundle = try createMockAppBundle(at: tempRoot.appendingPathComponent("v2.app"), marker: "v2", includeBinaries: true)
        let brokenBundle = try createMockAppBundle(at: tempRoot.appendingPathComponent("broken.app"), marker: "broken", includeBinaries: false)

        let targetApp = tempRoot.appendingPathComponent("Installed/MKVToolNix.app", isDirectory: true)
        let service = MKVToolNixInstallerService(managedAppURL: targetApp)

        try service.installAppAtomically(from: v1Bundle, to: targetApp)
        #expect(try String(contentsOf: targetApp.appendingPathComponent("marker.txt"), encoding: .utf8) == "v1")

        // Installing a broken bundle must fail and leave v1 completely intact!
        #expect(throws: MKVToolNixInstallerError.self) {
            try service.installAppAtomically(from: brokenBundle, to: targetApp)
        }
        #expect(try String(contentsOf: targetApp.appendingPathComponent("marker.txt"), encoding: .utf8) == "v1")

        // Installing v2 atomically replaces v1!
        try service.installAppAtomically(from: v2Bundle, to: targetApp)
        #expect(try String(contentsOf: targetApp.appendingPathComponent("marker.txt"), encoding: .utf8) == "v2")
    }

    // MARK: - Helpers

    private func createMockAppBundle(at url: URL, marker: String, includeBinaries: Bool) throws -> URL {
        let fm = FileManager.default
        let macOSDir = url.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try marker.write(to: url.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)

        if includeBinaries {
            for tool in ["mkvmerge", "mkvextract"] {
                let bin = macOSDir.appendingPathComponent(tool)
                try "#!/bin/sh\necho \(tool) v99.0\n".write(to: bin, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
            }
        }
        return url
    }

    /// Creates a valid RFC 1952 gzip payload wrapping Apple's raw DEFLATE (`COMPRESSION_ZLIB`).
    private func makeRFC1952Gzip(from input: Data, fileName: String) -> Data {
        let compressed: Data = input.withUnsafeBytes { rawBuf in
            let dstCapacity = max(input.count * 2 + 128, 512)
            let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: dstCapacity)
            defer { dst.deallocate() }
            let written = compression_encode_buffer(
                dst,
                dstCapacity,
                rawBuf.bindMemory(to: UInt8.self).baseAddress!,
                input.count,
                nil,
                COMPRESSION_ZLIB
            )
            #expect(written > 0)
            return Data(bytes: dst, count: written)
        }

        var gzip = Data()
        // Header: ID1, ID2, CM=8 (DEFLATE), FLG=0x08 (FNAME), MTIME(4), XFL, OS
        gzip.append(contentsOf: [0x1F, 0x8B, 0x08, 0x08, 0, 0, 0, 0, 0, 0x13])
        gzip.append(contentsOf: fileName.utf8)
        gzip.append(0x00) // NUL-terminated FNAME
        gzip.append(compressed)
        // 8-byte trailer (CRC32 + ISIZE little-endian)
        let size = UInt32(truncatingIfNeeded: input.count).littleEndian
        gzip.append(contentsOf: [0, 0, 0, 0])
        withUnsafeBytes(of: size) { gzip.append(contentsOf: $0) }
        return gzip
    }
}
