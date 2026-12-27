import Darwin
import Foundation

public struct MKVPropEditRunner: Sendable {
    typealias Execution = (exitCode: Int32, wasCancelled: Bool, stdout: String, stderr: String)
    private let execute: @Sendable (URL, [String]) async throws -> Execution

    public init() {
        execute = { url, arguments in
            let result = try await ProcessRunner.runAndCapture(
                executableURL: url, arguments: arguments, maxCaptureBytes: 8_192
            )
            return (result.exitCode, result.wasCancelled, result.stdoutString, result.stderrString)
        }
    }

    init(execute: @escaping @Sendable (URL, [String]) async throws -> Execution) {
        self.execute = execute
    }

    public static func buildPlans(
        files: [MKVFile], patch: TrackPropertyEditPatch, mkvpropeditURL: URL? = nil
    ) -> [FilePropertyEditPlan] {
        var selected: [UUID: Set<Int>] = [:]
        for file in files {
            selected[file.id] = Set(file.selectedTracks.map(\.id))
        }
        return buildPlans(
            files: files, selectedTrackIDsByFile: selected, patch: patch, mkvpropeditURL: mkvpropeditURL
        )
    }

    public static func buildPlans(
        files: [MKVFile], selectedTrackIDsByFile: [UUID: Set<Int>],
        patch: TrackPropertyEditPatch, mkvpropeditURL: URL? = nil
    ) -> [FilePropertyEditPlan] {
        guard patch.validationError == nil else { return [] }
        return files.compactMap { file in
            guard let ids = selectedTrackIDsByFile[file.id], !ids.isEmpty,
                  validSourceURL(file.url),
                  let path = try? MKVMergeInspector.normalizedLocalPath(for: file.url) else { return nil }

            let tracks = file.tracks.compactMap { track -> TrackPropertyEditDiff? in
                guard ids.contains(track.id), track.id >= 0 else { return nil }
                let selector: String
                if let number = track.trackNumber {
                    guard number > 0 else { return nil }
                    selector = "track:@\(number)"
                } else {
                    guard track.id < Int.max else { return nil }
                    selector = "track:\(track.id + 1)"
                }
                let fields = differences(for: track, patch: patch)
                guard !fields.isEmpty else { return nil }
                return TrackPropertyEditDiff(
                    trackID: track.id, trackLabel: "\(track.type.batchLabelPrefix) \(track.typeIndex)",
                    selector: selector, fields: fields
                )
            }
            guard !tracks.isEmpty else { return nil }
            return FilePropertyEditPlan(
                fileID: file.id, fileURL: URL(fileURLWithPath: path, isDirectory: false), tracks: tracks,
                patch: patch, mkvpropeditURL: mkvpropeditURL
            )
        }
    }

    private static func validSourceURL(_ url: URL) -> Bool {
        // URL.path can leave an embedded NUL percent-encoded. Check the decoded path first.
        let path = url.path(percentEncoded: false)
        return url.isFileURL && path.hasPrefix("/")
            && !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    private static func differences(for track: MKVTrack, patch: TrackPropertyEditPatch) -> [TrackPropertyFieldDiff] {
        var fields: [TrackPropertyFieldDiff] = []
        // Setting language also replaces LanguageIETF. Preserve regional distinctions in the preview.
        let language = track.languageIETF ?? track.displayLanguage
        if let code = patch.language,
           Locale.canonicalLanguageIdentifier(from: code) != Locale.canonicalLanguageIdentifier(from: language) {
            fields.append(.init(change: .language(code), before: language))
        }
        if let flag = patch.isDefault, flag != track.isDefault {
            fields.append(.init(change: .defaultFlag(flag), before: track.isDefault ? "Yes" : "No"))
        }
        if let change = patch.nameChange {
            let before = track.trackName ?? ""
            let diff = TrackPropertyFieldDiff(change: .name(change), before: before)
            if before != diff.after { fields.append(diff) }
        }
        if let flag = patch.isForced, flag != track.isForced {
            fields.append(.init(change: .forcedFlag(flag), before: track.isForced ? "Yes" : "No"))
        }
        return fields
    }

    public func run(plans: [FilePropertyEditPlan]) async -> MKVPropEditBatchResult {
        var results: [MKVPropEditFileResult] = []
        for plan in plans {
            guard !Task.isCancelled else { break }
            let result = await run(plan)
            results.append(result)
            if result.outcome == .cancelled { break }
        }
        return MKVPropEditBatchResult(
            results: results, wasCancelled: Task.isCancelled || results.last?.outcome == .cancelled, refusal: nil
        )
    }

    private func run(_ plan: FilePropertyEditPlan) async -> MKVPropEditFileResult {
        func result(_ outcome: MKVPropEditFileResult.Outcome, _ detail: String, launched: Bool = false) -> MKVPropEditFileResult {
            MKVPropEditFileResult(
                fileID: plan.fileID, fileURL: plan.fileURL, outcome: outcome,
                executedCommand: launched ? plan.shellEscapedCommand : nil, detail: String(detail.prefix(8_192))
            )
        }
        var executable = stat()
        guard let tool = plan.mkvpropeditURL, tool.isFileURL,
              stat(tool.path, &executable) == 0, executable.st_mode & S_IFMT == S_IFREG,
              FileManager.default.isExecutableFile(atPath: tool.path) else {
            return result(.failure, "mkvpropedit is unavailable.")
        }
        let path = plan.fileURL.path
        guard Self.validSourceURL(plan.fileURL) else {
            return result(.failure, "Invalid source path.")
        }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return result(.failure, "Source must be an existing regular file, not a symbolic link.")
        }
        guard info.st_mode & 0o222 != 0, access(path, W_OK) == 0 else {
            return result(.failure, "Source is not writable.")
        }
        do {
            try Task.checkCancellation()
            let output = try await execute(tool, plan.arguments)
            let detail = [output.stderr, output.stdout]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: "\n")
            if output.wasCancelled { return result(.cancelled, detail, launched: true) }
            // MKVToolNix returns 1 for completed edits with warnings. Refresh these too.
            switch output.exitCode {
            case 0: return result(.success, detail, launched: true)
            case 1: return result(.warning, detail, launched: true)
            default: return result(.failure, "Exit \(output.exitCode). \(detail)", launched: true)
            }
        } catch is CancellationError {
            return result(.cancelled, "Cancelled.")
        } catch {
            return result(.failure, error.localizedDescription)
        }
    }
}
