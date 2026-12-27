import Foundation

public enum TrackNameChange: Equatable, Sendable {
    case set(String)
    case clear
}

public struct TrackPropertyEditPatch: Equatable, Sendable {
    public let language: String?
    public let isDefault: Bool?
    public let nameChange: TrackNameChange?
    public let isForced: Bool?

    public init(
        language: String? = nil,
        isDefault: Bool? = nil,
        nameChange: TrackNameChange? = nil,
        isForced: Bool? = nil
    ) {
        self.language = language?.trimmingCharacters(in: .init(charactersIn: " "))
        self.isDefault = isDefault
        self.nameChange = nameChange
        self.isForced = isForced
    }

    public var validationError: String? {
        // Check the shape here. MKVToolNix validates registered codes and subtags.
        if let language, language.wholeMatch(of: /[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8})*(?:-[A-WY-Za-wy-z0-9](?:-[A-Za-z0-9]{2,8})+)*(?:-[xX](?:-[A-Za-z0-9]{1,8})+)?/) == nil {
            return "Enter an ISO 639-2 or BCP 47 language code, such as eng or zh-TW."
        }
        if case .set(let name) = nameChange,
           name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) {
            return "Enter a track name without control characters or choose Clear Name."
        }
        return nil
    }
}

public struct TrackPropertyFieldDiff: Equatable, Sendable {
    // Keep the display value and argv coupled. No caller supplies a property key or raw option.
    enum Change: Equatable, Sendable {
        case language(String)
        case defaultFlag(Bool)
        case name(TrackNameChange)
        case forcedFlag(Bool)
    }

    let change: Change
    public let before: String

    public var field: String {
        switch change {
        case .language: "Language"
        case .defaultFlag: "Default"
        case .name: "Track Name"
        case .forcedFlag: "Forced"
        }
    }

    public var after: String {
        switch change {
        case .language(let code), .name(.set(let code)): code
        case .defaultFlag(let flag), .forcedFlag(let flag): flag ? "Yes" : "No"
        case .name(.clear): ""
        }
    }

    var arguments: [String] {
        switch change {
        case .language(let code): ["--set", "language=\(code)"]
        case .defaultFlag(let flag): ["--set", "flag-default=\(flag ? 1 : 0)"]
        case .name(.set(let name)): ["--set", "name=\(name)"]
        case .name(.clear): ["--delete", "name"]
        case .forcedFlag(let flag): ["--set", "flag-forced=\(flag ? 1 : 0)"]
        }
    }
}

public struct TrackPropertyEditDiff: Equatable, Sendable {
    public let trackID: Int
    public let trackLabel: String
    public let selector: String
    public let fields: [TrackPropertyFieldDiff]
}

public struct FilePropertyEditPlan: Equatable, Sendable {
    public let fileID: UUID
    public let fileURL: URL
    public let tracks: [TrackPropertyEditDiff]
    let patch: TrackPropertyEditPatch
    let mkvpropeditURL: URL?

    public var arguments: [String] {
        [fileURL.path] + tracks.flatMap { ["--edit", $0.selector] + $0.fields.flatMap(\.arguments) }
    }

    /// Display only. Execution always passes the argument array directly to ProcessRunner.
    public var shellEscapedCommand: String {
        MKVExtractRunner.shellEscapedCommand(
            executablePath: mkvpropeditURL?.path ?? "mkvpropedit", arguments: arguments
        )
    }
}

public extension Array where Element == FilePropertyEditPlan {
    var changedFileCount: Int { count }
    var changedTrackCount: Int { reduce(0) { $0 + $1.tracks.count } }
}

public struct MKVPropEditFileResult: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        case success, warning, failure, cancelled
    }

    public let fileID: UUID
    public let fileURL: URL
    public let outcome: Outcome
    public let executedCommand: String?
    public let detail: String
    public var succeeded: Bool { outcome == .success || outcome == .warning }
}

public struct MKVPropEditBatchResult: Equatable, Sendable {
    public let results: [MKVPropEditFileResult]
    public let wasCancelled: Bool
    public let refusal: String?
    public internal(set) var refreshFailureCount = 0

    public var successCount: Int { results.count(where: \.succeeded) }
    public var failureCount: Int { results.count { $0.outcome == .failure } }
    public var warningCount: Int { results.count { $0.outcome == .warning } }

    public var summary: String {
        if let refusal { return refusal }
        var message = wasCancelled ? "Cancelled. " : ""
        message += "Updated \(successCount) \(successCount == 1 ? "file" : "files")."
        if failureCount > 0 { message += " \(failureCount) failed." }
        if warningCount > 0 { message += " \(warningCount) with warnings." }
        if refreshFailureCount > 0 { message += " Couldn’t refresh \(refreshFailureCount)." }
        return message
    }
}
