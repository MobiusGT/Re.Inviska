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

    /// Unique parent directories of `outputFiles`, parents before children, which `extract`
    /// creates before launching `mkvextract` (per-file subfolder, `Fonts/`).
    public var requiredDirectories: [URL] {
        let paths = Set(outputFiles.map { $0.deletingLastPathComponent().standardizedFileURL.path })
        return paths
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .sorted { lhs, rhs in
                let lhsDepth = lhs.pathComponents.count
                let rhsDepth = rhs.pathComponents.count
                return lhsDepth == rhsDepth ? lhs.path < rhs.path : lhsDepth < rhsDepth
            }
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

public enum MKVExtractRunnerError: Error, LocalizedError, Equatable, Sendable {
    /// An output directory resolves (through a symlink) outside the plan's output directory.
    case outputDirectoryEscapesContainment(path: String)
    case unsafeOutputFile(path: String)

    public var errorDescription: String? {
        switch self {
        case .outputDirectoryEscapesContainment(let path):
            "Refusing to write into \(path): it resolves outside the chosen output folder."
        case .unsafeOutputFile(let path):
            "Refusing to overwrite a link or special file at \(path)."
        }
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
    /// With `createSubfolderPerFile`, every output lands in `<outputDirectory>/<sanitizedBaseName>/`
    /// (attachments in its `Fonts/` when enabled). Track filenames that would collide within this one
    /// invocation (e.g. two `.mediaServer` English subtitles) get a deterministic `_track<id>` disambiguator.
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
        let rootOutDir = URL(fileURLWithPath: plan.outputDirectory.path, isDirectory: true).standardizedFileURL

        guard sourcePath.hasPrefix("/"),
              !sourcePath.hasPrefix("-"),
              !sourcePath.hasPrefix("@"),
              rootOutDir.path.hasPrefix("/") else {
            return ResolvedExtractionCommand(
                arguments: [],
                outputFiles: [],
                skippedFiles: [],
                requiresFontsSubfolder: false
            )
        }

        let baseName = normalizedSourceURL.deletingPathExtension().lastPathComponent
        let behavior = plan.preferences.existingFileBehavior

        // Every output of this source file is written inside `outDir`: the root output directory,
        // or its sanitized per-file subfolder when `createSubfolderPerFile` is on.
        let outDir = FilenameFormatter.perFileOutputDirectory(
            outputDirectory: rootOutDir,
            baseName: baseName,
            preferences: plan.preferences
        )
        let fontsDir = outDir.appendingPathComponent("Fonts", isDirectory: true).standardizedFileURL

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
                  !FilenameFormatter.hasLeadingDot(name),
                  !name.unicodeScalars.contains("/"),
                  !name.unicodeScalars.contains("\0") else {
                return false
            }
            return standardized.deletingLastPathComponent().standardizedFileURL.path
                == expectedDirectory.standardizedFileURL.path
        }

        guard outDir.path == rootOutDir.path || isContained(outDir, in: rootOutDir) else {
            return ResolvedExtractionCommand(
                arguments: [],
                outputFiles: [],
                skippedFiles: [],
                requiresFontsSubfolder: false
            )
        }

        func resolveTarget(_ targetURL: URL, expectedDirectory: URL) -> URL? {
            let standardizedTarget = URL(fileURLWithPath: targetURL.path, isDirectory: false).standardizedFileURL
            guard isContained(standardizedTarget, in: expectedDirectory) else {
                return nil
            }
            let key = collisionKey(standardizedTarget.path)
            let reserved = reservedPaths.contains(key)
            if behavior == .skip && (reserved || fileExists(standardizedTarget)) {
                skippedFiles.append(standardizedTarget)
                return nil
            }
            // Overwrite applies to existing files, never to another output in this invocation.
            if reserved || behavior == .autoRename {
                let unique = FilenameFormatter.uniqueOutputURL(for: standardizedTarget) {
                    reservedPaths.contains(collisionKey($0.path)) || fileExists($0)
                }
                guard isContained(unique, in: expectedDirectory) else { return nil }
                reservedPaths.insert(collisionKey(unique.path))
                return unique
            }
            reservedPaths.insert(key)
            return standardizedTarget
        }

        let validTracks = plan.selectedTracks.filter { $0.id >= 0 }

        if !validTracks.isEmpty {
            var trackSpecs: [String] = []
            let trackFilenames = disambiguatedTrackFilenames(
                baseName: baseName,
                tracks: validTracks,
                preferences: plan.preferences
            )
            for (track, filename) in zip(validTracks, trackFilenames) {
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

    // Case-insensitive APFS also equates names such as Straße and STRASSE.
    private static func collisionKey(_ path: String) -> String {
        path.folding(options: .caseInsensitive, locale: nil)
    }

    /// Track filenames for `tracks` in order, none sharing a name within this one invocation.
    /// A track whose name is already taken (compared case-insensitively, as on default APFS)
    /// is renamed with a `track<id>` disambiguator, then `track<id>_2`, `track<id>_3`, …;
    /// the first track keeps the plain name, so the result depends only on the input order.
    static func disambiguatedTrackFilenames(
        baseName: String,
        tracks: [MKVTrack],
        preferences: ExtractionPreferences
    ) -> [String] {
        var usedKeys: Set<String> = []
        var filenames: [String] = []
        filenames.reserveCapacity(tracks.count)

        for track in tracks {
            var filename = FilenameFormatter.trackFilename(
                baseName: baseName,
                track: track,
                preferences: preferences
            )
            var attempt = 1
            while !usedKeys.insert(collisionKey(filename)).inserted {
                let disambiguator = attempt == 1 ? "track\(track.id)" : "track\(track.id)_\(attempt)"
                filename = FilenameFormatter.trackFilename(
                    baseName: baseName,
                    track: track,
                    preferences: preferences,
                    disambiguator: disambiguator
                )
                attempt += 1
            }
            filenames.append(filename)
        }
        return filenames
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

    /// Copy-pasteable command line for zsh/bash (display and clipboard only; never executed).
    /// Every token outside the safe set `[A-Za-z0-9_@%+,./:-]` is wrapped in POSIX single quotes,
    /// with each embedded `'` written as `'\''`, so spaces, brackets, quotes, `$()`, backticks,
    /// semicolons, globs, `~`, leading `=`, newlines, and Unicode all paste as literal text.
    public static func shellEscapedCommand(executablePath: String, arguments: [String]) -> String {
        ([executablePath] + arguments).map(shellEscaped).joined(separator: " ")
    }

    private static func shellEscaped(_ token: String) -> String {
        if !token.isEmpty, token.unicodeScalars.allSatisfy(isShellSafe) {
            return token
        }
        // A combining mark can join the quote in one grapheme, but the shell still sees it.
        return "'" + token.replacingOccurrences(of: "'", with: "'\\''", options: .literal) + "'"
    }

    private static func isShellSafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "_", "@", "%", "+", ",", ".", "/", ":", "-":
            true
        default:
            false
        }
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

        for directory in resolved.requiredDirectories {
            try Self.createContainedDirectory(directory, within: normalizedOutDir)
        }
        // Inspect the final directory entry without following it. A dangling symlink
        // also passes fileExists and can redirect even a new auto-renamed output.
        for file in resolved.outputFiles {
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      attributes[.referenceCount] as? Int == 1 else {
                    throw MKVExtractRunnerError.unsafeOutputFile(path: file.path)
                }
            } catch CocoaError.fileReadNoSuchFile {
                continue
            }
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

    /// Creates `directory` (per-file subfolder, `Fonts/`) one level at a time below `root`, re-checking
    /// each level after creation so a pre-existing symlink (e.g. one planted by an archive next to the
    /// MKV) cannot redirect output outside `root`.
    private static func createContainedDirectory(_ directory: URL, within root: URL) throws {
        let rootComponents = root.standardizedFileURL.pathComponents
        let directoryComponents = directory.standardizedFileURL.pathComponents
        guard directoryComponents.starts(with: rootComponents) else {
            throw MKVExtractRunnerError.outputDirectoryEscapesContainment(path: directory.path)
        }

        let resolvedRoot = root.resolvingSymlinksInPath().path
        let rootPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        var current = root.standardizedFileURL
        for component in directoryComponents.dropFirst(rootComponents.count) {
            current = current.appendingPathComponent(component, isDirectory: true)
            try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
            let resolvedCurrent = current.resolvingSymlinksInPath().path
            guard resolvedCurrent.hasPrefix(rootPrefix) else {
                throw MKVExtractRunnerError.outputDirectoryEscapesContainment(path: current.path)
            }
        }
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
