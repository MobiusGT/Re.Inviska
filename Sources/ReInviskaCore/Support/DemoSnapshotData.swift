import Foundation

/// Launch options for the deterministic demo / snapshot mode used to render README screenshots.
///
/// - `--demo-mode`: replace the live view model with `DemoSnapshotData.makeDemoViewModel()`.
/// - `--demo-settings[=<tab>]` (only with `--demo-mode`): also open Settings on launch, at
///   `preferences` (default) or `commandLineTools` (`SettingsTab` raw values).
/// - `--demo-scroll-bottom` (only with `--demo-mode`): show the bottom of Preferences.
/// - `--demo-modern-progress` / `--demo-header-editor`: preview the tray or editor without running tools.
/// - `--demo-log`: open the short, offline extraction log.
public struct DemoLaunchOptions: Equatable, Sendable {
    public static let demoModeArgument = "--demo-mode"
    public static let demoSettingsArgument = "--demo-settings"
    public static let demoScrollBottomArgument = "--demo-scroll-bottom"

    public let isDemoMode: Bool
    /// Settings tab to open on launch; always `nil` outside demo mode.
    public let settingsTab: SettingsTab?
    public let scrollSettingsToBottom: Bool
    public let showModernProgress: Bool
    public let showHeaderEditor: Bool
    public let showLog: Bool

    public init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        let isDemoMode = arguments.contains(Self.demoModeArgument)
        var tab: SettingsTab?
        if isDemoMode {
            for argument in arguments {
                if argument == Self.demoSettingsArgument {
                    tab = .preferences
                } else if argument.hasPrefix(Self.demoSettingsArgument + "=") {
                    let value = argument.dropFirst(Self.demoSettingsArgument.count + 1)
                    tab = SettingsTab(rawValue: String(value)) ?? .preferences
                }
            }
        }
        self.isDemoMode = isDemoMode
        self.settingsTab = tab
        showHeaderEditor = isDemoMode && tab == nil && arguments.contains("--demo-header-editor")
        showLog = isDemoMode && tab == nil && !showHeaderEditor && arguments.contains("--demo-log")
        showModernProgress = isDemoMode && tab == nil && !showHeaderEditor && !showLog && arguments.contains("--demo-modern-progress")
        self.scrollSettingsToBottom = isDemoMode && arguments.contains(Self.demoScrollBottomArgument)
    }
}

/// Deterministic, offline fixture for `--demo-mode`: four generic sample files (no copyrighted titles),
/// tilde-abbreviated paths only, mocked App-Managed MKVToolNix v104.0, dark appearance with the teal
/// accent, and a pre-checked selection that fills all Batch Extract sections.
///
/// Building it makes no network calls, spawns no processes, and neither reads nor writes the user's
/// files or preferences (`UserDefaults` is in-memory). Paths are display-only `file:~/…` URLs.
public enum DemoSnapshotData {
    public static let appVersion = "1.2.0"
    public static let toolVersion = "104.0.0"
    public static let sourceDirectoryPath = "~/Movies/Samples"
    public static let outputDirectoryPath = "~/Movies/Extracted"
    public static let managedToolsDirectoryPath = "~/Library/Application Support/ReInviska/MKVToolNix.app/Contents/MacOS"
    /// Named suite backing the in-memory `UserDefaults`; nothing is ever written to it.
    static let userDefaultsSuiteName = "com.mobiusgt.reinviska.demo-snapshot"
    /// Fixed clock for the view model, so stored check dates never depend on when the demo ran.
    public static let referenceDate = Date(timeIntervalSince1970: 1_796_083_200) // 2026-12-01T00:00:00Z

    /// Builds the fully seeded demo view model. The launch-time app update check (run by the main
    /// window's startup task) is answered by an offline stub reporting `appVersion` as the latest release.
    @MainActor
    public static func makeDemoViewModel(menuState: MenuState = MenuState()) -> AppViewModel {
        let model = AppViewModel(
            userDefaults: InMemoryUserDefaults.make(),
            menuState: menuState,
            appUpdateService: AppUpdateService(currentVersion: appVersion, transport: DemoReleaseTransport()),
            now: { referenceDate }
        )
        model.enterDemoSnapshotMode()
        model.toolDiscovery = toolDiscovery
        model.latestOfficialVersion = toolVersion
        model.preferences = preferences
        model.outputDirectoryPath = outputDirectoryPath

        let files = makeFiles()
        model.files = files
        if let first = files.first {
            model.selectedFileIDs = [first.id]
        }
        model.logs = [
            LogEntry(id: fixedID(20), timestamp: referenceDate, level: .info, message: "Loaded 4 sample files."),
            LogEntry(id: fixedID(21), timestamp: referenceDate, level: .info, message: "Ready to extract selected tracks and attachments.")
        ]
        return model
    }

    /// Show media-server naming and a saved preset without changing first-launch defaults.
    public static var preferences: ExtractionPreferences {
        var preferences = ExtractionPreferences()
        preferences.appearance = .dark
        preferences.accentColor = .teal
        preferences.filenameStyle = .mediaServer
        preferences.languageCodeFormat = .iso639_1
        preferences.includeSDHTag = true
        preferences.includeCommentaryTag = true
        preferences.progressBarStyle = .modern
        preferences.savedSelectionPresets = [
            SelectionPreset(id: fixedID(10), name: "English subtitles and fonts",
                            rules: [SelectionRule(trackType: .subtitles, language: "en")], selectAttachments: true)
        ]
        return preferences
    }

    public static var toolDiscovery: ToolDiscoveryResult {
        ToolDiscoveryResult(
            mkvmergeURL: displayFileURL("\(managedToolsDirectoryPath)/mkvmerge"),
            mkvextractURL: displayFileURL("\(managedToolsDirectoryPath)/mkvextract"),
            mkvpropeditURL: displayFileURL("\(managedToolsDirectoryPath)/mkvpropedit"),
            source: .appManaged,
            installedVersion: toolVersion,
            mkvmergeVersionLine: "mkvmerge v\(toolVersion) ('Demo Snapshot') 64-bit",
            mkvextractVersionLine: "mkvextract v\(toolVersion) ('Demo Snapshot') 64-bit",
            homebrewAvailable: false
        )
    }

    /// The four sample files, with fixed IDs and check states. Track IDs shift between files
    /// (the `.mka` has no video track), so Batch Extract shows mixed and partial states.
    public static func makeFiles() -> [MKVFile] {
        [
            makeFile(
                index: 1,
                fileName: "Sample_Feature_4K_HDR.mkv",
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "HEVC/H.265/MPEG-H", codecID: "V_MPEGH/ISO/HEVC",
                             trackName: "HDR10", language: "und", isDefault: true, trackNumber: 1,
                             pixelDimensions: "3840x2160", defaultDuration: 41_708_333, tagBPS: 42_000_000),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "TrueHD Atmos", codecID: "A_TRUEHD",
                             trackName: "Surround mix", language: "eng", languageIETF: "en", isDefault: true, isOriginal: true,
                             trackNumber: 2, tagNumberOfBytes: 850_000_000, audioChannels: 8, audioSamplingFrequency: 48_000, isSelected: true),
                    MKVTrack(id: 2, type: .audio, typeIndex: 2, codec: "E-AC-3", codecID: "A_EAC3",
                             trackName: "Studio notes", language: "jpn", languageIETF: "ja", isCommentary: true,
                             trackNumber: 3, audioChannels: 2, audioSamplingFrequency: 48_000, tagBPS: 192_000),
                    MKVTrack(id: 3, type: .subtitles, typeIndex: 1, codec: "SubRip/SRT", codecID: "S_TEXT/UTF8",
                             trackName: "Full captions", language: "eng", languageIETF: "en", isDefault: true, isHearingImpaired: true,
                             trackNumber: 4, tagNumberOfBytes: 96_000, isSelected: true),
                    MKVTrack(id: 4, type: .subtitles, typeIndex: 2, codec: "HDMV PGS", codecID: "S_HDMV/PGS",
                             trackName: "Signs", language: "eng", languageIETF: "en", isForced: true,
                             trackNumber: 5, tagNumberOfBytes: 5_000_000, isSelected: true)
                ],
                chaptersCount: 12,
                extractChapters: true
            ),
            makeFile(
                index: 2,
                fileName: "Open_Short_AV1_Demo.mkv",
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "AV1", codecID: "V_AV1",
                             trackName: "Short film", language: "und", isDefault: true,
                             pixelDimensions: "1920x1080", defaultDuration: 40_000_000, tagBPS: 6_000_000),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS",
                             trackName: "Stereo mix", language: "jpn", languageIETF: "ja", isDefault: true, isOriginal: true,
                             tagNumberOfBytes: 42_000_000, audioChannels: 2, audioSamplingFrequency: 48_000, isSelected: true),
                    MKVTrack(id: 2, type: .audio, typeIndex: 2, codec: "Opus", codecID: "A_OPUS",
                             trackName: "Stereo", language: "eng", languageIETF: "en"),
                    MKVTrack(id: 3, type: .subtitles, typeIndex: 1, codec: "SubStationAlpha", codecID: "S_TEXT/ASS",
                             trackName: "Dialogue", language: "eng", languageIETF: "en", isDefault: true, isSelected: true),
                    MKVTrack(id: 4, type: .subtitles, typeIndex: 2, codec: "SubStationAlpha", codecID: "S_TEXT/ASS",
                             trackName: "Signs & Songs", language: "eng", languageIETF: "en", isForced: true, isSelected: true)
                ],
                hasTags: true,
                attachments: [
                    MKVAttachment(id: 1, fileName: "Inter-Regular.ttf", contentType: "font/ttf", size: 310_272, isSelected: true),
                    MKVAttachment(id: 2, fileName: "NotoSans-Bold.otf", contentType: "font/otf", size: 584_704, isSelected: true)
                ],
                isAttachmentsExpanded: true
            ),
            makeFile(
                index: 3,
                fileName: "Concert_Surround_Test.mka",
                tracks: [
                    MKVTrack(id: 0, type: .audio, typeIndex: 1, codec: "FLAC", codecID: "A_FLAC",
                             trackName: "Concert 5.1 Lossless", language: "eng", languageIETF: "en", isDefault: true,
                             tagNumberOfBytes: 358_000_000, audioChannels: 6, audioSamplingFrequency: 96_000, isSelected: true),
                    MKVTrack(id: 1, type: .audio, typeIndex: 2, codec: "DTS", codecID: "A_DTS",
                             trackName: "Concert 5.1 Core", language: "eng", languageIETF: "en")
                ],
                chaptersCount: 8,
                isExpanded: false
            ),
            makeFile(
                index: 4,
                fileName: "Web_Clip_Sample.webm",
                tracks: [
                    MKVTrack(id: 0, type: .video, typeIndex: 1, codec: "VP9", codecID: "V_VP9",
                             trackName: "Clip 1080p", language: "und", isDefault: true),
                    MKVTrack(id: 1, type: .audio, typeIndex: 1, codec: "Opus", codecID: "A_OPUS",
                             trackName: "Stereo", language: "eng", languageIETF: "en", isDefault: true),
                    MKVTrack(id: 2, type: .subtitles, typeIndex: 1, codec: "WebVTT", codecID: "S_TEXT/WEBVTT",
                             trackName: "English Captions", language: "eng", languageIETF: "en")
                ],
                isExpanded: false
            )
        ]
    }

    /// Feed the real weighted meters a frozen run without launching an extraction or a timer.
    @MainActor
    static func showProgress(in model: AppViewModel) {
        guard model.isDemoSnapshotMode, model.files.count >= 3 else { return }
        let files = model.files
        model.configureProgressSessionForTesting(
            weights: [files[0].id: 560_000_000, files[1].id: 250_000_000, files[2].id: 190_000_000], startedAt: referenceDate
        )
        model.batchRunState = .running
        model.totalFilesInBatch = 3
        model.currentFileIndex = 2
        model.currentFileName = files[1].fileName
        let fraction = 0.44
        model.updateWorkerProgress(fileID: files[0].id, fraction: 1)
        model.updateWorkerProgress(fileID: files[1].id, fraction: fraction)
        model.currentFileProgress = fraction
    }

    // MARK: - Builders

    private static func makeFile(
        index: Int,
        fileName: String,
        tracks: [MKVTrack],
        chaptersCount: Int = 0,
        hasTags: Bool = false,
        attachments: [MKVAttachment] = [],
        extractChapters: Bool = false,
        isExpanded: Bool = true,
        isAttachmentsExpanded: Bool = false
    ) -> MKVFile {
        let path = "\(sourceDirectoryPath)/\(fileName)"
        return MKVFile(
            id: fixedID(index),
            url: displayFileURL(path),
            canonicalPath: path,
            tracks: tracks,
            chaptersCount: chaptersCount,
            hasTags: hasTags,
            attachments: attachments,
            rawJSON: mkvmergeJSON(path: path, tracks: tracks, attachments: attachments, chaptersCount: chaptersCount),
            extractChapters: extractChapters,
            isExpanded: isExpanded,
            isAttachmentsExpanded: isAttachmentsExpanded
        )
    }

    /// `00000000-0000-4000-8000-0000000000NN`: stable across launches so selection and rows are reproducible.
    private static func fixedID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!
    }

    /// A `file:` URL whose path stays exactly `tildePath` (`~/…`). Display-only: it is never resolved
    /// against the home folder, so no real home-folder path enters the fixture.
    private static func displayFileURL(_ tildePath: String) -> URL {
        var components = URLComponents()
        components.scheme = "file"
        components.path = tildePath
        return components.url!
    }

    /// Compact `mkvmerge -J`-style payload, so the JSON inspector shows content without running mkvmerge.
    private static func mkvmergeJSON(
        path: String,
        tracks: [MKVTrack],
        attachments: [MKVAttachment],
        chaptersCount: Int
    ) -> String {
        let trackObjects: [[String: Any]] = tracks.map { track in
            var properties: [String: Any] = [
                "codec_id": track.codecID,
                "default_track": track.isDefault,
                "forced_track": track.isForced,
                "language": track.language ?? "und"
            ]
            if let ietf = track.languageIETF { properties["language_ietf"] = ietf }
            if let name = track.trackName { properties["track_name"] = name }
            return ["codec": track.codec, "id": track.id, "properties": properties, "type": track.type.rawValue]
        }
        let attachmentObjects: [[String: Any]] = attachments.map { attachment in
            [
                "content_type": attachment.contentType ?? "application/octet-stream",
                "file_name": attachment.fileName,
                "id": attachment.id,
                "size": attachment.size ?? 0
            ]
        }
        let payload: [String: Any] = [
            "attachments": attachmentObjects,
            "chapters": chaptersCount > 0 ? [["num_entries": chaptersCount]] : [],
            "container": ["recognized": true, "supported": true, "type": "Matroska"],
            "file_name": path,
            "tracks": trackObjects
        ]
        guard let data = try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Offline Doubles

/// Answers the GitHub `releases/latest` request with `DemoSnapshotData.appVersion`, so the demo's
/// App Updates UI reads "up to date" without touching the network.
private struct DemoReleaseTransport: AppUpdateTransport {
    func send(_ request: URLRequest, maxBytes: Int) async throws -> (data: Data, response: HTTPURLResponse) {
        let tag = "v\(DemoSnapshotData.appVersion)"
        let body = #"{"tag_name":"\#(tag)","html_url":"https://github.com/MobiusGT/Re.Inviska/releases/tag/\#(tag)"}"#
        guard let response = HTTPURLResponse(
            url: request.url ?? AppUpdateService.latestReleaseAPIURL,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        ) else {
            throw URLError(.badServerResponse)
        }
        return (Data(body.utf8), response)
    }
}

/// `UserDefaults` that keeps values in memory only: the demo never reads the user's real preferences
/// and never writes a plist. Foundation's typed accessors (`bool(forKey:)`, `string(forKey:)`,
/// `set(_:forKey:)` overloads) route through the three primitives overridden here.
final class InMemoryUserDefaults: UserDefaults, @unchecked Sendable {
    private static let suiteName = DemoSnapshotData.userDefaultsSuiteName

    private let lock = NSLock()
    // Guarded by `lock`.
    private nonisolated(unsafe) var storage: [String: Any] = [:]

    static func make() -> UserDefaults {
        // Never fall back to `.standard`: that would let the demo overwrite the user's real preferences.
        guard let defaults = InMemoryUserDefaults(inMemorySuite: suiteName) else {
            preconditionFailure("Invalid demo UserDefaults suite name: \(suiteName)")
        }
        return defaults
    }

    init?(inMemorySuite suiteName: String) {
        super.init(suiteName: suiteName)
    }

    override func object(forKey defaultName: String) -> Any? {
        lock.withLock { storage[defaultName] }
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        lock.withLock { storage[defaultName] = value }
    }

    override func removeObject(forKey defaultName: String) {
        lock.withLock { storage[defaultName] = nil }
    }
}
