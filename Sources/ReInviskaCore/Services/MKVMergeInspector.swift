import Foundation

public enum MKVMergeInspectorError: LocalizedError, Sendable {
    case processFailed(file: String, exitCode: Int32, details: String)
    case containerNotRecognized(file: String)
    case decodingFailed(file: String, message: String)
    case invalidFileURL(String)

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
        case .invalidFileURL(let description):
            return "Rejected non-local or invalid file path: \(description)"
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
    public static let maxInspectionOutputBytes: Int = 32 * 1024 * 1024

    private let identify: @Sendable (URL, String) async throws -> Data

    public init() {
        identify = Self.identifyFile
    }

    init(identify: @escaping @Sendable (URL, String) async throws -> Data) {
        self.identify = identify
    }

    private static func identifyFile(mkvmergeURL: URL, normalizedPath: String) async throws -> Data {
        let execution = try await ProcessRunner.runAndCapture(
            executableURL: mkvmergeURL,
            arguments: ["-J", normalizedPath],
            maxCaptureBytes: Self.maxInspectionOutputBytes
        )

        if execution.exitCode != 0 && execution.stdout.isEmpty {
            let errText = execution.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MKVMergeInspectorError.processFailed(
                file: URL(fileURLWithPath: normalizedPath).lastPathComponent,
                exitCode: execution.exitCode,
                details: errText
            )
        }

        return execution.stdout
    }

    /// Validates that `url` is a local `file://` URL and normalizes its path to a canonical
    /// absolute path beginning with `/` (preventing leading `-` flag or `@` option-file injection).
    public static func normalizedLocalPath(for url: URL) throws -> String {
        guard url.isFileURL else {
            throw MKVMergeInspectorError.invalidFileURL(url.absoluteString)
        }
        let normalized = URL(fileURLWithPath: url.path).standardizedFileURL.path
        guard normalized.hasPrefix("/"), !normalized.hasPrefix("-"), !normalized.hasPrefix("@") else {
            throw MKVMergeInspectorError.invalidFileURL(url.absoluteString)
        }
        return normalized
    }

    /// Pure JSON decoder for `mkvmerge -J` output.
    /// Pass `includeRawJSON: false` during batch inspection to avoid retaining multi-MB pretty JSON strings in memory.
    public static func decodeJSON(
        _ data: Data,
        fileURL: URL,
        autoExpand: Bool = true,
        hasCuesheet: Bool = false,
        includeRawJSON: Bool = true,
        canonicalPath: String? = nil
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
            let codecID = props?.codecID ?? ""
            let codecPrivateData = props?.codecPrivateData
            let vfwFourCC = CodecExtensionMapper.extractVFWFourCC(
                from: codecPrivateData,
                forCodecID: codecID
            )
            return MKVTrack(
                id: rawTrack.id,
                type: trackType,
                typeIndex: nextIndex,
                codec: rawTrack.codec ?? "",
                codecID: codecID,
                trackName: props?.trackName,
                language: props?.language,
                languageIETF: props?.languageIETF,
                isDefault: props?.defaultTrack ?? false,
                isForced: props?.forcedTrack ?? false,
                isHearingImpaired: props?.flagHearingImpaired ?? false,
                isCommentary: props?.flagCommentary ?? false,
                isOriginal: props?.flagOriginal ?? false,
                isVisualImpaired: props?.flagVisualImpaired ?? false,
                isTextDescriptions: props?.flagTextDescriptions ?? false,
                isEnabled: props?.enabledTrack ?? true,
                trackNumber: props?.number,
                uid: props?.uid,
                tagNumberOfBytes: props?.tagNumberOfBytes?.value,
                audioChannels: props?.audioChannels?.value,
                audioSamplingFrequency: props?.audioSamplingFrequency?.value,
                pixelDimensions: props?.pixelDimensions,
                defaultDuration: props?.defaultDuration?.value,
                tagBPS: props?.tagBPS?.value,
                tagDuration: props?.tagDuration,
                codecPrivateData: codecPrivateData,
                vfwFourCC: vfwFourCC,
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

        let prettyJSON = includeRawJSON ? Self.prettyPrintedJSON(from: data) : ""

        return MKVFile(
            url: fileURL,
            canonicalPath: canonicalPath,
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
    /// Avoids retaining pretty-printed JSON in memory; JSON is fetched on demand in `JSONInspectorSheet`.
    public func inspectFile(
        at fileURL: URL,
        mkvmergeURL: URL,
        mkvextractURL: URL?,
        preferences: ExtractionPreferences
    ) async throws -> MKVFile {
        let normalizedPath = try Self.normalizedLocalPath(for: fileURL)
        let canonical = fileURL.resolvingSymlinksInPath().standardizedFileURL.path

        let data = try await identify(mkvmergeURL, normalizedPath)
        var file = try Self.decodeJSON(
            data,
            fileURL: fileURL,
            autoExpand: preferences.autoExpandFiles,
            hasCuesheet: false,
            includeRawJSON: false,
            canonicalPath: canonical
        )

        if preferences.detectTagsAndCuesheets, file.hasChapters, let mkvextractURL {
            file.hasCuesheet = await probeCuesheet(at: fileURL, mkvextractURL: mkvextractURL)
        }

        return file
    }

    /// Fetches pretty-printed `mkvmerge -J` JSON on demand when the user opens "Show mkvmerge JSON".
    public func fetchPrettyJSON(
        for fileURL: URL,
        mkvmergeURL: URL
    ) async throws -> String {
        let normalizedPath = try Self.normalizedLocalPath(for: fileURL)
        let execution = try await ProcessRunner.runAndCapture(
            executableURL: mkvmergeURL,
            arguments: ["-J", normalizedPath],
            maxCaptureBytes: Self.maxInspectionOutputBytes
        )

        if execution.exitCode != 0 && execution.stdout.isEmpty {
            let errText = execution.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MKVMergeInspectorError.processFailed(
                file: fileURL.lastPathComponent,
                exitCode: execution.exitCode,
                details: errText
            )
        }

        if execution.stdoutTruncated {
            return String(decoding: execution.stdout, as: UTF8.self) + "\n\n// Output truncated at 32 MB."
        }

        return Self.prettyPrintedJSON(from: execution.stdout)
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
                if Task.isCancelled {
                    break
                }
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
        guard let normalizedPath = try? Self.normalizedLocalPath(for: fileURL) else {
            return false
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("reinviska-cuesheet-\(UUID().uuidString).cue")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            let result = try await ProcessRunner.runAndCapture(
                executableURL: mkvextractURL,
                arguments: [normalizedPath, "cuesheet", tempURL.standardizedFileURL.path],
                maxCaptureBytes: 1 * 1024 * 1024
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
        let flagHearingImpaired: Bool?
        let flagCommentary: Bool?
        let flagOriginal: Bool?
        let flagVisualImpaired: Bool?
        let flagTextDescriptions: Bool?
        let enabledTrack: Bool?
        let number: Int?
        let uid: UInt64?
        let tagNumberOfBytes: FlexibleInt64?
        let audioChannels: FlexibleInt?
        let audioSamplingFrequency: FlexibleInt?
        let pixelDimensions: String?
        let defaultDuration: FlexibleInt64?
        let tagBPS: FlexibleInt64?
        let tagDuration: String?
        let codecPrivateData: String?

        enum CodingKeys: String, CodingKey {
            case codecID = "codec_id"
            case trackName = "track_name"
            case language
            case languageIETF = "language_ietf"
            case defaultTrack = "default_track"
            case forcedTrack = "forced_track"
            case flagHearingImpaired = "flag_hearing_impaired"
            case flagCommentary = "flag_commentary"
            case flagOriginal = "flag_original"
            case flagVisualImpaired = "flag_visual_impaired"
            case flagTextDescriptions = "flag_text_descriptions"
            case enabledTrack = "enabled_track"
            case number
            case uid
            case tagNumberOfBytes = "tag_number_of_bytes"
            case audioChannels = "audio_channels"
            case audioSamplingFrequency = "audio_sampling_frequency"
            case pixelDimensions = "pixel_dimensions"
            case defaultDuration = "default_duration"
            case tagBPS = "tag_bps"
            case tagDuration = "tag_duration"
            case codecPrivateData = "codec_private_data"
        }
    }

    /// Defensively decodes numeric `mkvmerge -J` fields that may arrive as either JSON integers
    /// or decimal strings (e.g. `tag_number_of_bytes`, `tag_bps`, `default_duration`).
    private struct FlexibleInt64: Decodable {
        let value: Int64?

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self.value = nil
            } else if let intVal = try? container.decode(Int64.self) {
                self.value = intVal
            } else if let uintVal = try? container.decode(UInt64.self), uintVal <= UInt64(Int64.max) {
                self.value = Int64(uintVal)
            } else if let strVal = try? container.decode(String.self) {
                self.value = Int64(strVal.trimmingCharacters(in: .whitespacesAndNewlines))
            } else if let doubleVal = try? container.decode(Double.self), doubleVal.isFinite,
                      doubleVal >= Double(Int64.min), doubleVal < Double(Int64.max) {
                self.value = Int64(doubleVal.rounded())
            } else {
                self.value = nil
            }
        }
    }

    /// Defensively decodes integer `mkvmerge -J` properties (integers, finite numbers, or strings).
    private struct FlexibleInt: Decodable {
        let value: Int?

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self.value = nil
            } else if let intVal = try? container.decode(Int.self) {
                self.value = intVal
            } else if let doubleVal = try? container.decode(Double.self), doubleVal.isFinite,
                      doubleVal >= Double(Int.min), doubleVal <= Double(Int.max) {
                self.value = Int(doubleVal.rounded())
            } else if let strVal = try? container.decode(String.self) {
                self.value = Int(strVal.trimmingCharacters(in: .whitespacesAndNewlines))
            } else {
                self.value = nil
            }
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
