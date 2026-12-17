import Foundation
import os

// MARK: - Models

/// The newest published Re:Inviska GitHub Release, with a validated `releaseURL`.
public struct AppRelease: Equatable, Sendable {
    /// Parsed `tag_name` (leading `v` stripped).
    public let version: SemanticVersion
    /// Raw `tag_name` exactly as GitHub returned it (e.g. `v1.2.0`).
    public let tagName: String
    /// `html_url`, already checked by `AppUpdateService.isAllowedReleasePageURL(_:)`.
    public let releaseURL: URL

    public init(version: SemanticVersion, tagName: String, releaseURL: URL) {
        self.version = version
        self.tagName = tagName
        self.releaseURL = releaseURL
    }

    /// Display version without the leading `v` (e.g. `1.2.0`).
    public var versionString: String { version.description }
}

/// Result of comparing the latest release against the running app's version.
public enum AppUpdateCheckResult: Equatable, Sendable {
    case updateAvailable(AppRelease)
    case upToDate(latest: AppRelease)
}

/// Update-check state surfaced by `AppViewModel.appUpdateStatus`.
public enum AppUpdateCheckStatus: Equatable, Sendable {
    case idle
    case checking
    case upToDate(latestVersion: String)
    case updateAvailable(AppRelease)
    case failed(String)
}

public enum AppUpdateError: LocalizedError, Equatable, Sendable {
    case untrustedURL(String)
    case redirectBlocked(String)
    case network(String)
    case invalidResponse(String)
    case httpStatus(Int)
    case responseTooLarge(limit: Int)
    case invalidTagName(String)
    case untrustedReleaseURL(String)
    case invalidCurrentVersion(String)

    public var errorDescription: String? {
        switch self {
        case .untrustedURL(let url):
            "Blocked untrusted update URL: \(url)"
        case .redirectBlocked(let url):
            "Blocked redirect to untrusted URL: \(url)"
        case .network(let message):
            "Could not contact GitHub to check for updates: \(message)"
        case .invalidResponse(let message):
            "GitHub returned an unreadable release response: \(message)"
        case .httpStatus(let code):
            "GitHub returned HTTP \(code) while checking for updates."
        case .responseTooLarge(let limit):
            "GitHub release response exceeds the \(limit / 1024) KB limit."
        case .invalidTagName(let tag):
            "Latest release tag \"\(tag)\" is not a version number."
        case .untrustedReleaseURL(let url):
            "Latest release page URL is not a Re:Inviska release on github.com: \(url)"
        case .invalidCurrentVersion(let version):
            "Running app version \"\(version)\" is not a version number."
        }
    }
}

// MARK: - Transport Seam

/// Performs one HTTP request and returns its body, reading at most `maxBytes` bytes.
/// Tests inject a stub; production uses `URLSessionAppUpdateTransport`.
public protocol AppUpdateTransport: Sendable {
    func send(_ request: URLRequest, maxBytes: Int) async throws -> (data: Data, response: HTTPURLResponse)
}

/// Ephemeral `URLSession` transport: pins redirects to `api.github.com` via `AppUpdateRedirectDelegate`,
/// rejects an oversized `Content-Length` up front, and stops streaming once `maxBytes` is exceeded.
public struct URLSessionAppUpdateTransport: AppUpdateTransport {
    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        return URLSession(configuration: configuration)
    }()

    private let session: URLSession

    public init(session: URLSession? = nil) {
        self.session = session ?? Self.defaultSession
    }

    public func send(_ request: URLRequest, maxBytes: Int) async throws -> (data: Data, response: HTTPURLResponse) {
        let redirectDelegate = AppUpdateRedirectDelegate()

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: redirectDelegate)
        } catch {
            if let blocked = redirectDelegate.blockedRedirectURL {
                throw AppUpdateError.redirectBlocked(blocked.absoluteString)
            }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                throw CancellationError()
            }
            throw AppUpdateError.network(error.localizedDescription)
        }

        if let blocked = redirectDelegate.blockedRedirectURL {
            throw AppUpdateError.redirectBlocked(blocked.absoluteString)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidResponse("Expected an HTTP response.")
        }

        if http.expectedContentLength > Int64(maxBytes) {
            throw AppUpdateError.responseTooLarge(limit: maxBytes)
        }

        do {
            let data = try await AppUpdateService.readBounded(
                bytes,
                maxBytes: maxBytes,
                expectedLength: http.expectedContentLength
            )
            return (data, http)
        } catch let error as AppUpdateError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AppUpdateError.network(error.localizedDescription)
        }
    }
}

// MARK: - Service

/// Checks `https://api.github.com/repos/MobiusGT/Re.Inviska/releases/latest` for a newer Re:Inviska release.
///
/// Security invariants (mirroring `MKVToolNixInstallerService`):
/// - request, redirect, and final URLs must be HTTPS on `api.github.com`, default port, no userinfo;
/// - response bodies are capped at `maxResponseBytes` (512 KB) before JSON decoding;
/// - `html_url` must be HTTPS on `github.com`, default port, no userinfo/query/fragment/`..`,
///   under `/MobiusGT/Re.Inviska/releases/`.
public struct AppUpdateService: Sendable {
    public static let apiHost = "api.github.com"
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/MobiusGT/Re.Inviska/releases/latest")!
    public static let releasePageHost = "github.com"
    public static let releasePagePathPrefix = "/MobiusGT/Re.Inviska/releases/"
    public static let maxResponseBytes = 512 * 1024
    public static let maxTagNameLength = 64
    public static let acceptHeaderValue = "application/vnd.github+json"
    /// Used when the running binary has no usable `CFBundleShortVersionString` (`swift run`, tests).
    public static let developmentVersionFallback = "0.0.0"

    /// Running app's `CFBundleShortVersionString`, or `developmentVersionFallback` when absent or unparsable.
    public static var runningAppVersion: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        if let raw, SemanticVersion(raw) != nil {
            return raw
        }
        return developmentVersionFallback
    }

    /// Version compared against the latest release (and sent in `User-Agent`).
    public let currentVersion: String
    private let transport: any AppUpdateTransport

    public init(
        currentVersion: String = AppUpdateService.runningAppVersion,
        transport: any AppUpdateTransport = URLSessionAppUpdateTransport()
    ) {
        self.currentVersion = currentVersion
        self.transport = transport
    }

    /// `ReInviska/<version>`, restricted to `[A-Za-z0-9.+-]` so an injected version cannot add header lines.
    public var userAgent: String {
        let safe = String(String.UnicodeScalarView(currentVersion.unicodeScalars.filter { scalar in
            switch scalar {
            case "a"..."z", "A"..."Z", "0"..."9", ".", "+", "-": true
            default: false
            }
        }))
        return "ReInviska/\(safe.isEmpty ? Self.developmentVersionFallback : safe)"
    }

    /// The GET request sent to the GitHub Releases API.
    public func makeRequest() -> URLRequest {
        var request = URLRequest(url: Self.latestReleaseAPIURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        request.setValue(Self.acceptHeaderValue, forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Fetches and validates the latest release.
    public func fetchLatestRelease() async throws -> AppRelease {
        let request = makeRequest()
        guard let requestURL = request.url, Self.isAllowedAPIURL(requestURL) else {
            throw AppUpdateError.untrustedURL(request.url?.absoluteString ?? "")
        }

        let (data, response) = try await transport.send(request, maxBytes: Self.maxResponseBytes)
        try Task.checkCancellation()

        if let finalURL = response.url, !Self.isAllowedAPIURL(finalURL) {
            throw AppUpdateError.untrustedURL(finalURL.absoluteString)
        }
        guard response.statusCode == 200 else {
            throw AppUpdateError.httpStatus(response.statusCode)
        }
        return try Self.parseRelease(from: data)
    }

    /// Fetches the latest release and compares it with `currentVersion`.
    public func checkForUpdate() async throws -> AppUpdateCheckResult {
        let latest = try await fetchLatestRelease()
        return try Self.evaluate(latest: latest, currentVersion: currentVersion)
    }

    // MARK: Pure Validators & Parsers (Unit-Tested)

    /// `.updateAvailable` only when `latest.version` is strictly newer than `currentVersion`.
    public static func evaluate(latest: AppRelease, currentVersion: String) throws -> AppUpdateCheckResult {
        guard let current = SemanticVersion(currentVersion) else {
            throw AppUpdateError.invalidCurrentVersion(currentVersion)
        }
        return latest.version > current ? .updateAvailable(latest) : .upToDate(latest: latest)
    }

    /// Decodes a GitHub release payload (at most `maxResponseBytes`), parses `tag_name`,
    /// and validates `html_url`.
    public static func parseRelease(from data: Data) throws -> AppRelease {
        guard data.count <= maxResponseBytes else {
            throw AppUpdateError.responseTooLarge(limit: maxResponseBytes)
        }

        struct Payload: Decodable {
            let tagName: String
            let htmlURL: String

            enum CodingKeys: String, CodingKey {
                case tagName = "tag_name"
                case htmlURL = "html_url"
            }
        }

        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw AppUpdateError.invalidResponse("Missing or malformed tag_name / html_url.")
        }

        let tag = payload.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard tag.count <= maxTagNameLength, let version = SemanticVersion(tag) else {
            throw AppUpdateError.invalidTagName(String(payload.tagName.prefix(maxTagNameLength)))
        }

        guard let releaseURL = URL(string: payload.htmlURL), isAllowedReleasePageURL(releaseURL) else {
            throw AppUpdateError.untrustedReleaseURL(String(payload.htmlURL.prefix(256)))
        }

        return AppRelease(version: version, tagName: tag, releaseURL: releaseURL)
    }

    // URL.port is also nil for an empty or overflowing port. Check the serialized
    // authority as well so those forms cannot pass as an omitted port.
    private static func hasPinnedOrigin(_ url: URL, host: String) -> Bool {
        url.scheme?.lowercased() == "https"
            && url.host?.lowercased() == host
            && url.port == nil
            && url.user == nil
            && url.password == nil
            && url.absoluteString.lowercased().hasPrefix("https://\(host)/")
    }

    /// HTTPS on exactly `api.github.com`, default port, no userinfo.
    public static func isAllowedAPIURL(_ url: URL) -> Bool {
        hasPinnedOrigin(url, host: apiHost)
    }

    /// HTTPS on exactly `github.com`, default port, no userinfo, query, fragment, or dot segments
    /// (decoded or percent-encoded), with a case-sensitive `/MobiusGT/Re.Inviska/releases/` path prefix.
    public static func isAllowedReleasePageURL(_ url: URL) -> Bool {
        guard hasPinnedOrigin(url, host: releasePageHost),
              url.query == nil,
              url.fragment == nil,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }

        let encodedPath = components.percentEncodedPath.lowercased()
        if encodedPath.contains("..") || encodedPath.contains("%2e") || encodedPath.contains("%2f") {
            return false
        }

        let path = url.path(percentEncoded: false)
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        if segments.contains(where: { $0 == "." || $0 == ".." }) {
            return false
        }

        return path.hasPrefix(releasePagePathPrefix) && path.count > releasePagePathPrefix.count
    }

    /// Accumulates `bytes` into `Data`, throwing `responseTooLarge` as soon as more than `maxBytes` arrive.
    public static func readBounded<Bytes: AsyncSequence>(
        _ bytes: Bytes,
        maxBytes: Int,
        expectedLength: Int64 = -1
    ) async throws -> Data where Bytes.Element == UInt8 {
        var data = Data()
        if expectedLength > 0 {
            data.reserveCapacity(Int(min(expectedLength, Int64(maxBytes))))
        }
        for try await byte in bytes {
            guard data.count < maxBytes else {
                throw AppUpdateError.responseTooLarge(limit: maxBytes)
            }
            data.append(byte)
        }
        return data
    }
}

// MARK: - HTTPS Host & Redirect Pinning Delegate

/// Refuses any redirect whose target is not `AppUpdateService.isAllowedAPIURL` (cross-host, HTTP,
/// non-default port, userinfo) and records the blocked URL so the transport can report it.
final class AppUpdateRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private let blockedURLState = OSAllocatedUnfairLock<URL?>(initialState: nil)

    var blockedRedirectURL: URL? {
        blockedURLState.withLock { $0 }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url, AppUpdateService.isAllowedAPIURL(targetURL) else {
            let blocked = request.url ?? URL(string: "about:blank")!
            blockedURLState.withLock { $0 = blocked }
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }
}
