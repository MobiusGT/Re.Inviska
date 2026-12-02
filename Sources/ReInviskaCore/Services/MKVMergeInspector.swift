import Foundation

public enum MKVMergeInspectorError: LocalizedError, Sendable {
    case processFailed(file: String, exitCode: Int32, details: String)
    case containerNotRecognized(file: String)
    case decodingFailed(file: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .processFailed(let file, let exitCode, let details):
            if details.isEmpty {
                return "mkvmerge failed for \(file) (exit code \(exitCode))."
            }
            return "mkvmerge failed for \(file) (exit code \(exitCode)): \(details)"
        case .containerNotRecognized(let file):
            return "\(file) is not a recognized Matroska/WebM container."
        case .decodingFailed(let file, let message):
            return "Could not decode mkvmerge JSON for \(file): \(message)"
        }
    }
}

public struct MKVMergeInspectionOutcome: Sendable {
    public let url: URL
    public let result: Result<MKVFile, Error>

    public init(url: URL, result: Result<MKVFile, Error>) {
        self.url = url
        self.result = result
    }
}

public struct MKVMergeInspector: Sendable {
    public init() {}

    /// Pure JSON decoder for `mkvmerge -J` output.
    public static func decodeJSON(
        _ data: Data,
        fileURL: URL,
        autoExpand: Bool = true,
        hasCuesheet: Bool = false
    ) throws -> MKVFile {
        let dto: RawMKVMergeOutput
        do {
            dto = try JSONDecoder().decode(RawMKVMergeOutput.self, from: data)
        } catch {
            throw MKVMergeInspectorError.decodingFailed(
                file: fileURL.lastPathComponent,
                message: error.localizedDescription
            )
        }

        if let recognized = dto.container?.recognized, !recognized {
            throw MKVMergeInspectorError.containerNotRecognized(file: fileURL.lastPathComponent)
        }

        if let errors = dto.errors, !errors.isEmpty, (dto.tracks?.isEmpty ?? true) {
            throw MKVMergeInspectorError.processFailed(
                file: fileURL.lastPathComponent,
                exitCode: 2,
                details: errors.joined(separator: "; ")
            )
        }

        var typeCounters: [MKVTrackType: Int] = [:]
        let tracks: [MKVTrack] = (dto.tracks ?? []).map { rawTrack in
            let trackType = MKVTrackType(rawType: rawTrack.type ?? "")
            let nextIndex = (typeCounters[trackType] ?? 0) + 1
            typeCounters[trackType] = nextIndex

            let props = rawTrack.properties
            return MKVTrack(
                id: rawTrack.id,
                type: trackType,
                typeIndex: nextIndex,
                codec: rawTrack.codec ?? "",
                codecID: props?.codecID ?? "",
                trackName: props?.trackName,
                language: props?.language,
                languageIETF: props?.languageIETF,
                isDefault: props?.defaultTrack ?? false,
                isForced: props?.forcedTrack ?? false,
                number: props?.number,
                uid: props?.uid,
                isSelected: false
            )
        }

        let chaptersCount = (dto.chapters ?? []).reduce(0) { $0 + max($1.numEntries ?? 0, 0) }
        let globalTagsCount = (dto.globalTags ?? []).reduce(0) { $0 + max($1.numEntries ?? 0, 0) }
        let trackTagsCount = (dto.trackTags ?? []).reduce(0) { $0 + max($1.numEntries ?? 0, 0) }
        let hasTags = (globalTagsCount + trackTagsCount) > 0

        let attachments: [MKVAttachment] = (dto.attachments ?? []).map { rawAttachment in
            MKVAttachment(
                id: rawAttachment.id,
                fileName: rawAttachment.fileName ?? "attachment_\(rawAttachment.id)",
                contentType: rawAttachment.contentType,
                size: rawAttachment.size,
                description: rawAttachment.description,
                isSelected: false
            )
        }

        let prettyJSON = Self.prettyPrintedJSON(from: data)

        return MKVFile(
            url: fileURL,
            tracks: tracks,
            chaptersCount: chaptersCount,
            hasTags: hasTags,
            hasCuesheet: hasCuesheet,
            attachments: attachments,
            rawJSON: prettyJSON,
            isExpanded: autoExpand,
            isAttachmentsExpanded: false
        )
    }

    /// Inspects a single MKV/WebM file using `mkvmerge -J <path>` (direct argv, never a shell).
    public func inspectFile(
        at fileURL: URL,
        mkvmergeURL: URL,
        mkvextractURL: URL?,
        preferences: ExtractionPreferences
    ) async throws -> MKVFile {
        let execution = try await ProcessRunner.runAndCapture(
            executableURL: mkvmergeURL,
            arguments: ["-J", fileURL.path]
        )

        if execution.exitCode != 0 && execution.stdout.isEmpty {
            let errText = execution.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MKVMergeInspectorError.processFailed(
                file: fileURL.lastPathComponent,
                exitCode: execution.exitCode,
                details: errText
            )
        }

        var file = try Self.decodeJSON(
            execution.stdout,
            fileURL: fileURL,
            autoExpand: preferences.autoExpandFiles,
            hasCuesheet: false
        )

        if preferences.detectTagsAndCuesheets, file.hasChapters, let mkvextractURL {
            file.hasCuesheet = await probeCuesheet(at: fileURL, mkvextractURL: mkvextractURL)
        }

        return file
    }

    /// Inspects multiple files with bounded concurrency (default max 4 concurrent `mkvmerge -J` processes).
    public func inspectFiles(
        _ urls: [URL],
        mkvmergeURL: URL,
        mkvextractURL: URL?,
        preferences: ExtractionPreferences,
        maxConcurrent: Int = 4
    ) async -> [MKVMergeInspectionOutcome] {
        guard !urls.isEmpty else { return [] }
        let limit = max(1, maxConcurrent)

        return await withTaskGroup(of: MKVMergeInspectionOutcome.self) { group in
            var iterator = urls.makeIterator()
            var outcomes: [MKVMergeInspectionOutcome] = []
            outcomes.reserveCapacity(urls.count)

            for _ in 0..<min(limit, urls.count) {
                if let url = iterator.next() {
                    group.addTask {
                        do {
                            let file = try await self.inspectFile(
                                at: url,
                                mkvmergeURL: mkvmergeURL,
                                mkvextractURL: mkvextractURL,
                                preferences: preferences
                            )
                            return MKVMergeInspectionOutcome(url: url, result: .success(file))
                        } catch {
                            return MKVMergeInspectionOutcome(url: url, result: .failure(error))
                        }
                    }
                }
            }

            while let outcome = await group.next() {
                outcomes.append(outcome)
                if let nextURL = iterator.next() {
                    group.addTask {
                        do {
                            let file = try await self.inspectFile(
                                at: nextURL,
                                mkvmergeURL: mkvmergeURL,
                                mkvextractURL: mkvextractURL,
                                preferences: preferences
                            )
                            return MKVMergeInspectionOutcome(url: nextURL, result: .success(file))
                        } catch {
                            return MKVMergeInspectionOutcome(url: nextURL, result: .failure(error))
                        }
                    }
                }
            }

            return outcomes
        }
    }

    /// Probes whether `mkvextract <file> cuesheet` succeeds and writes a non-empty cue sheet.
    public func probeCuesheet(at fileURL: URL, mkvextractURL: URL) async -> Bool {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-cuesheet-\(UUID().uuidString).cue")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            let result = try await ProcessRunner.runAndCapture(
                executableURL: mkvextractURL,
                arguments: [fileURL.path, "cuesheet", tempURL.path]
            )
            guard result.exitCode == 0 else { return false }
            let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            return size > 0
        } catch {
            return false
        }
    }

    private static func prettyPrintedJSON(from data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data),
           let prettyData = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: prettyData, encoding: .utf8) {
            return text
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Private JSON DTOs

    private struct RawMKVMergeOutput: Decodable {
        let container: RawContainer?
        let tracks: [RawTrack]?
        let chapters: [RawCountEntry]?
        let globalTags: [RawCountEntry]?
        let trackTags: [RawTrackTagEntry]?
        let attachments: [RawAttachment]?
        let errors: [String]?
        let warnings: [String]?

        enum CodingKeys: String, CodingKey {
            case container
            case tracks
            case chapters
            case globalTags = "global_tags"
            case trackTags = "track_tags"
            case attachments
            case errors
            case warnings
        }
    }

    private struct RawContainer: Decodable {
        let recognized: Bool?
        let supported: Bool?
        let type: String?
    }

    private struct RawTrack: Decodable {
        let id: Int
        let type: String?
        let codec: String?
        let properties: RawTrackProperties?
    }

    private struct RawTrackProperties: Decodable {
        let codecID: String?
        let trackName: String?
        let language: String?
        let languageIETF: String?
        let defaultTrack: Bool?
        let forcedTrack: Bool?
        let number: Int?
        let uid: UInt64?

        enum CodingKeys: String, CodingKey {
            case codecID = "codec_id"
            case trackName = "track_name"
            case language
            case languageIETF = "language_ietf"
            case defaultTrack = "default_track"
            case forcedTrack = "forced_track"
            case number
            case uid
        }
    }

    private struct RawCountEntry: Decodable {
        let numEntries: Int?

        enum CodingKeys: String, CodingKey {
            case numEntries = "num_entries"
        }
    }

    private struct RawTrackTagEntry: Decodable {
        let numEntries: Int?
        let trackID: Int?

        enum CodingKeys: String, CodingKey {
            case numEntries = "num_entries"
            case trackID = "track_id"
        }
    }

    private struct RawAttachment: Decodable {
        let id: Int
        let fileName: String?
        let contentType: String?
        let size: Int64?
        let description: String?

        enum CodingKeys: String, CodingKey {
            case id
            case fileName = "file_name"
            case contentType = "content_type"
            case size
            case description
        }
    }
}
