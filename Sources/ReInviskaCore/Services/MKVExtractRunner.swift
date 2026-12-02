import Foundation
import os

public struct ResolvedExtractionCommand: Equatable, Sendable {
    public let arguments: [String]
    public let outputFiles: [URL]
    public let skippedFiles: [URL]
    public let requiresFontsSubfolder: Bool

    public var hasWork: Bool {
        !outputFiles.isEmpty && arguments.count > 2
    }

    public init(
        arguments: [String],
        outputFiles: [URL],
        skippedFiles: [URL],
        requiresFontsSubfolder: Bool
    ) {
        self.arguments = arguments
        self.outputFiles = outputFiles
        self.skippedFiles = skippedFiles
        self.requiresFontsSubfolder = requiresFontsSubfolder
    }
}

public struct MKVExtractRunner: Sendable {
    public static let maxDiagnosticsPerSeverity: Int = 100
    public static let maxDiagnosticLineLength: Int = 2_048

    public init() {}

    /// Resolves output paths applying `plan.preferences.existingFileBehavior` (`Overwrite`, `Skip`, or `Auto-rename`)
    /// and assembles a single multi-mode `mkvextract <sourcePath> --gui-mode ...` argument array.
    /// Rejects non-file URLs, normalizes all paths to absolute `/` paths (blocking `-` / `@` injection),
    /// enforces non-negative track/attachment IDs, and asserts directory containment for every output target.
    public static func resolvePlan(
        _ plan: ExtractionPlan,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> ResolvedExtractionCommand {
        guard plan.sourceURL.isFileURL, plan.outputDirectory.isFileURL else {
            return ResolvedExtractionCommand(
                arguments: [],
                outputFiles: [],
                skippedFiles: [],
                requiresFontsSubfolder: false
            )
        }

        let normalizedSourceURL = URL(fileURLWithPath: plan.sourceURL.path, isDirectory: false).standardizedFileURL
        let sourcePath = normalizedSourceURL.path
        let outDir = URL(fileURLWithPath: plan.outputDirectory.path, isDirectory: true).standardizedFileURL
        let fontsDir = outDir.appendingPathComponent("Fonts", isDirectory: true).standardizedFileURL

        guard sourcePath.hasPrefix("/"),
              !sourcePath.hasPrefix("-"),
              !sourcePath.hasPrefix("@"),
              outDir.path.hasPrefix("/") else {
            return ResolvedExtractionCommand(
                arguments: [],
                outputFiles: [],
                skippedFiles: [],
                requiresFontsSubfolder: false
            )
        }

        let baseName = normalizedSourceURL.deletingPathExtension().lastPathComponent
        let behavior = plan.preferences.existingFileBehavior

        var args: [String] = [sourcePath, "--gui-mode"]
        var outputFiles: [URL] = []
        var skippedFiles: [URL] = []
        var reservedPaths: Set<String> = []
        var needsFontsFolder = false

        func isContained(_ url: URL, in expectedDirectory: URL) -> Bool {
            let standardized = url.standardizedFileURL
            let name = standardized.lastPathComponent
            guard standardized.path.hasPrefix("/"),
                  !name.isEmpty,
                  name != ".",
                  name != "..",
                  !name.hasPrefix("."),
                  !name.unicodeScalars.contains("/"),
                  !name.unicodeScalars.contains("\0") else {
                return false
            }
            return standardized.deletingLastPathComponent() == expectedDirectory.standardizedFileURL
        }

        func resolveTarget(_ targetURL: URL, expectedDirectory: URL) -> URL? {
            let standardizedTarget = URL(fileURLWithPath: targetURL.path, isDirectory: false).standardizedFileURL
            guard isContained(standardizedTarget, in: expectedDirectory) else {
                return nil
            }
            switch behavior {
            case .overwrite:
                reservedPaths.insert(standardizedTarget.path)
                return standardizedTarget
            case .skip:
                if fileExists(standardizedTarget) || reservedPaths.contains(standardizedTarget.path) {
                    skippedFiles.append(standardizedTarget)
                    return nil
                }
                reservedPaths.insert(standardizedTarget.path)
                return standardizedTarget
            case .autoRename:
                let unique = FilenameFormatter.uniqueOutputURL(
                    for: standardizedTarget,
                    fileExists: fileExists,
                    reservedPaths: &reservedPaths
                )
                guard isContained(unique, in: expectedDirectory) else {
                    return nil
                }
                return unique
            }
        }

        let validTracks = plan.selectedTracks.filter { $0.id >= 0 }

        if !validTracks.isEmpty {
            var trackSpecs: [String] = []
            for track in validTracks {
                let filename = FilenameFormatter.trackFilename(
                    baseName: baseName,
                    track: track,
                    preferences: plan.preferences
                )
                let targetURL = FilenameFormatter.containedOutputURL(
                    in: outDir,
                    fileName: filename,
                    fallbackFileName: "track_\(track.id).\(CodecExtensionMapper.fileExtension(for: track.codecID))"
                )
                if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                    outputFiles.append(resolved)
                    trackSpecs.append("\(track.id):\(resolved.path)")
                }
            }
            if !trackSpecs.isEmpty {
                args.append("tracks")
                args.append(contentsOf: trackSpecs)
            }
        }

        if plan.extractTimecodes && !validTracks.isEmpty {
            var timecodeSpecs: [String] = []
            for track in validTracks {
                let filename = FilenameFormatter.timecodesFilename(baseName: baseName, trackID: track.id)
                let targetURL = FilenameFormatter.containedOutputURL(
                    in: outDir,
                    fileName: filename,
                    fallbackFileName: "track_\(track.id)_timestamps.txt"
                )
                if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                    outputFiles.append(resolved)
                    timecodeSpecs.append("\(track.id):\(resolved.path)")
                }
            }
            if !timecodeSpecs.isEmpty {
                args.append("timestamps_v2")
                args.append(contentsOf: timecodeSpecs)
            }
        }

        if plan.extractCues && !validTracks.isEmpty {
            var cueSpecs: [String] = []
            for track in validTracks {
                let filename = FilenameFormatter.cuesFilename(baseName: baseName, trackID: track.id)
                let targetURL = FilenameFormatter.containedOutputURL(
                    in: outDir,
                    fileName: filename,
                    fallbackFileName: "track_\(track.id)_cues.cue"
                )
                if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                    outputFiles.append(resolved)
                    cueSpecs.append("\(track.id):\(resolved.path)")
                }
            }
            if !cueSpecs.isEmpty {
                args.append("cues")
                args.append(contentsOf: cueSpecs)
            }
        }

        if plan.extractChapters {
            let filename = FilenameFormatter.chaptersFilename(
                baseName: baseName,
                format: plan.preferences.chapterFormat
            )
            let targetURL = FilenameFormatter.containedOutputURL(
                in: outDir,
                fileName: filename,
                fallbackFileName: "chapters.\(plan.preferences.chapterFormat.fileExtension)"
            )
            if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                outputFiles.append(resolved)
                args.append("chapters")
                if plan.preferences.chapterFormat == .ogmSimple {
                    args.append("--simple")
                }
                args.append(resolved.path)
            }
        }

        if plan.extractTags {
            let filename = FilenameFormatter.tagsFilename(baseName: baseName)
            let targetURL = FilenameFormatter.containedOutputURL(
                in: outDir,
                fileName: filename,
                fallbackFileName: "tags.xml"
            )
            if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                outputFiles.append(resolved)
                args.append("tags")
                args.append(resolved.path)
            }
        }

        if plan.extractCuesheet {
            let filename = FilenameFormatter.cuesheetFilename(baseName: baseName)
            let targetURL = FilenameFormatter.containedOutputURL(
                in: outDir,
                fileName: filename,
                fallbackFileName: "cuesheet.cue"
            )
            if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                outputFiles.append(resolved)
                args.append("cuesheet")
                args.append(resolved.path)
            }
        }

        let validAttachments = plan.selectedAttachments.filter { $0.id >= 0 }
        if !validAttachments.isEmpty {
            let attachmentExpectedDir = plan.preferences.extractAttachmentsToFontsFolder ? fontsDir : outDir
            var attachmentSpecs: [String] = []
            for attachment in validAttachments {
                let targetURL = FilenameFormatter.attachmentOutputURL(
                    outputDirectory: outDir,
                    attachment: attachment,
                    extractToFontsFolder: plan.preferences.extractAttachmentsToFontsFolder
                )
                if let resolved = resolveTarget(targetURL, expectedDirectory: attachmentExpectedDir) {
                    outputFiles.append(resolved)
                    attachmentSpecs.append("\(attachment.id):\(resolved.path)")
                    if plan.preferences.extractAttachmentsToFontsFolder {
                        needsFontsFolder = true
                    }
                }
            }
            if !attachmentSpecs.isEmpty {
                args.append("attachments")
                args.append(contentsOf: attachmentSpecs)
            }
        }

        if outputFiles.isEmpty {
            args.removeAll()
        }

        return ResolvedExtractionCommand(
            arguments: args,
            outputFiles: outputFiles,
            skippedFiles: skippedFiles,
            requiresFontsSubfolder: needsFontsFolder
        )
    }

    /// Builds a single multi-mode `mkvextract <sourcePath> --gui-mode ...` argument array for one file.
    public static func buildArguments(
        for plan: ExtractionPlan,
        fileExists: (URL) -> Bool = { _ in false }
    ) -> [String] {
        resolvePlan(plan, fileExists: fileExists).arguments
    }

    /// Parses a single line of `mkvextract --gui-mode` output.
    public static func parseGUILine(_ rawLine: String) -> MKVExtractGUIMessage {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)

        let progressPrefix = "#GUI#progress"
        if line.hasPrefix(progressPrefix) {
            let remainder = line.dropFirst(progressPrefix.count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let digitsOnly = remainder.replacingOccurrences(of: "%", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let pct = Int(digitsOnly) {
                return .progress(min(max(pct, 0), 100))
            }
        }

        let warningPrefix = "#GUI#warning"
        if line.hasPrefix(warningPrefix) {
            let msg = line.dropFirst(warningPrefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return .warning(msg.isEmpty ? line : msg)
        }

        let errorPrefix = "#GUI#error"
        if line.hasPrefix(errorPrefix) {
            let msg = line.dropFirst(errorPrefix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            return .error(msg.isEmpty ? line : msg)
        }

        return .info(line)
    }

    /// Maps MKVToolNix exit codes (`0` = ok, `1` = warnings, `2` = error) and cancellation state.
    public static func evaluateOutcome(
        exitCode: Int32,
        wasCancelled: Bool,
        warnings: [String],
        errors: [String]
    ) -> ExtractionFileOutcome {
        if wasCancelled {
            return .cancelled
        }
        switch exitCode {
        case 0:
            if !warnings.isEmpty {
                return .succeededWithWarnings(warnings)
            }
            return .succeeded
        case 1:
            return .succeededWithWarnings(warnings)
        default:
            return .failed(exitCode: exitCode, errors: errors)
        }
    }

    /// Formats a human-readable command preview for the extraction log (never executed via shell).
    public static func displayCommandString(mkvextractURL: URL, arguments: [String]) -> String {
        let parts = [mkvextractURL.path] + arguments
        return parts.map { arg in
            if arg.contains(" ") || arg.contains("\"") || arg.contains("'") {
                return "\"\(arg.replacingOccurrences(of: "\"", with: "\\\""))\""
            }
            return arg
        }.joined(separator: " ")
    }

    /// Executes a single-file multi-mode extraction plan, respecting `existingFileBehavior`.
    /// Callers can supply a pre-resolved `ResolvedExtractionCommand` to avoid redundant filesystem `stat()` calls and TOCTOU.
    public func extract(
        plan: ExtractionPlan,
        resolved preResolved: ResolvedExtractionCommand? = nil,
        mkvextractURL: URL,
        onMessage: @Sendable @escaping (MKVExtractGUIMessage) -> Void
    ) async throws -> ExtractionFileOutcome {
        guard !plan.isEmpty else { return .succeeded }

        let resolved = preResolved ?? Self.resolvePlan(plan)

        for skipped in resolved.skippedFiles {
            onMessage(.info("Skipped existing file: \(skipped.lastPathComponent)"))
        }

        guard resolved.hasWork else {
            onMessage(.progress(100))
            return .succeeded
        }

        let normalizedOutDir = URL(fileURLWithPath: plan.outputDirectory.path, isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(
            at: normalizedOutDir,
            withIntermediateDirectories: true
        )

        if resolved.requiresFontsSubfolder {
            let fontsDir = normalizedOutDir.appendingPathComponent("Fonts", isDirectory: true)
            try FileManager.default.createDirectory(
                at: fontsDir,
                withIntermediateDirectories: true
            )
        }

        let diagnostics = OSAllocatedUnfairLock(initialState: Diagnostics())

        let result = try await ProcessRunner.runStreaming(
            executableURL: mkvextractURL,
            arguments: resolved.arguments
        ) { rawLine in
            let message = Self.parseGUILine(rawLine)
            switch message {
            case .warning(let text):
                diagnostics.withLock { $0.recordWarning(text) }
            case .error(let text):
                diagnostics.withLock { $0.recordError(text) }
            case .progress, .info:
                break
            }
            onMessage(message)
        }

        let collected = diagnostics.withLock { $0 }
        return Self.evaluateOutcome(
            exitCode: result.exitCode,
            wasCancelled: result.wasCancelled,
            warnings: collected.finalizedWarnings(),
            errors: collected.finalizedErrors()
        )
    }

    private struct Diagnostics: Sendable {
        var warnings: [String] = []
        var errors: [String] = []
        var totalWarnings: Int = 0
        var totalErrors: Int = 0

        mutating func recordWarning(_ text: String) {
            totalWarnings += 1
            if warnings.count < MKVExtractRunner.maxDiagnosticsPerSeverity {
                warnings.append(Self.truncate(text))
            }
        }

        mutating func recordError(_ text: String) {
            totalErrors += 1
            if errors.count < MKVExtractRunner.maxDiagnosticsPerSeverity {
                errors.append(Self.truncate(text))
            }
        }

        func finalizedWarnings() -> [String] {
            guard totalWarnings > warnings.count else { return warnings }
            var list = warnings
            list.append("(+ \(totalWarnings - warnings.count) additional warning(s) omitted)")
            return list
        }

        func finalizedErrors() -> [String] {
            guard totalErrors > errors.count else { return errors }
            var list = errors
            list.append("(+ \(totalErrors - errors.count) additional error(s) omitted)")
            return list
        }

        private static func truncate(_ text: String) -> String {
            guard text.count > MKVExtractRunner.maxDiagnosticLineLength else { return text }
            return String(text.prefix(MKVExtractRunner.maxDiagnosticLineLength)) + "…"
        }
    }
}
