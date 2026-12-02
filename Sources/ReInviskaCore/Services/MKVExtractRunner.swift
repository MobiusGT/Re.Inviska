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
    public init() {}

    /// Resolves output paths applying `plan.preferences.existingFileBehavior` (`Overwrite`, `Skip`, or `Auto-rename`)
    /// and assembles a single multi-mode `mkvextract <sourcePath> --gui-mode ...` argument array.
    public static func resolvePlan(
        _ plan: ExtractionPlan,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> ResolvedExtractionCommand {
        let baseName = plan.sourceURL.deletingPathExtension().lastPathComponent
        let outDir = plan.outputDirectory
        let behavior = plan.preferences.existingFileBehavior

        var args: [String] = [plan.sourceURL.path, "--gui-mode"]
        var outputFiles: [URL] = []
        var skippedFiles: [URL] = []
        var reservedPaths: Set<String> = []
        var needsFontsFolder = false

        func resolveTarget(_ targetURL: URL) -> URL? {
            switch behavior {
            case .overwrite:
                reservedPaths.insert(targetURL.standardizedFileURL.path)
                return targetURL
            case .skip:
                if fileExists(targetURL) || reservedPaths.contains(targetURL.standardizedFileURL.path) {
                    skippedFiles.append(targetURL)
                    return nil
                }
                reservedPaths.insert(targetURL.standardizedFileURL.path)
                return targetURL
            case .autoRename:
                return FilenameFormatter.uniqueOutputURL(
                    for: targetURL,
                    fileExists: fileExists,
                    reservedPaths: &reservedPaths
                )
            }
        }

        if !plan.selectedTracks.isEmpty {
            var trackSpecs: [String] = []
            for track in plan.selectedTracks {
                let filename = FilenameFormatter.trackFilename(
                    baseName: baseName,
                    track: track,
                    preferences: plan.preferences
                )
                let targetURL = outDir.appendingPathComponent(filename, isDirectory: false)
                if let resolved = resolveTarget(targetURL) {
                    outputFiles.append(resolved)
                    trackSpecs.append("\(track.id):\(resolved.path)")
                }
            }
            if !trackSpecs.isEmpty {
                args.append("tracks")
                args.append(contentsOf: trackSpecs)
            }
        }

        if plan.extractTimecodes && !plan.selectedTracks.isEmpty {
            var timecodeSpecs: [String] = []
            for track in plan.selectedTracks {
                let filename = FilenameFormatter.timecodesFilename(baseName: baseName, trackID: track.id)
                let targetURL = outDir.appendingPathComponent(filename, isDirectory: false)
                if let resolved = resolveTarget(targetURL) {
                    outputFiles.append(resolved)
                    timecodeSpecs.append("\(track.id):\(resolved.path)")
                }
            }
            if !timecodeSpecs.isEmpty {
                args.append("timestamps_v2")
                args.append(contentsOf: timecodeSpecs)
            }
        }

        if plan.extractCues && !plan.selectedTracks.isEmpty {
            var cueSpecs: [String] = []
            for track in plan.selectedTracks {
                let filename = FilenameFormatter.cuesFilename(baseName: baseName, trackID: track.id)
                let targetURL = outDir.appendingPathComponent(filename, isDirectory: false)
                if let resolved = resolveTarget(targetURL) {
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
            let targetURL = outDir.appendingPathComponent(filename, isDirectory: false)
            if let resolved = resolveTarget(targetURL) {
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
            let targetURL = outDir.appendingPathComponent(filename, isDirectory: false)
            if let resolved = resolveTarget(targetURL) {
                outputFiles.append(resolved)
                args.append("tags")
                args.append(resolved.path)
            }
        }

        if plan.extractCuesheet {
            let filename = FilenameFormatter.cuesheetFilename(baseName: baseName)
            let targetURL = outDir.appendingPathComponent(filename, isDirectory: false)
            if let resolved = resolveTarget(targetURL) {
                outputFiles.append(resolved)
                args.append("cuesheet")
                args.append(resolved.path)
            }
        }

        if !plan.selectedAttachments.isEmpty {
            var attachmentSpecs: [String] = []
            for attachment in plan.selectedAttachments {
                let targetURL = FilenameFormatter.attachmentOutputURL(
                    outputDirectory: outDir,
                    attachment: attachment,
                    extractToFontsFolder: plan.preferences.extractAttachmentsToFontsFolder
                )
                if let resolved = resolveTarget(targetURL) {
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
    public func extract(
        plan: ExtractionPlan,
        mkvextractURL: URL,
        onMessage: @Sendable @escaping (MKVExtractGUIMessage) -> Void
    ) async throws -> ExtractionFileOutcome {
        guard !plan.isEmpty else { return .succeeded }

        let resolved = Self.resolvePlan(plan)

        for skipped in resolved.skippedFiles {
            onMessage(.info("Skipped existing file: \(skipped.lastPathComponent)"))
        }

        guard resolved.hasWork else {
            onMessage(.progress(100))
            return .succeeded
        }

        try FileManager.default.createDirectory(
            at: plan.outputDirectory,
            withIntermediateDirectories: true
        )

        if resolved.requiresFontsSubfolder {
            let fontsDir = plan.outputDirectory.appendingPathComponent("Fonts", isDirectory: true)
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
                diagnostics.withLock { $0.warnings.append(text) }
            case .error(let text):
                diagnostics.withLock { $0.errors.append(text) }
            case .progress, .info:
                break
            }
            onMessage(message)
        }

        let collected = diagnostics.withLock { $0 }
        return Self.evaluateOutcome(
            exitCode: result.exitCode,
            wasCancelled: result.wasCancelled,
            warnings: collected.warnings,
            errors: collected.errors
        )
    }

    private struct Diagnostics: Sendable {
        var warnings: [String] = []
        var errors: [String] = []
    }
}
