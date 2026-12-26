import Foundation
import UserNotifications

/// Structured completion payload delivered to `CompletionNotificationDelivering`.
public struct ExtractionCompletionSummary: Equatable, Sendable {
    public let totalFiles: Int
    public let failedFiles: Int
    public let warningFiles: Int
    public let wasCancelled: Bool

    public init(
        totalFiles: Int,
        failedFiles: Int = 0,
        warningFiles: Int = 0,
        wasCancelled: Bool = false
    ) {
        self.totalFiles = max(totalFiles, 0)
        self.failedFiles = max(failedFiles, 0)
        self.warningFiles = max(warningFiles, 0)
        self.wasCancelled = wasCancelled
    }

    public var notificationTitle: String {
        if wasCancelled {
            return "Extraction Cancelled"
        }
        if failedFiles > 0 {
            return "Extraction Finished with Errors"
        }
        return "Extraction Complete"
    }

    public var notificationBody: String {
        let fileWord = totalFiles == 1 ? "file" : "files"
        if wasCancelled {
            return "Batch extraction was cancelled."
        }
        if failedFiles > 0 {
            let failWord = failedFiles == 1 ? "file" : "files"
            return "Processed \(totalFiles) \(fileWord) (\(failedFiles) \(failWord) failed)."
        }
        if warningFiles > 0 {
            let warnWord = warningFiles == 1 ? "file" : "files"
            return "Extracted \(totalFiles) \(fileWord) with warnings in \(warningFiles) \(warnWord)."
        }
        return "Extracted \(totalFiles) \(fileWord) successfully."
    }
}

/// Testable protocol for posting opt-in macOS completion notifications.
public protocol CompletionNotificationDelivering: Sendable {
    func deliverCompletionNotification(
        summary: ExtractionCompletionSummary,
        preferences: ExtractionPreferences,
        isAppActive: Bool
    ) async
}

/// Live `UserNotifications` implementation guarded against unbundled processes (`swift test` / `swift run`).
public struct UserNotificationsCompletionService: CompletionNotificationDelivering, Sendable {
    public typealias NotificationPoster = @Sendable (String, String) async -> Void

    private let isBundledApp: @Sendable () -> Bool
    private let postNotification: NotificationPoster

    /// Returns `true` only when running inside a real `.app` bundle with a bundle identifier.
    /// Calling `UNUserNotificationCenter.current()` in an unbundled process throws an Objective-C exception.
    public static func isRunningInAppBundle(bundle: Bundle = .main) -> Bool {
        bundle.bundleURL.pathExtension == "app" && bundle.bundleIdentifier != nil
    }

    public init(
        isBundledApp: @escaping @Sendable () -> Bool = { Self.isRunningInAppBundle() },
        postNotification: NotificationPoster? = nil
    ) {
        self.isBundledApp = isBundledApp
        self.postNotification = postNotification ?? Self.liveAuthorizeAndPost
    }

    public func deliverCompletionNotification(
        summary: ExtractionCompletionSummary,
        preferences: ExtractionPreferences,
        isAppActive: Bool
    ) async {
        // Never prompt for notification permissions or deliver alerts unless explicitly opted in.
        guard preferences.sendCompletionNotification else { return }
        guard !summary.wasCancelled else { return }
        guard !isAppActive else { return }
        guard isBundledApp() else { return }

        await postNotification(summary.notificationTitle, summary.notificationBody)
    }

    private static func liveAuthorizeAndPost(title: String, body: String) async {
        // Defense-in-depth unbundled-process guard right before touching UNUserNotificationCenter.
        guard isRunningInAppBundle() else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let isAuthorized: Bool
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            isAuthorized = true
        case .notDetermined:
            isAuthorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied:
            isAuthorized = false
        @unknown default:
            isAuthorized = false
        }

        guard isAuthorized else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "com.mobiusgt.reinviska.extraction.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}
