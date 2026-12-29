import Darwin
import Foundation
import os

public struct PlannedSubtitleConversion: Equatable, Sendable {
    public let argumentIndex: Int
    public let trackID: Int
    public let sourceExtension: String
    public let targetFormat: SubtitleConversionFormat
    public let destinationURL: URL

    public init(
        argumentIndex: Int,
        trackID: Int,
        sourceExtension: String,
        targetFormat: SubtitleConversionFormat,
        destinationURL: URL
    ) {
        self.argumentIndex = argumentIndex
        self.trackID = trackID
        self.sourceExtension = sourceExtension
        self.targetFormat = targetFormat
        self.destinationURL = destinationURL
    }
}

public struct PlannedChapterConversion: Equatable, Sendable {
    public let argumentIndex: Int
    public let targetFormat: ChapterExportFormat
    public let destinationURL: URL

    public init(
        argumentIndex: Int,
        targetFormat: ChapterExportFormat,
        destinationURL: URL
    ) {
        self.argumentIndex = argumentIndex
        self.targetFormat = targetFormat
        self.destinationURL = destinationURL
    }
}

public struct PlannedDeduplicatedFont: Equatable, Sendable {
    public let argumentIndex: Int
    public let attachment: MKVAttachment
    public let expectedDestinationURL: URL

    public init(
        argumentIndex: Int,
        attachment: MKVAttachment,
        expectedDestinationURL: URL
    ) {
        self.argumentIndex = argumentIndex
        self.attachment = attachment
        self.expectedDestinationURL = expectedDestinationURL
    }
}

struct PlannedStreamWrap: Equatable, Sendable {
    let track: MKVTrack
    let rawURL: URL
    let containerURL: URL
    let destinationURL: URL
    let timestampsURL: URL?
    var timestampsDestination: URL?
}

public struct ResolvedExtractionCommand: Equatable, Sendable {
    public let arguments: [String]
    public let outputFiles: [URL]
    public let companionOutputFiles: [URL]
    public let skippedFiles: [URL]
    public let requiresFontsSubfolder: Bool
    fileprivate(set) var streamWraps: [PlannedStreamWrap] = []
    public let subtitleConversions: [PlannedSubtitleConversion]
    public let chapterConversion: PlannedChapterConversion?
    public let deduplicatedFonts: [PlannedDeduplicatedFont]
    public let assSubtitleOutputs: [URL]
    public let extractedFontAttachments: [Int: URL]
    /// Number of output units that collided with an existing file on disk or a prior reserved batch path.
    public let collisionCount: Int

    /// All final destinations, including implicit companion files (e.g., VobSub `.idx`).
    public var allOutputFiles: [URL] {
        outputFiles + companionOutputFiles
    }

    public var hasWork: Bool {
        !outputFiles.isEmpty && arguments.count > 2
    }

    public var needsStaging: Bool {
        !streamWraps.isEmpty || !subtitleConversions.isEmpty || chapterConversion != nil || !deduplicatedFonts.isEmpty
    }

    /// Unique parent directories of `allOutputFiles`, parents before children, which `extract`
    /// creates before launching `mkvextract` (per-file subfolder, `Fonts/`).
    public var requiredDirectories: [URL] {
        let paths = Set(allOutputFiles.map { $0.deletingLastPathComponent().standardizedFileURL.path })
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
        companionOutputFiles: [URL] = [],
        skippedFiles: [URL],
        requiresFontsSubfolder: Bool,
        subtitleConversions: [PlannedSubtitleConversion] = [],
        chapterConversion: PlannedChapterConversion? = nil,
        deduplicatedFonts: [PlannedDeduplicatedFont] = [],
        assSubtitleOutputs: [URL] = [],
        extractedFontAttachments: [Int: URL] = [:],
        collisionCount: Int = 0
    ) {
        self.arguments = arguments
        self.outputFiles = outputFiles
        self.companionOutputFiles = companionOutputFiles
        self.skippedFiles = skippedFiles
        self.requiresFontsSubfolder = requiresFontsSubfolder
        self.subtitleConversions = subtitleConversions
        self.chapterConversion = chapterConversion
        self.deduplicatedFonts = deduplicatedFonts
        self.assSubtitleOutputs = assSubtitleOutputs
        self.extractedFontAttachments = extractedFontAttachments
        self.collisionCount = collisionCount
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

    /// Private staging folders in use, shared by copies of this runner so quitting can delete them.
    private let activeStagingDirectories = OSAllocatedUnfairLock(initialState: Set<URL>())

    public init() {}

    /// Deletes staging folders that running extractions cannot clean up because the app is quitting.
    /// Call after their child processes have been terminated.
    public func removeActiveStagingDirectories() {
        let directories = activeStagingDirectories.withLock { active in
            defer { active.removeAll() }
            return active
        }
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
    }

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
        var reservedPaths: Set<String> = []
        var nextAutoRenameCounter: [String: Int] = [:]
        return resolvePlan(
            plan,
            fileExists: fileExists,
            reservedPaths: &reservedPaths,
            nextAutoRenameCounter: &nextAutoRenameCounter
        )
    }

    /// Resolves a batch of extraction plans sequentially while sharing a single case-insensitive
    /// `reservedPaths` table so concurrent workers targeting the same output directory can never
    /// collide on or overwrite each other's outputs (including VobSub `.idx` companions and conversions).
    public static func resolveBatchPlans(
        _ plans: [ExtractionPlan],
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }
    ) -> [ResolvedExtractionCommand] {
        var reservedPaths = Set(plans.map { collisionKey($0.sourceURL.standardizedFileURL.path) })
        var nextAutoRenameCounter: [String: Int] = [:]
        return plans.map { plan in
            resolvePlan(
                plan,
                fileExists: fileExists,
                reservedPaths: &reservedPaths,
                nextAutoRenameCounter: &nextAutoRenameCounter
            )
        }
    }

    /// Resolves one `ExtractionPlan` while checking and updating a caller-owned `reservedPaths` set
    /// of case-insensitive output collision keys shared across a multi-file batch.
    public static func resolvePlan(
        _ plan: ExtractionPlan,
        fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
        reservedPaths: inout Set<String>
    ) -> ResolvedExtractionCommand {
        var nextAutoRenameCounter: [String: Int] = [:]
        return resolvePlan(
            plan,
            fileExists: fileExists,
            reservedPaths: &reservedPaths,
            nextAutoRenameCounter: &nextAutoRenameCounter
        )
    }

    private static func resolvePlan(
        _ plan: ExtractionPlan,
        fileExists: (URL) -> Bool,
        reservedPaths: inout Set<String>,
        nextAutoRenameCounter: inout [String: Int]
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

        // An attachment can carry the source's own name. Overwrite must not write into the file being read.
        reservedPaths.insert(collisionKey(sourcePath))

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
        let sharedFontsDir = rootOutDir.appendingPathComponent("Fonts", isDirectory: true).standardizedFileURL

        var args: [String] = [sourcePath, "--gui-mode"]
        var outputFiles: [URL] = []
        var companionOutputFiles: [URL] = []
        var skippedFiles: [URL] = []
        var collisionCount = 0
        var needsFontsFolder = false
        // Keep the staging directory on the output volume for atomic renames, even on external drives.
        var streamWraps: [PlannedStreamWrap] = []
        lazy var streamStage = rootOutDir.appendingPathComponent(".reinviska-stage-\(UUID())", isDirectory: true)
        var subtitleConversions: [PlannedSubtitleConversion] = []
        var chapterConversion: PlannedChapterConversion?
        var deduplicatedFonts: [PlannedDeduplicatedFont] = []
        var assSubtitleOutputs: [URL] = []
        var extractedFontAttachments: [Int: URL] = [:]

        func isContained(_ url: URL, in expectedDirectory: URL) -> Bool {
            let standardized = url.standardizedFileURL
            let name = standardized.lastPathComponent
            guard standardized.path.hasPrefix("/"),
                  !name.isEmpty,
                  name != ".",
                  name != "..",
                  !FilenameFormatter.hasLeadingDot(name),
                  !name.unicodeScalars.contains("/"),
                  !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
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

        /// Resolves a primary output together with any implicit companion outputs (e.g. VobSub `.sub` + `.idx`)
        /// as an atomic unit across both disk checks and APFS case-folded in-batch reservations.
        func resolveUnit(
            _ targetURL: URL,
            expectedDirectory: URL,
            companionExtensions: [String] = []
        ) -> (primary: URL, companions: [URL])? {
            let standardizedTarget = URL(fileURLWithPath: targetURL.path, isDirectory: false).standardizedFileURL
            let initialCompanions = Self.companionURLs(for: standardizedTarget, companionExtensions: companionExtensions)
            let initialUnit = [standardizedTarget] + initialCompanions
            guard initialUnit.allSatisfy({ isContained($0, in: expectedDirectory) }) else {
                return nil
            }

            let initialKeys = initialUnit.map { collisionKey($0.path) }
            let anyReserved = initialKeys.contains { reservedPaths.contains($0) }
            let anyExistsOnDisk = initialUnit.contains { fileExists($0) }

            if anyReserved || anyExistsOnDisk {
                collisionCount += 1
            }

            if behavior == .skip && (anyReserved || anyExistsOnDisk) {
                skippedFiles.append(standardizedTarget)
                return nil
            }

            // Overwrite applies to existing files on disk, never to another output (or companion) in this batch.
            if anyReserved || (behavior == .autoRename && anyExistsOnDisk) {
                let targetKey = collisionKey(standardizedTarget.path)
                let startCounter = max(nextAutoRenameCounter[targetKey] ?? 1, 1)
                let directory = standardizedTarget.deletingLastPathComponent()
                let ext = standardizedTarget.pathExtension
                let stem = standardizedTarget.deletingPathExtension().lastPathComponent

                var counter = startCounter
                let uniquePrimary: URL
                while true {
                    let candidateName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
                    let candidatePrimary = directory
                        .appendingPathComponent(candidateName, isDirectory: false)
                        .standardizedFileURL
                    let candidateUnit = [candidatePrimary]
                        + Self.companionURLs(for: candidatePrimary, companionExtensions: companionExtensions)
                    let taken = candidateUnit.contains { url in
                        reservedPaths.contains(collisionKey(url.path)) || fileExists(url)
                    }
                    if !taken {
                        uniquePrimary = candidatePrimary
                        nextAutoRenameCounter[targetKey] = counter + 1
                        break
                    }
                    counter += 1
                }
                let uniqueCompanions = Self.companionURLs(for: uniquePrimary, companionExtensions: companionExtensions)
                let finalUnit = [uniquePrimary] + uniqueCompanions
                guard finalUnit.allSatisfy({ isContained($0, in: expectedDirectory) }) else {
                    return nil
                }
                for url in finalUnit {
                    reservedPaths.insert(collisionKey(url.path))
                }
                return (uniquePrimary, uniqueCompanions)
            }

            for key in initialKeys {
                reservedPaths.insert(key)
            }
            return (standardizedTarget, initialCompanions)
        }

        func resolveTarget(_ targetURL: URL, expectedDirectory: URL) -> URL? {
            resolveUnit(targetURL, expectedDirectory: expectedDirectory)?.primary
        }

        let validTracks = plan.selectedTracks.filter { $0.id >= 0 }

        if !validTracks.isEmpty {
            var trackSpecs: [String] = []
            var pendingSubtitleConversions: [(localIndex: Int, trackID: Int, sourceExt: String, targetFormat: SubtitleConversionFormat, destinationURL: URL)] = []
            let trackFilenames = disambiguatedTrackFilenames(
                baseName: baseName,
                tracks: validTracks,
                preferences: plan.preferences
            )
            for (track, filename) in zip(validTracks, trackFilenames) {
                let mapping = CodecExtensionMapper.mapping(for: track)
                let convertedExt = SubtitleConverter.targetExtension(
                    for: track,
                    conversionFormat: plan.preferences.subtitleConversionFormat
                )
                let wrappedExt = StreamContainerWrapper.targetExtension(
                    forCodecID: track.codecID, enabled: plan.preferences.wrapRawStreamsInPlayableContainer
                )
                let effectiveExt = wrappedExt ?? convertedExt ?? mapping.fileExtension
                let targetURL = FilenameFormatter.containedOutputURL(
                    in: outDir,
                    fileName: filename,
                    fallbackFileName: "track_\(track.id).\(effectiveExt)"
                )
                if let resolved = resolveUnit(
                    targetURL,
                    expectedDirectory: outDir,
                    companionExtensions: mapping.companionExtensions
                ) {
                    outputFiles.append(resolved.primary)
                    companionOutputFiles.append(contentsOf: resolved.companions)
                    if let wrappedExt {
                        let stem = "stream_\(track.id)_\(streamWraps.count)"
                        let raw = streamStage.appendingPathComponent("\(stem).\(mapping.fileExtension)")
                        streamWraps.append(PlannedStreamWrap(
                            track: track, rawURL: raw,
                            containerURL: streamStage.appendingPathComponent("\(stem).\(wrappedExt)"),
                            destinationURL: resolved.primary,
                            timestampsURL: wrappedExt == "mp4" ? streamStage.appendingPathComponent("\(stem).timestamps.txt") : nil
                        ))
                        trackSpecs.append("\(track.id):\(raw.path)")
                        continue
                    }
                    // In mkvextract `tracks` mode, `--raw` applies only to the immediately following
                    // `TID:dest` spec, so emit it per unknown-fallback track without affecting known tracks.
                    if mapping.requiresRawMode {
                        trackSpecs.append("--raw")
                    }
                    let localSpecIndex = trackSpecs.count
                    trackSpecs.append("\(track.id):\(resolved.primary.path)")
                    if convertedExt != nil {
                        pendingSubtitleConversions.append((
                            localIndex: localSpecIndex,
                            trackID: track.id,
                            sourceExt: mapping.fileExtension,
                            targetFormat: plan.preferences.subtitleConversionFormat,
                            destinationURL: resolved.primary
                        ))
                    } else if track.type == .subtitles,
                              mapping.fileExtension == "ass" || mapping.fileExtension == "ssa" {
                        assSubtitleOutputs.append(resolved.primary)
                    }
                }
            }
            if !trackSpecs.isEmpty {
                let baseOffset = args.count + 1
                args.append("tracks")
                args.append(contentsOf: trackSpecs)
                for pending in pendingSubtitleConversions {
                    subtitleConversions.append(PlannedSubtitleConversion(
                        argumentIndex: baseOffset + pending.localIndex,
                        trackID: pending.trackID,
                        sourceExtension: pending.sourceExt,
                        targetFormat: pending.targetFormat,
                        destinationURL: pending.destinationURL
                    ))
                }
            }
        }

        // A video needs exactly one private timestamp file even when the public copy is skipped.
        var timecodeSpecs: [String] = []
        var timestampOutputs: [Int: URL] = [:]
        let wrappedVideoIDs = Set(streamWraps.filter { $0.timestampsURL != nil }.map { $0.track.id })
        if plan.extractTimecodes {
            for track in validTracks {
                let filename = FilenameFormatter.timecodesFilename(baseName: baseName, trackID: track.id)
                let targetURL = FilenameFormatter.containedOutputURL(
                    in: outDir,
                    fileName: filename,
                    fallbackFileName: "track_\(track.id)_timestamps.txt"
                )
                if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                    outputFiles.append(resolved)
                    if wrappedVideoIDs.contains(track.id) {
                        timestampOutputs[track.id] = resolved
                    } else {
                        timecodeSpecs.append("\(track.id):\(resolved.path)")
                    }
                }
            }
        }
        for index in streamWraps.indices {
            guard let timestamps = streamWraps[index].timestampsURL else { continue }
            let id = streamWraps[index].track.id
            streamWraps[index].timestampsDestination = timestampOutputs[id]
            timecodeSpecs.append("\(id):\(timestamps.path)")
        }
        if !timecodeSpecs.isEmpty {
            args.append("timestamps_v2")
            args.append(contentsOf: timecodeSpecs)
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
            let exportFormat = plan.preferences.chapterExportFormat
            let filename = FilenameFormatter.chaptersFilename(
                baseName: baseName,
                format: plan.preferences.chapterFormat,
                exportFormat: exportFormat
            )
            let fallbackExt = exportFormat != .xml
                ? ChapterConverter.fileExtension(for: exportFormat)
                : plan.preferences.chapterFormat.fileExtension
            let targetURL = FilenameFormatter.containedOutputURL(
                in: outDir,
                fileName: filename,
                fallbackFileName: "chapters.\(fallbackExt)"
            )
            if let resolved = resolveTarget(targetURL, expectedDirectory: outDir) {
                outputFiles.append(resolved)
                args.append("chapters")
                if exportFormat == .xml && plan.preferences.chapterFormat == .ogmSimple {
                    args.append("--simple")
                }
                let pathIndex = args.count
                args.append(resolved.path)
                if exportFormat != .xml {
                    chapterConversion = PlannedChapterConversion(
                        argumentIndex: pathIndex,
                        targetFormat: exportFormat,
                        destinationURL: resolved
                    )
                }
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
            var pendingDeduplicatedFonts: [(localIndex: Int, attachment: MKVAttachment, expectedDestinationURL: URL)] = []

            // Reserve shared Fonts/ destinations for deduplicated fonts first so non-font attachments never collide.
            let fontAttachmentIDsToDeduplicate: Set<Int> = plan.preferences.deduplicateBatchFonts
                ? Set(validAttachments.filter(FontDeduplicator.isFontAttachment).map(\.id))
                : []

            for attachment in validAttachments {
                if fontAttachmentIDsToDeduplicate.contains(attachment.id) {
                    let expectedTarget = FilenameFormatter.containedOutputURL(
                        in: sharedFontsDir,
                        fileName: FilenameFormatter.attachmentFilename(for: attachment),
                        fallbackFileName: "attachment_\(attachment.id)"
                    )
                    guard isContained(expectedTarget, in: sharedFontsDir) else { continue }
                    reservedPaths.insert(collisionKey(expectedTarget.path))
                    outputFiles.append(expectedTarget)
                    let localSpecIndex = attachmentSpecs.count
                    attachmentSpecs.append("\(attachment.id):\(expectedTarget.path)")
                    pendingDeduplicatedFonts.append((
                        localIndex: localSpecIndex,
                        attachment: attachment,
                        expectedDestinationURL: expectedTarget
                    ))
                    needsFontsFolder = true
                } else {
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
                        if FontDeduplicator.isFontAttachment(attachment) {
                            extractedFontAttachments[attachment.id] = resolved
                        }
                    }
                }
            }
            if !attachmentSpecs.isEmpty {
                let baseOffset = args.count + 1
                args.append("attachments")
                args.append(contentsOf: attachmentSpecs)
                for pending in pendingDeduplicatedFonts {
                    deduplicatedFonts.append(PlannedDeduplicatedFont(
                        argumentIndex: baseOffset + pending.localIndex,
                        attachment: pending.attachment,
                        expectedDestinationURL: pending.expectedDestinationURL
                    ))
                }
            }
        }

        if outputFiles.isEmpty {
            args.removeAll()
        }

        var command = ResolvedExtractionCommand(
            arguments: args,
            outputFiles: outputFiles,
            companionOutputFiles: companionOutputFiles,
            skippedFiles: skippedFiles,
            requiresFontsSubfolder: needsFontsFolder,
            subtitleConversions: subtitleConversions,
            chapterConversion: chapterConversion,
            deduplicatedFonts: deduplicatedFonts,
            assSubtitleOutputs: assSubtitleOutputs,
            extractedFontAttachments: extractedFontAttachments,
            collisionCount: collisionCount
        )
        command.streamWraps = streamWraps
        return command
    }

    /// Computes implicit companion output URLs (e.g., `X.idx` for `X.sub`) in the same directory as `primaryURL`.
    public static func companionURLs(for primaryURL: URL, companionExtensions: [String]) -> [URL] {
        guard !companionExtensions.isEmpty else { return [] }
        let standardized = URL(fileURLWithPath: primaryURL.path, isDirectory: false).standardizedFileURL
        let directory = standardized.deletingLastPathComponent()
        let stem = standardized.deletingPathExtension().lastPathComponent
        guard !stem.isEmpty else { return [] }
        return companionExtensions.map { ext in
            directory.appendingPathComponent("\(stem).\(ext)", isDirectory: false).standardizedFileURL
        }
    }

    // Case-insensitive APFS also equates names such as Straße and STRASSE; Swift String hashing
    // and equality also unify canonically equivalent NFC/NFD pairs (e.g. Café vs Cafe\u{0301}).
    private static func collisionKey(_ path: String) -> String {
        path.folding(options: .caseInsensitive, locale: nil)
    }

    /// Track filenames for `tracks` in order, none sharing a primary or companion name within this
    /// one invocation. A track whose primary or companion name is already taken (compared case-insensitively
    /// and canonically, as on default APFS) is renamed with a `track<id>` disambiguator, then
    /// `track<id>_2`, `track<id>_3`, …; the first track keeps the plain name, so the result depends
    /// only on the input order.
    static func disambiguatedTrackFilenames(
        baseName: String,
        tracks: [MKVTrack],
        preferences: ExtractionPreferences
    ) -> [String] {
        var usedKeys: Set<String> = []
        var filenames: [String] = []
        filenames.reserveCapacity(tracks.count)

        func unitKeys(for filename: String, companionExtensions: [String]) -> [String] {
            var keys = [collisionKey(filename)]
            guard !companionExtensions.isEmpty else { return keys }
            let stem = (filename as NSString).deletingPathExtension
            for ext in companionExtensions {
                keys.append(collisionKey("\(stem).\(ext)"))
            }
            return keys
        }

        for track in tracks {
            let companions = CodecExtensionMapper.mapping(for: track).companionExtensions
            var filename = FilenameFormatter.trackFilename(
                baseName: baseName,
                track: track,
                preferences: preferences
            )
            var candidateKeys = unitKeys(for: filename, companionExtensions: companions)
            var attempt = 1
            while candidateKeys.contains(where: { usedKeys.contains($0) }) {
                let disambiguator = attempt == 1 ? "track\(track.id)" : "track\(track.id)_\(attempt)"
                filename = FilenameFormatter.trackFilename(
                    baseName: baseName,
                    track: track,
                    preferences: preferences,
                    disambiguator: disambiguator
                )
                candidateKeys = unitKeys(for: filename, companionExtensions: companions)
                attempt += 1
            }
            for key in candidateKeys {
                usedKeys.insert(key)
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
    /// Callers can supply a pre-resolved `ResolvedExtractionCommand` to avoid redundant filesystem `stat()` calls and TOCTOU,
    /// plus an optional shared `FontDeduplicator` across files in a batch.
    public func extract(
        plan: ExtractionPlan,
        resolved preResolved: ResolvedExtractionCommand? = nil,
        mkvextractURL: URL,
        fontDeduplicator: FontDeduplicator? = nil,
        onMessage: @Sendable @escaping (MKVExtractGUIMessage) -> Void
    ) async throws -> ExtractionFileOutcome {
        try await extractDetailed(
            plan: plan,
            resolved: preResolved,
            mkvextractURL: mkvextractURL,
            fontDeduplicator: fontDeduplicator,
            onMessage: onMessage
        ).outcome
    }

    /// Executes a single-file extraction plan and runs Wave 2B post-processing (chapter export conversion,
    /// text subtitle conversion, SHA-256 batch font deduplication, and ASS missing-font analysis),
    /// returning both `ExtractionFileOutcome` and structured post-processing metadata.
    public func extractDetailed(
        plan: ExtractionPlan,
        resolved preResolved: ResolvedExtractionCommand? = nil,
        mkvextractURL: URL,
        fontDeduplicator: FontDeduplicator? = nil,
        onMessage: @Sendable @escaping (MKVExtractGUIMessage) -> Void
    ) async throws -> ExtractionFileResult {
        guard !plan.isEmpty else {
            return ExtractionFileResult(outcome: .succeeded)
        }

        let resolved = preResolved ?? Self.resolvePlan(plan)

        for skipped in resolved.skippedFiles {
            onMessage(.info("Skipped existing file: \(skipped.lastPathComponent)"))
        }

        guard resolved.hasWork else {
            onMessage(.progress(100))
            return ExtractionFileResult(outcome: .succeeded)
        }

        let normalizedOutDir = URL(fileURLWithPath: plan.outputDirectory.path, isDirectory: true).standardizedFileURL
        try FileManager.default.createDirectory(
            at: normalizedOutDir,
            withIntermediateDirectories: true
        )

        for directory in resolved.requiredDirectories {
            try Self.createContainedDirectory(directory, within: normalizedOutDir)
        }
        // Inspect every primary AND companion destination without following symlinks.
        // A dangling symlink also passes fileExists and can redirect even a new auto-renamed output.
        var seenCheckPaths: Set<String> = []
        var destinationsToCheck: [URL] = []
        for file in resolved.allOutputFiles {
            let standardized = file.standardizedFileURL
            if seenCheckPaths.insert(standardized.path).inserted {
                destinationsToCheck.append(standardized)
            }
        }
        // Defensively check companion destinations derived from primary output extensions too,
        // even if a caller supplied a manually constructed ResolvedExtractionCommand.
        for file in resolved.outputFiles {
            let companions = Self.companionURLs(
                for: file,
                companionExtensions: CodecExtensionMapper.companionExtensions(forExtension: file.pathExtension)
            )
            for companion in companions {
                if seenCheckPaths.insert(companion.path).inserted {
                    destinationsToCheck.append(companion)
                }
            }
        }

        for file in destinationsToCheck {
            try Self.verifySafeOutputFile(at: file)
        }

        // Only the private directory receives raw inputs for post-processing.
        var executionArguments = resolved.arguments
        var stagingDirectory: URL?
        var stagedSubtitles: [(conversion: PlannedSubtitleConversion, stagedURL: URL)] = []
        var stagedChapter: (conversion: PlannedChapterConversion, stagedURL: URL)?
        var stagedFonts: [(planned: PlannedDeduplicatedFont, stagedURL: URL)] = []

        if resolved.needsStaging {
            let streamStage = resolved.streamWraps.first?.rawURL.deletingLastPathComponent()
            let stageDir = streamStage ?? FileManager.default.temporaryDirectory
                .appendingPathComponent("reinviska-stage-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: stageDir,
                withIntermediateDirectories: streamStage == nil,
                attributes: [.posixPermissions: 0o700]
            )
            stagingDirectory = stageDir
            activeStagingDirectories.withLock { _ = $0.insert(stageDir) }

            for sub in resolved.subtitleConversions {
                let stagedURL = stageDir.appendingPathComponent("track_\(sub.trackID).\(sub.sourceExtension)")
                if sub.argumentIndex < executionArguments.count {
                    executionArguments[sub.argumentIndex] = "\(sub.trackID):\(stagedURL.path)"
                }
                stagedSubtitles.append((sub, stagedURL))
            }

            if let chap = resolved.chapterConversion {
                let stagedURL = stageDir.appendingPathComponent("chapters.xml")
                if chap.argumentIndex < executionArguments.count {
                    executionArguments[chap.argumentIndex] = stagedURL.path
                }
                stagedChapter = (chap, stagedURL)
            }

            for font in resolved.deduplicatedFonts {
                let safeName = FilenameFormatter.attachmentFilename(for: font.attachment)
                let stagedURL = stageDir.appendingPathComponent("att_\(font.attachment.id)_\(safeName)")
                if font.argumentIndex < executionArguments.count {
                    executionArguments[font.argumentIndex] = "\(font.attachment.id):\(stagedURL.path)"
                }
                stagedFonts.append((font, stagedURL))
            }
        }

        defer {
            if let stagingDirectory {
                try? FileManager.default.removeItem(at: stagingDirectory)
                activeStagingDirectories.withLock { _ = $0.remove(stagingDirectory) }
            }
        }

        let diagnostics = OSAllocatedUnfairLock(initialState: Diagnostics())

        let result = try await ProcessRunner.runStreaming(
            executableURL: mkvextractURL,
            arguments: executionArguments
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
        var warnings = collected.finalizedWarnings()
        var errors = collected.finalizedErrors()

        if result.wasCancelled {
            return ExtractionFileResult(outcome: .cancelled)
        }
        guard result.exitCode == 0 || result.exitCode == 1 else {
            return ExtractionFileResult(
                outcome: Self.evaluateOutcome(
                    exitCode: result.exitCode,
                    wasCancelled: false,
                    warnings: warnings,
                    errors: errors
                )
            )
        }

        let fm = FileManager.default
        var deduplicatedFontsCount = 0
        var convertedOutputsCount = 0
        var effectiveFontURLs: [URL] = []
        var inspectedFontAttachmentIDs: Set<Int> = []

        for wrap in resolved.streamWraps {
            do {
                try Task.checkCancellation()
                try Self.verifySafeOutputFile(at: wrap.rawURL)
                if let timestamps = wrap.timestampsURL {
                    try Self.verifySafeOutputFile(at: timestamps)
                }
                try await StreamContainerWrapper.wrap(
                    source: wrap.rawURL, timestamps: wrap.timestampsURL,
                    defaultDuration: wrap.track.defaultDuration, output: wrap.containerURL
                )
                try Self.publish(wrap.containerURL, to: wrap.destinationURL, within: normalizedOutDir,
                                 behavior: plan.preferences.existingFileBehavior)
                convertedOutputsCount += 1
                onMessage(.info("Wrapped track \(wrap.track.id) without re-encoding: \(wrap.destinationURL.lastPathComponent)"))
                if let timestamps = wrap.timestampsURL, let destination = wrap.timestampsDestination {
                    try Self.publish(timestamps, to: destination, within: normalizedOutDir,
                                     behavior: plan.preferences.existingFileBehavior)
                }
            } catch is CancellationError {
                return ExtractionFileResult(outcome: .cancelled, convertedOutputsCount: convertedOutputsCount)
            } catch let securityError as MKVExtractRunnerError {
                throw securityError
            } catch {
                let message = "Wrapping track \(wrap.track.id) failed: \(error.localizedDescription)"
                errors.append(message)
                onMessage(.error(message))
            }
        }

        // 1. Convert staged Matroska XML chapters into the requested ChapterExportFormat.
        if let (chap, stagedURL) = stagedChapter, fm.fileExists(atPath: stagedURL.path) {
            do {
                let xmlData = try Data(contentsOf: stagedURL)
                let converted = try ChapterConverter.convert(
                    xmlData: xmlData,
                    to: chap.targetFormat,
                    sourceFileName: plan.sourceURL.lastPathComponent
                )
                try Self.writeConvertedTextSafely(converted, to: chap.destinationURL)
                convertedOutputsCount += 1
                onMessage(.info("Converted chapters (\(chap.targetFormat.displayName)): \(chap.destinationURL.lastPathComponent)"))
            } catch let securityError as MKVExtractRunnerError {
                throw securityError
            } catch {
                let msg = "Chapter conversion failed: \(error.localizedDescription)"
                errors.append(msg)
                onMessage(.error(msg))
            }
        }

        // 2. Convert staged text subtitles into the requested SubtitleConversionFormat.
        for (sub, stagedURL) in stagedSubtitles where fm.fileExists(atPath: stagedURL.path) {
            do {
                guard let sourceFormat = SubtitleSourceFormat(fileExtension: sub.sourceExtension) else {
                    throw SubtitleConverterError.unsupportedSourceFormat(sub.sourceExtension)
                }
                let rawData = try Data(contentsOf: stagedURL)
                let converted = SubtitleConverter.convert(
                    data: rawData,
                    from: sourceFormat,
                    to: sub.targetFormat
                )
                try Self.writeConvertedTextSafely(converted, to: sub.destinationURL)
                convertedOutputsCount += 1
                let targetExt = sub.targetFormat.fileExtension ?? sub.sourceExtension
                onMessage(.info("Converted track \(sub.trackID) (.\(sub.sourceExtension) → .\(targetExt)): \(sub.destinationURL.lastPathComponent)"))
            } catch let securityError as MKVExtractRunnerError {
                throw securityError
            } catch {
                let msg = "Subtitle conversion failed for track \(sub.trackID): \(error.localizedDescription)"
                errors.append(msg)
                onMessage(.error(msg))
            }
        }

        // 3. Commit staged font attachments via SHA-256 FontDeduplicator into shared <outputDir>/Fonts/.
        if !stagedFonts.isEmpty {
            let activeDeduplicator = fontDeduplicator ?? FontDeduplicator()
            for (planned, stagedURL) in stagedFonts where fm.fileExists(atPath: stagedURL.path) {
                let disposition = try await activeDeduplicator.commitStagedFont(
                    stagedURL: stagedURL,
                    attachment: planned.attachment,
                    batchOutputBase: normalizedOutDir,
                    collisionBehavior: plan.preferences.existingFileBehavior
                )
                switch disposition {
                case .kept(_, let destinationURL):
                    effectiveFontURLs.append(destinationURL)
                    inspectedFontAttachmentIDs.insert(planned.attachment.id)
                case .deduplicated(_, let existingURL):
                    deduplicatedFontsCount += 1
                    effectiveFontURLs.append(existingURL)
                    inspectedFontAttachmentIDs.insert(planned.attachment.id)
                    onMessage(.info("Deduplicated font \(planned.attachment.fileName) (matches \(existingURL.lastPathComponent))"))
                case .skipped(_, let existingURL):
                    onMessage(.info("Skipped colliding font \(planned.attachment.fileName) (existing \(existingURL.lastPathComponent) has different bytes)"))
                }
            }
        }

        // Collect directly extracted (non-deduplicated) font files for ASS missing-font inspection.
        for (attachmentID, url) in resolved.extractedFontAttachments where fm.fileExists(atPath: url.path) {
            effectiveFontURLs.append(url)
            inspectedFontAttachmentIDs.insert(attachmentID)
        }

        // 4. Analyze extracted ASS / SSA subtitles for missing fonts when enabled.
        var missingFonts: [String] = []
        if plan.preferences.checkMissingASSFonts && !resolved.assSubtitleOutputs.isEmpty {
            let existingASSURLs = resolved.assSubtitleOutputs.filter { fm.fileExists(atPath: $0.path) }
            if !existingASSURLs.isEmpty {
                let metadataAttachments = plan.allAttachments.isEmpty ? plan.selectedAttachments : plan.allAttachments
                let fallbackFontFilenames = metadataAttachments
                    .filter { FontDeduplicator.isFontAttachment($0) && !inspectedFontAttachmentIDs.contains($0.id) }
                    .map(\.fileName)
                let availableFonts = ASSFontAnalyzer.attachedFontNames(
                    fromAttachmentURLs: effectiveFontURLs,
                    fallbackFilenames: fallbackFontFilenames
                )
                do {
                    missingFonts = try ASSFontAnalyzer.missingFontNames(
                        forAssURLs: existingASSURLs,
                        availableFontNames: availableFonts
                    )
                    if !missingFonts.isEmpty {
                        let warningText = "Missing ASS font(s) not found in attachments: \(missingFonts.joined(separator: ", "))"
                        warnings.append(warningText)
                        onMessage(.warning(warningText))
                    }
                } catch {
                    let warningText = "Could not analyze ASS font usage: \(error.localizedDescription)"
                    warnings.append(warningText)
                    onMessage(.warning(warningText))
                }
            }
        }

        let outcome: ExtractionFileOutcome
        if !errors.isEmpty {
            outcome = .failed(exitCode: result.exitCode == 0 ? 2 : result.exitCode, errors: errors)
        } else {
            outcome = Self.evaluateOutcome(
                exitCode: result.exitCode,
                wasCancelled: false,
                warnings: warnings,
                errors: errors
            )
        }

        return ExtractionFileResult(
            outcome: outcome,
            missingFonts: missingFonts,
            deduplicatedFontsCount: deduplicatedFontsCount,
            convertedOutputsCount: convertedOutputsCount
        )
    }

    private static func publish(
        _ staged: URL, to destination: URL, within root: URL, behavior: ExistingFileBehavior
    ) throws {
        try createContainedDirectory(destination.deletingLastPathComponent(), within: root)
        try verifySafeOutputFile(at: staged)
        try verifySafeOutputFile(at: destination)
        try Task.checkCancellation()
        if behavior == .overwrite {
            guard rename(staged.path, destination.path) == 0 else { throw currentPOSIXError() }
        } else {
            try moveWithoutReplacing(staged, to: destination)
        }
    }

    /// Moves `source` without clobbering a file that appeared after Skip / Auto-rename reserved the name.
    /// exFAT, FAT and some network volumes reject `RENAME_EXCL`. There an exclusively created placeholder
    /// claims the name, so the plain rename can only replace that placeholder.
    internal static func moveWithoutReplacing(
        _ source: URL,
        to destination: URL,
        exclusiveRename: (String, String) -> Int32 = { renamex_np($0, $1, UInt32(RENAME_EXCL)) }
    ) throws {
        if exclusiveRename(source.path, destination.path) == 0 { return }
        guard errno == ENOTSUP else { throw currentPOSIXError() }

        let placeholder = open(destination.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard placeholder >= 0 else { throw currentPOSIXError() }
        close(placeholder)
        guard rename(source.path, destination.path) == 0 else {
            let error = currentPOSIXError()
            unlink(destination.path)
            throw error
        }
    }

    private static func currentPOSIXError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static func verifySafeOutputFile(at url: URL) throws {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  attributes[.referenceCount] as? Int == 1 else {
                throw MKVExtractRunnerError.unsafeOutputFile(path: url.path)
            }
        } catch CocoaError.fileReadNoSuchFile {
            return
        }
    }

    private static func writeConvertedTextSafely(_ text: String, to destinationURL: URL) throws {
        let standardized = destinationURL.standardizedFileURL
        try verifySafeOutputFile(at: standardized)
        try Data(text.utf8).write(to: standardized, options: [.atomic])
    }

    /// Creates `directory` (per-file subfolder, `Fonts/`) one level at a time below `root`, re-checking
    /// each level after creation so a pre-existing symlink (e.g. one planted by an archive next to the
    /// MKV) cannot redirect output outside `root`.
    private static func createContainedDirectory(_ directory: URL, within root: URL) throws {
        try FontDeduplicator.createContainedDirectory(directory, within: root)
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
