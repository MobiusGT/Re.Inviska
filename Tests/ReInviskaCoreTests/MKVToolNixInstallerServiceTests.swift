import Compression
import CryptoKit
import Foundation
import os
@testable import ReInviskaCore
import Testing

@Suite("MKVToolNixInstallerService", .timeLimit(.minutes(1)))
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

    // MARK: - Security & Reliability Regression Tests

    @Test("Rejects invalid or traversal <version> values in release XML")
    func rejectsMalformedAndTraversalVersions() async {
        let badVersions = [
            "../99.0",
            "99.0/../../etc",
            "99",
            "99.0-beta",
            "v99.0",
            "99.0.0.0.1",
            "99.0?evil=1"
        ]

        for bad in badVersions {
            #expect(!MKVToolNixInstallerService.isValidReleaseVersion(bad))
            let xml = "<mkvtoolnix-releases><latest-source><version>\(bad)</version></latest-source></mkvtoolnix-releases>"
            #expect(throws: MKVToolNixInstallerError.self) {
                _ = try MKVToolNixInstallerService.parseLatestVersion(fromXMLData: Data(xml.utf8))
            }
        }

        #expect(MKVToolNixInstallerService.isValidReleaseVersion("99.0"))
        #expect(MKVToolNixInstallerService.isValidReleaseVersion("104.0.0"))
        #expect(MKVToolNixInstallerService.isValidReleaseVersion("98.1.2.3"))

        let service = MKVToolNixInstallerService()
        await #expect(throws: MKVToolNixInstallerError.self) {
            _ = try await service.resolveDMGDownloadURL(for: "../../evil")
        }
    }

    @Test("Rejects off-host, non-HTTPS, custom-port, file://, and traversal hrefs in directory HTML")
    func rejectsUntrustedDMGHrefs() {
        let baseURL = URL(string: "https://mkvtoolnix.download/macos/releases/99.0/")!
        let maliciousHTML = """
        <a href="https://attacker.example/MKVToolNix-99.0-9-arm64.dmg">evil1</a>
        <a href="//attacker.example/MKVToolNix-99.0-8-arm64.dmg">evil2</a>
        <a href="http://mkvtoolnix.download/macos/releases/99.0/MKVToolNix-99.0-7-arm64.dmg">evil3</a>
        <a href="file:///tmp/MKVToolNix-99.0-6-arm64.dmg">evil4</a>
        <a href="https://mkvtoolnix.download:8443/macos/releases/99.0/MKVToolNix-99.0-5-arm64.dmg">evil5</a>
        <a href="../../evil/MKVToolNix-99.0-4-arm64.dmg">evil6</a>
        <a href="/macos/releases/1.0/MKVToolNix-99.0-3-arm64.dmg">evil7</a>
        <a href="MKVToolNix-99.0-1-arm64.dmg">legit</a>
        """

        let selected = MKVToolNixInstallerService.parseDMGDownloadURL(
            fromDirectoryHTML: maliciousHTML,
            version: "99.0",
            baseDirectoryURL: baseURL
        )
        #expect(selected?.absoluteString == "https://mkvtoolnix.download/macos/releases/99.0/MKVToolNix-99.0-1-arm64.dmg")

        let onlyMaliciousHTML = """
        <a href="https://attacker.example/MKVToolNix-99.0-9-arm64.dmg">evil</a>
        <a href="file:///tmp/MKVToolNix-99.0-8-arm64.dmg">file</a>
        """
        #expect(
            MKVToolNixInstallerService.parseDMGDownloadURL(
                fromDirectoryHTML: onlyMaliciousHTML,
                version: "99.0",
                baseDirectoryURL: baseURL
            ) == nil
        )
    }

    @Test("Blocks untrusted HTTP redirects in metadata fetch and DMG download")
    func blocksUntrustedHTTPRedirects() async {
        let token = UUID().uuidString
        let session = makeMockURLSession(token: token) { request in
            let url = request.url!
            if url.path == "/latest-release.xml.gz" {
                let redirectResponse = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": "https://attacker.example/latest-release.xml.gz"]
                )!
                return .redirect(
                    redirectResponse,
                    URLRequest(url: URL(string: "https://attacker.example/latest-release.xml.gz")!)
                )
            }
            if url.path == "/macos/releases/99.0/MKVToolNix-99.0-0-arm64.dmg" {
                let redirectResponse = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Location": "https://evil.example/payload.dmg"]
                )!
                return .redirect(
                    redirectResponse,
                    URLRequest(url: URL(string: "https://evil.example/payload.dmg")!)
                )
            }
            return .response(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { MockInstallerURLProtocol.unregister(token: token) }

        let service = MKVToolNixInstallerService(urlSession: session)

        do {
            _ = try await service.fetchLatestOfficialVersion()
            Issue.record("Expected metadata fetch redirect to attacker.example to be blocked")
        } catch let error as MKVToolNixInstallerError {
            #expect(error.localizedDescription.contains("Blocked redirect"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }

        let dmgURL = URL(string: "https://mkvtoolnix.download/macos/releases/99.0/MKVToolNix-99.0-0-arm64.dmg")!
        do {
            _ = try await service.downloadDMG(from: dmgURL) { _, _ in }
            Issue.record("Expected DMG download redirect to evil.example to be blocked")
        } catch let error as MKVToolNixInstallerError {
            #expect(error.localizedDescription.contains("Blocked redirect"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }

    @Test("Fetches official .sha256 with sha256sums.txt fallback and verifies pass vs mismatch")
    func officialChecksumFetchAndVerify() async throws {
        let dmgData = Data("SIMULATED-OFFICIAL-DMG-PAYLOAD-BYTES".utf8)
        let expectedHex = SHA256.hash(data: dmgData).map { String(format: "%02x", $0) }.joined()
        let wrongHex = String(repeating: "a", count: 64)

        let dmgURL = URL(string: "https://mkvtoolnix.download/macos/releases/99.0/MKVToolNix-99.0-2-arm64.dmg")!

        // 1. Direct <dmg>.sha256 (GNU format)
        let token1 = UUID().uuidString
        let session1 = makeMockURLSession(token: token1) { request in
            let url = request.url!
            if url.absoluteString == dmgURL.absoluteString + ".sha256" {
                let body = "\(expectedHex)  MKVToolNix-99.0-2-arm64.dmg\n"
                return .response(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            return .response(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { MockInstallerURLProtocol.unregister(token: token1) }

        let service1 = MKVToolNixInstallerService(urlSession: session1)
        let fetched1 = try await service1.fetchOfficialSHA256Checksum(for: dmgURL)
        #expect(fetched1 == expectedHex)

        // 2. Fallback to sha256sums.txt when <dmg>.sha256 returns 404
        let token2 = UUID().uuidString
        let session2 = makeMockURLSession(token: token2) { request in
            let url = request.url!
            if url.lastPathComponent == "sha256sums.txt" {
                let body = """
                \(wrongHex)  MKVToolNix-99.0-1-arm64.dmg
                \(expectedHex) *./MKVToolNix-99.0-2-arm64.dmg
                """
                return .response(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
            }
            return .response(HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { MockInstallerURLProtocol.unregister(token: token2) }

        let service2 = MKVToolNixInstallerService(urlSession: session2)
        let fetched2 = try await service2.fetchOfficialSHA256Checksum(for: dmgURL)
        #expect(fetched2 == expectedHex)

        // 3. BSD & bare-hash parsing checks
        let bsdText = "SHA256 (MKVToolNix-99.0-2-arm64.dmg) = \(expectedHex.uppercased())\n"
        #expect(
            MKVToolNixInstallerService.parseSHA256Checksum(
                from: bsdText,
                forFileName: "MKVToolNix-99.0-2-arm64.dmg",
                allowBareHash: false
            ) == expectedHex
        )
        #expect(
            MKVToolNixInstallerService.parseSHA256Checksum(
                from: "\(expectedHex)\n",
                forFileName: "MKVToolNix-99.0-2-arm64.dmg",
                allowBareHash: true
            ) == expectedHex
        )
        // Bare hash disallowed for sha256sums.txt
        #expect(
            MKVToolNixInstallerService.parseSHA256Checksum(
                from: "\(expectedHex)\n",
                forFileName: "MKVToolNix-99.0-2-arm64.dmg",
                allowBareHash: false
            ) == nil
        )

        // 4. File digest pass and mismatch failure
        let tempDMG = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-dmg-hash-\(UUID().uuidString).dmg")
        try dmgData.write(to: tempDMG)
        defer { try? FileManager.default.removeItem(at: tempDMG) }

        try MKVToolNixInstallerService.verifyDMGChecksum(at: tempDMG, expectedSHA256Hex: expectedHex)
        #expect(throws: MKVToolNixInstallerError.self) {
            try MKVToolNixInstallerService.verifyDMGChecksum(at: tempDMG, expectedSHA256Hex: wrongHex)
        }
    }

    @Test("Validates official Developer ID Team IDs for both v98+ (H4MM26UAYB) and <=v97 (YZ9DVS8D8C)")
    func validatesOfficialTeamIDsAndRejectsUntrustedSignatures() throws {
        let v98Output = """
        Executable=/Volumes/MKVToolNix/MKVToolNix-98.0.app/Contents/MacOS/mkvtoolnix-gui
        Authority=Developer ID Application: Moritz Bunkus (H4MM26UAYB)
        Authority=Developer ID Certification Authority
        Authority=Apple Root CA
        TeamIdentifier=H4MM26UAYB
        """
        #expect(try MKVToolNixInstallerService.evaluateCodeSignatureDetails(codesignDetailsOutput: v98Output, spctlAccepted: true) == "H4MM26UAYB")

        let v97Output = """
        Executable=/Volumes/MKVToolNix/MKVToolNix-97.0.app/Contents/MacOS/mkvtoolnix-gui
        Authority=Developer ID Application: Moritz Bunkus (YZ9DVS8D8C)
        Authority=Developer ID Certification Authority
        Authority=Apple Root CA
        TeamIdentifier=YZ9DVS8D8C
        """
        #expect(try MKVToolNixInstallerService.evaluateCodeSignatureDetails(codesignDetailsOutput: v97Output, spctlAccepted: false) == "YZ9DVS8D8C")

        let adHocOutput = """
        Signature=adhoc
        TeamIdentifier=not set
        """
        #expect(throws: MKVToolNixInstallerError.self) {
            _ = try MKVToolNixInstallerService.evaluateCodeSignatureDetails(codesignDetailsOutput: adHocOutput, spctlAccepted: false)
        }

        let rogueTeamOutput = """
        Authority=Developer ID Application: Attacker Corp (EVIL123456)
        TeamIdentifier=EVIL123456
        """
        #expect(throws: MKVToolNixInstallerError.self) {
            _ = try MKVToolNixInstallerService.evaluateCodeSignatureDetails(codesignDetailsOutput: rogueTeamOutput, spctlAccepted: true)
        }
    }

    @Test("Blocks escaping symlinks inside app bundle and safely replaces dangling destination symlink")
    func symlinkContainmentAndDanglingDestinationReplacement() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("reinviska-symlink-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Bundle with escaping symlink must be rejected
        let escapingBundle = try createMockAppBundle(
            at: tempRoot.appendingPathComponent("escaping.app"),
            marker: "bad",
            includeBinaries: true
        )
        let escapeLink = escapingBundle.appendingPathComponent("Contents/MacOS/escape")
        try fm.createSymbolicLink(atPath: escapeLink.path, withDestinationPath: "/etc/hosts")
        #expect(throws: MKVToolNixInstallerError.self) {
            try MKVToolNixInstallerService.validateBundleStructureAndSymlinks(in: escapingBundle)
        }

        // Bundle with internal relative framework symlink must succeed
        let validBundle = try createMockAppBundle(
            at: tempRoot.appendingPathComponent("valid.app"),
            marker: "good",
            includeBinaries: true
        )
        let versionADir = validBundle.appendingPathComponent("Contents/Frameworks/Test.framework/Versions/A", isDirectory: true)
        try fm.createDirectory(at: versionADir, withIntermediateDirectories: true)
        let currentLink = validBundle.appendingPathComponent("Contents/Frameworks/Test.framework/Versions/Current")
        try fm.createSymbolicLink(atPath: currentLink.path, withDestinationPath: "A")
        try MKVToolNixInstallerService.validateBundleStructureAndSymlinks(in: validBundle)

        // Dangling symlink at destinationAppURL must be replaced cleanly
        let targetApp = tempRoot.appendingPathComponent("Installed/MKVToolNix.app", isDirectory: true)
        try fm.createDirectory(at: targetApp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: targetApp.path, withDestinationPath: "/nonexistent/dangling/target")

        let service = MKVToolNixInstallerService(managedAppURL: targetApp)
        try service.installAppAtomically(from: validBundle, to: targetApp)
        #expect(try String(contentsOf: targetApp.appendingPathComponent("marker.txt"), encoding: .utf8) == "good")
    }

    @Test("StreamingDMGDownloader enforces size cap and handles pre-cancelled task without hanging")
    func downloaderSizeCapAndCancellation() async {
        let token = UUID().uuidString
        let oversizedData = Data(repeating: 0x41, count: 4096)
        let dmgURL = URL(string: "https://mkvtoolnix.download/macos/releases/99.0/MKVToolNix-99.0-0-arm64.dmg")!

        let session = makeMockURLSession(token: token) { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Length": "\(oversizedData.count)"]
            )!
            return .response(response, oversizedData)
        }
        defer { MockInstallerURLProtocol.unregister(token: token) }

        let service = MKVToolNixInstallerService(urlSession: session)

        // Rejects download exceeding maxDownloadBytes
        do {
            _ = try await service.downloadDMG(from: dmgURL, maxDownloadBytes: 512) { _, _ in }
            Issue.record("Expected oversized DMG download to fail")
        } catch let error as MKVToolNixInstallerError {
            #expect(error.localizedDescription.contains("maximum allowed size"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }

        // Pre-cancelled task resumes immediately with CancellationError (never leaks continuation)
        let cancelledTask = Task {
            try await Task.sleep(for: .milliseconds(20))
            return try await service.downloadDMG(from: dmgURL) { _, _ in }
        }
        cancelledTask.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await cancelledTask.value
        }
    }

    @Test("GzipDecompressor enforces size cap, detects checksum mismatch, and terminates on malformed streams")
    func gzipDecompressionBombAndMalformedStreams() throws {
        // 1. High-ratio repetitive payload ("decompression bomb") blocked by maxOutputBytes
        let bombPlaintext = Data(repeating: 0x41, count: 256 * 1024)
        let bombGzip = makeRFC1952Gzip(from: bombPlaintext, fileName: "bomb.xml")
        #expect(bombGzip.count < 4_096) // Compressed tiny, expands 64x+

        #expect(throws: GzipError.outputLimitExceeded(limit: 16 * 1024)) {
            _ = try GzipDecompressor.decompress(bombGzip, maxOutputBytes: 16 * 1024)
        }
        #expect(throws: GzipError.outputLimitExceeded(limit: 16 * 1024)) {
            _ = try GzipDecompressor.decompressIfNeeded(bombPlaintext, maxOutputBytes: 16 * 1024)
        }

        // 2. Truncated / malformed deflate stream terminates promptly without spinning
        var truncatedDeflate = Data([0x1F, 0x8B, 0x08, 0x00, 0, 0, 0, 0, 0, 0x13])
        truncatedDeflate.append(contentsOf: [0x01, 0xFF, 0x00]) // incomplete deflate block
        truncatedDeflate.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0]) // dummy trailer
        #expect(throws: GzipError.self) {
            _ = try GzipDecompressor.decompress(truncatedDeflate, maxOutputBytes: 64 * 1024)
        }

        // 3. Corrupted CRC32 trailer throws checksumMismatch
        var badCRC = makeRFC1952Gzip(from: Data("hello world".utf8), fileName: "test.txt")
        badCRC[badCRC.count - 8] ^= 0xFF
        #expect(throws: GzipError.checksumMismatch) {
            _ = try GzipDecompressor.decompress(badCRC)
        }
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

    private func makeMockURLSession(
        token: String,
        handler: @escaping @Sendable (URLRequest) -> MockInstallerURLProtocol.MockAction
    ) -> URLSession {
        MockInstallerURLProtocol.register(token: token, handler: handler)
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["X-ReInviska-Test-Token": token]
        config.protocolClasses = [MockInstallerURLProtocol.self]
        return URLSession(configuration: config)
    }

    /// Creates a valid RFC 1952 gzip payload wrapping Apple's raw DEFLATE (`COMPRESSION_ZLIB`) with real CRC32 & ISIZE.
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
        // 8-byte RFC 1952 trailer (CRC32 + ISIZE little-endian)
        let crc = GzipDecompressor.crc32(input).littleEndian
        let size = UInt32(truncatingIfNeeded: input.count).littleEndian
        withUnsafeBytes(of: crc) { gzip.append(contentsOf: $0) }
        withUnsafeBytes(of: size) { gzip.append(contentsOf: $0) }
        return gzip
    }
}

private final class MockInstallerURLProtocol: URLProtocol, @unchecked Sendable {
    enum MockAction: Sendable {
        case response(HTTPURLResponse, Data)
        case redirect(HTTPURLResponse, URLRequest)
    }

    private static let handlers = OSAllocatedUnfairLock(initialState: [String: @Sendable (URLRequest) -> MockAction]())

    static func register(token: String, handler: @escaping @Sendable (URLRequest) -> MockAction) {
        handlers.withLock { $0[token] = handler }
    }

    static func unregister(token: String) {
        handlers.withLock { _ = $0.removeValue(forKey: token) }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.value(forHTTPHeaderField: "X-ReInviska-Test-Token") != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let token = request.value(forHTTPHeaderField: "X-ReInviska-Test-Token"),
              let handler = Self.handlers.withLock({ $0[token] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        switch handler(request) {
        case .response(let response, let data):
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !data.isEmpty {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let response, let newRequest):
            client?.urlProtocol(self, wasRedirectedTo: newRequest, redirectResponse: response)
        }
    }

    override func stopLoading() {}
}
