import Foundation
import os
@testable import ReInviskaCore
import Testing

// MARK: - Shared Offline Fixtures (also used by AppViewModelTests)

/// Offline `AppUpdateTransport`: returns a canned response and records every request it receives.
/// Ignores `maxBytes` on purpose so tests can prove the service enforces the cap itself.
final class AppUpdateStubTransport: AppUpdateTransport {
    let statusCode: Int
    let body: Data
    let responseURL: URL
    private let recordedRequests = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])

    init(
        statusCode: Int = 200,
        body: Data = AppUpdateFixtures.releaseJSON(tag: "v1.2.0"),
        responseURL: URL = AppUpdateService.latestReleaseAPIURL
    ) {
        self.statusCode = statusCode
        self.body = body
        self.responseURL = responseURL
    }

    var requests: [URLRequest] { recordedRequests.withLock { $0 } }
    var requestCount: Int { recordedRequests.withLock { $0.count } }

    func send(_ request: URLRequest, maxBytes: Int) async throws -> (data: Data, response: HTTPURLResponse) {
        recordedRequests.withLock { $0.append(request) }
        let response = try #require(HTTPURLResponse(
            url: responseURL,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json; charset=utf-8"]
        ))
        return (body, response)
    }
}

enum AppUpdateFixtures {
    static let validReleasePage = "https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0"

    static func releaseJSON(tag: String, htmlURL: String = validReleasePage) -> Data {
        let object: [String: Any] = [
            "tag_name": tag,
            "html_url": htmlURL,
            "name": "Re:Inviska \(tag)",
            "draft": false,
            "prerelease": false
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    /// Valid release JSON right-padded with spaces to exactly `size` bytes.
    static func paddedReleaseJSON(size: Int) -> Data {
        var data = releaseJSON(tag: "v1.2.0")
        data.append(contentsOf: [UInt8](repeating: 0x20, count: max(0, size - data.count)))
        return data
    }
}

/// Synchronous in-memory byte source, so cap tests stream 512 KB without network or `AsyncStream` overhead.
struct RepeatedByteSequence: AsyncSequence {
    typealias Element = UInt8
    let count: Int

    struct AsyncIterator: AsyncIteratorProtocol {
        var remaining: Int
        mutating func next() async -> UInt8? {
            guard remaining > 0 else { return nil }
            remaining -= 1
            return 0x7B
        }
    }

    func makeAsyncIterator() -> AsyncIterator { AsyncIterator(remaining: count) }
}

// MARK: - AppUpdateService

@Suite("AppUpdateService", .timeLimit(.minutes(1)))
struct AppUpdateServiceTests {
    // MARK: JSON parsing

    struct TagCase: Sendable, CustomTestStringConvertible {
        let tag: String
        let components: [Int]
        let versionString: String
        var testDescription: String { "tag_name \"\(tag)\"" }
    }

    @Test("Parses tag_name with an optional leading v", arguments: [
        TagCase(tag: "v1.2.0", components: [1, 2, 0], versionString: "1.2.0"),
        TagCase(tag: "1.2.0", components: [1, 2, 0], versionString: "1.2.0"),
        TagCase(tag: "V2.10", components: [2, 10], versionString: "2.10"),
        TagCase(tag: " v1.1.0\n", components: [1, 1, 0], versionString: "1.1.0")
    ])
    func parsesTagName(_ testCase: TagCase) throws {
        let release = try AppUpdateService.parseRelease(from: AppUpdateFixtures.releaseJSON(tag: testCase.tag))
        #expect(release.version.components == testCase.components)
        #expect(release.versionString == testCase.versionString)
        #expect(release.releaseURL.absoluteString == AppUpdateFixtures.validReleasePage)
    }

    @Test("Rejects tag_name values that are not plain version numbers", arguments: [
        "latest", "", "v", "1.2.0-beta.1", "1..2", "v1.2.x", "-1.0", String(repeating: "1.", count: 40) + "1"
    ])
    func rejectsInvalidTagNames(_ tag: String) {
        let error = #expect(throws: AppUpdateError.self) {
            try AppUpdateService.parseRelease(from: AppUpdateFixtures.releaseJSON(tag: tag))
        }
        guard case .invalidTagName = error else {
            Issue.record("Expected .invalidTagName, got \(String(describing: error))")
            return
        }
    }

    @Test("Rejects malformed release payloads", arguments: [
        Data("not json".utf8),
        Data("[]".utf8),
        Data(#"{"tag_name":"v1.2.0"}"#.utf8),
        Data(#"{"html_url":"https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0"}"#.utf8),
        Data(#"{"tag_name":12,"html_url":"https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0"}"#.utf8)
    ])
    func rejectsMalformedPayloads(_ payload: Data) {
        let error = #expect(throws: AppUpdateError.self) {
            try AppUpdateService.parseRelease(from: payload)
        }
        guard case .invalidResponse = error else {
            Issue.record("Expected .invalidResponse, got \(String(describing: error))")
            return
        }
    }

    // MARK: SemanticVersion comparison

    struct ComparisonCase: Sendable, CustomTestStringConvertible {
        let current: String
        let latestTag: String
        let expectsUpdate: Bool
        var testDescription: String { "\(current) vs \(latestTag) → update \(expectsUpdate)" }
    }

    @Test("Offers an update only when the latest tag is strictly newer", arguments: [
        ComparisonCase(current: "1.0.0", latestTag: "v1.1.0", expectsUpdate: true),
        ComparisonCase(current: "1.1.0", latestTag: "v1.1.0", expectsUpdate: false),
        ComparisonCase(current: "1.1", latestTag: "v1.1.0", expectsUpdate: false),
        ComparisonCase(current: "1.2.0", latestTag: "v1.1.9", expectsUpdate: false),
        ComparisonCase(current: "1.9.0", latestTag: "v1.10.0", expectsUpdate: true),
        ComparisonCase(current: "v1.0.0", latestTag: "1.0.1", expectsUpdate: true),
        ComparisonCase(current: "0.0.0", latestTag: "v1.0.0", expectsUpdate: true)
    ])
    func comparesVersions(_ testCase: ComparisonCase) async throws {
        let transport = AppUpdateStubTransport(body: AppUpdateFixtures.releaseJSON(tag: testCase.latestTag))
        let service = AppUpdateService(currentVersion: testCase.current, transport: transport)

        let result = try await service.checkForUpdate()

        switch result {
        case .updateAvailable(let release):
            #expect(testCase.expectsUpdate)
            #expect(release.tagName == testCase.latestTag)
        case .upToDate(let latest):
            #expect(!testCase.expectsUpdate)
            #expect(latest.tagName == testCase.latestTag)
        }
    }

    @Test("Rejects an unparsable running version", arguments: ["dev", "", "1.2.0-beta"])
    func rejectsInvalidCurrentVersion(_ current: String) throws {
        let latest = try AppUpdateService.parseRelease(from: AppUpdateFixtures.releaseJSON(tag: "v1.2.0"))
        #expect(throws: AppUpdateError.invalidCurrentVersion(current)) {
            try AppUpdateService.evaluate(latest: latest, currentVersion: current)
        }
    }

    // MARK: 512 KB cap

    @Test("Caps release payloads at 512 KB before JSON decoding", arguments: [
        (AppUpdateService.maxResponseBytes - 1, true),
        (AppUpdateService.maxResponseBytes, true),
        (AppUpdateService.maxResponseBytes + 1, false),
        (AppUpdateService.maxResponseBytes * 4, false)
    ])
    func capsPayloadSize(size: Int, isAccepted: Bool) async throws {
        let transport = AppUpdateStubTransport(body: AppUpdateFixtures.paddedReleaseJSON(size: size))
        let service = AppUpdateService(currentVersion: "1.1.0", transport: transport)

        if isAccepted {
            let release = try await service.fetchLatestRelease()
            #expect(release.versionString == "1.2.0")
        } else {
            await #expect(throws: AppUpdateError.responseTooLarge(limit: AppUpdateService.maxResponseBytes)) {
                try await service.fetchLatestRelease()
            }
        }
    }

    @Test("Bounded streaming read stops as soon as the limit is exceeded", arguments: [
        (0, true),
        (AppUpdateService.maxResponseBytes, true),
        (AppUpdateService.maxResponseBytes + 1, false),
        (AppUpdateService.maxResponseBytes * 3, false)
    ])
    func boundedStreamingRead(byteCount: Int, isAccepted: Bool) async throws {
        let bytes = RepeatedByteSequence(count: byteCount)
        if isAccepted {
            let data = try await AppUpdateService.readBounded(bytes, maxBytes: AppUpdateService.maxResponseBytes)
            #expect(data.count == byteCount)
        } else {
            await #expect(throws: AppUpdateError.responseTooLarge(limit: AppUpdateService.maxResponseBytes)) {
                try await AppUpdateService.readBounded(bytes, maxBytes: AppUpdateService.maxResponseBytes)
            }
        }
    }

    // MARK: Request shape

    @Test("Sends one pinned GET with GitHub Accept and ReInviska User-Agent headers")
    func requestHeaders() async throws {
        let transport = AppUpdateStubTransport()
        let service = AppUpdateService(currentVersion: "1.1.0", transport: transport)

        _ = try await service.fetchLatestRelease()

        let request = try #require(transport.requests.first)
        #expect(transport.requestCount == 1)
        #expect(request.url == URL(string: "https://api.github.com/repos/MobiusGT/Re.Inviska/releases/latest"))
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "ReInviska/1.1.0")
    }

    @Test("User-Agent keeps only version-safe characters", arguments: [
        ("1.1.0\r\nX-Injected: 1", "ReInviska/1.1.0X-Injected1"),
        ("", "ReInviska/0.0.0"),
        ("2.0.0+build.7", "ReInviska/2.0.0+build.7")
    ])
    func userAgentSanitization(version: String, expected: String) {
        #expect(AppUpdateService(currentVersion: version, transport: AppUpdateStubTransport()).userAgent == expected)
    }

    @Test("Non-200 responses fail with their HTTP status", arguments: [301, 403, 404, 500])
    func rejectsNonSuccessStatus(_ status: Int) async {
        let service = AppUpdateService(currentVersion: "1.1.0", transport: AppUpdateStubTransport(statusCode: status))
        await #expect(throws: AppUpdateError.httpStatus(status)) {
            try await service.fetchLatestRelease()
        }
    }

    // MARK: api.github.com host & redirect pinning

    @Test("API URL pinning", arguments: [
        ("https://api.github.com/repos/MobiusGT/Re.Inviska/releases/latest", true),
        ("https://API.GitHub.com/repositories/123/releases/latest", true),
        ("http://api.github.com/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://api.github.com:8443/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://api.github.com:443/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://api.github.com:999999999999999999999999/releases/latest", false),
        ("https://api.github.com:/releases/latest", false),
        ("https://user:pass@api.github.com/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://api.github.com.evil.example/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://evil.example/api.github.com/releases/latest", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/latest", false),
        ("ftp://api.github.com/releases/latest", false)
    ])
    func apiURLPinning(rawURL: String, isAllowed: Bool) throws {
        let url = try #require(URL(string: rawURL))
        #expect(AppUpdateService.isAllowedAPIURL(url) == isAllowed)
    }

    @Test("Redirect delegate follows only api.github.com HTTPS redirects", arguments: [
        ("https://api.github.com/repositories/123456/releases/latest", true),
        ("https://evil.example/releases/latest", false),
        ("http://api.github.com/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://api.github.com:8080/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://attacker@api.github.com/repos/MobiusGT/Re.Inviska/releases/latest", false),
        ("https://objects.githubusercontent.com/releases/latest", false)
    ])
    func redirectPinning(rawTarget: String, isFollowed: Bool) throws {
        let target = try #require(URL(string: rawTarget))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        // Never resumed: no network traffic.
        let task = session.dataTask(with: AppUpdateService.latestReleaseAPIURL)
        let redirect = try #require(HTTPURLResponse(
            url: AppUpdateService.latestReleaseAPIURL,
            statusCode: 302,
            httpVersion: "HTTP/1.1",
            headerFields: ["Location": rawTarget]
        ))
        let delegate = AppUpdateRedirectDelegate()
        let forwarded = OSAllocatedUnfairLock<URLRequest??>(initialState: nil)

        delegate.urlSession(session, task: task, willPerformHTTPRedirection: redirect, newRequest: URLRequest(url: target)) { request in
            forwarded.withLock { $0 = .some(request) }
        }

        let decision = try #require(forwarded.withLock { $0 }, "completionHandler must be called synchronously")
        #expect((decision?.url == target) == isFollowed)
        #expect((decision == nil) == !isFollowed)
        #expect(delegate.blockedRedirectURL == (isFollowed ? nil : target))
    }

    @Test("Rejects a response whose final URL left api.github.com", arguments: [
        "https://evil.example/repos/MobiusGT/Re.Inviska/releases/latest",
        "http://api.github.com/repos/MobiusGT/Re.Inviska/releases/latest"
    ])
    func rejectsOffHostFinalURL(_ rawURL: String) async throws {
        let finalURL = try #require(URL(string: rawURL))
        let service = AppUpdateService(
            currentVersion: "1.1.0",
            transport: AppUpdateStubTransport(responseURL: finalURL)
        )
        await #expect(throws: AppUpdateError.untrustedURL(finalURL.absoluteString)) {
            try await service.fetchLatestRelease()
        }
    }

    // MARK: html_url validation

    @Test("html_url must be an HTTPS github.com Re:Inviska release page", arguments: [
        ("https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0", true),
        ("https://github.com/MobiusGT/Re.Inviska/releases/tag/1.2.0", true),
        ("http://github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://www.github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://github.com.evil.example/MobiusGT/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://github.com:443/MobiusGT/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://github.com:999999999999999999999999/MobiusGT/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://github.com:/MobiusGT/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/tag/v1..2", false),
        ("https://user@github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/../../Evil/Repo/releases/tag/v9", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/%2e%2e/%2e%2e/Evil", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/tag%2F..%2Fx", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/./tag/v1.2.0", false),
        ("https://github.com/Evil/Re.Inviska/releases/tag/v1.2.0", false),
        ("https://github.com/mobiusgt/re.inviska/releases/tag/v1.2.0", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0?redirect=evil", false),
        ("https://github.com/MobiusGT/Re.Inviska/releases/tag/v1.2.0#x", false),
        ("javascript:alert(1)", false)
    ])
    func releasePageValidation(rawURL: String, isAllowed: Bool) throws {
        let url = try #require(URL(string: rawURL))
        #expect(AppUpdateService.isAllowedReleasePageURL(url) == isAllowed)

        let parse = { try AppUpdateService.parseRelease(from: AppUpdateFixtures.releaseJSON(tag: "v1.2.0", htmlURL: rawURL)) }
        if isAllowed {
            #expect(try parse().releaseURL == url)
        } else {
            let error = #expect(throws: AppUpdateError.self) { try parse() }
            guard case .untrustedReleaseURL = error else {
                Issue.record("Expected .untrustedReleaseURL, got \(String(describing: error))")
                return
            }
        }
    }
}
