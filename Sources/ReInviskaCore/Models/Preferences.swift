import Foundation

public enum AppConstants {
    public static let appDisplayName = "Re:Inviska"
    public static let bundleIdentifier = "com.mobiusgt.reinviska"
    public static let githubRepositoryURL = URL(string: "https://github.com/MobiusGT/Re.Inviska")!
    public static let githubReleasesURL = URL(string: "https://github.com/MobiusGT/Re.Inviska/releases/latest")!
    public static let supportedExtensions: Set<String> = ["mkv", "mka", "mks", "mk3d", "webm"]

    public static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("ReInviska", isDirectory: true)
    }

    public static var managedMKVToolNixAppURL: URL {
        appSupportDirectory.appendingPathComponent("MKVToolNix.app", isDirectory: true)
    }

    public static var managedMKVToolNixBinDirectory: URL {
        managedMKVToolNixAppURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
    }
}

public enum ChapterFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case xml
    case ogmSimple

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .xml: "XML (.xml)"
        case .ogmSimple: "OGM Simple (.txt)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .xml: "xml"
        case .ogmSimple: "txt"
        }
    }
}

public enum LanguageCodeFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case iso639_2
    case iso639_1
    case bcp47

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .iso639_2: "3-letter ISO 639-2 (e.g. eng)"
        case .iso639_1: "2-letter ISO 639-1 (e.g. en)"
        case .bcp47: "BCP 47 IETF (e.g. en-US)"
        }
    }
}

/// Hearing-impaired / SDH tag token emitted in Media Server naming mode (v1.2.0).
public enum MediaServerSDHTagStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case sdh
    case cc
    case hi

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .sdh: ".sdh"
        case .cc: ".cc"
        case .hi: ".hi"
        }
    }
}

/// Chapter export format options (v1.2.0 Wave 2B).
public enum ChapterExportFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case xml
    case ffmetadata
    case youtubeTimestamps
    case podcastJSON
    case cue

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .xml: "Matroska XML (.xml)"
        case .ffmetadata: "FFMETADATA (.ffmetadata)"
        case .youtubeTimestamps: "YouTube Timestamps (.txt)"
        case .podcastJSON: "Podcast Chapters (.json)"
        case .cue: "CUE Sheet (.cue)"
        }
    }

    public var fileExtension: String {
        switch self {
        case .xml: "xml"
        case .ffmetadata: "ffmetadata"
        case .youtubeTimestamps: "txt"
        case .podcastJSON: "json"
        case .cue: "cue"
        }
    }
}

/// Post-extraction subtitle conversion target (v1.2.0 Wave 2B).
public enum SubtitleConversionFormat: String, CaseIterable, Codable, Sendable, Identifiable {
    case original
    case srt
    case webVTT

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .original: "Keep Original"
        case .srt: "SubRip (.srt)"
        case .webVTT: "WebVTT (.vtt)"
        }
    }

    public var fileExtension: String? {
        switch self {
        case .original: nil
        case .srt: "srt"
        case .webVTT: "vtt"
        }
    }
}

public enum ExistingFileBehavior: String, CaseIterable, Codable, Sendable, Identifiable {
    case overwrite
    case skip
    case autoRename

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .overwrite: "Overwrite"
        case .skip: "Skip"
        case .autoRename: "Auto-rename"
        }
    }
}

/// Alias matching Wave 3 pre-flight terminology while preserving `ExistingFileBehavior` compatibility.
public typealias FileCollisionPolicy = ExistingFileBehavior

public enum TrackDisplayDensity: String, Codable, CaseIterable, Sendable {
    case compact
    case detailed
}

/// Extraction progress presentation style (v1.2.0 Wave 3).
public enum ProgressBarStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case modern
    case classic

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .modern: "Modern"
        case .classic: "Classic"
        }
    }
}

/// Track output naming scheme (v1.1.0+, custom template added in v1.2.0).
public enum FilenameStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    /// `<baseName>_track<id>[_<trackName>][.<lang>][.forced].<ext>` (v1.0.0 parity; built-in read-only preset).
    case inviskaClassic
    /// `<baseName>[_<trackName>][.<lang>][.sdh|.cc|.hi][.commentary][.forced][.default].<ext>` (built-in read-only preset).
    case mediaServer
    /// User-defined token template rendered by `FilenameFormatter` (v1.2.0).
    case customTemplate

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .inviskaClassic: "Inviska Classic"
        case .mediaServer: "Media Server"
        case .customTemplate: "Custom Template"
        }
    }

    /// `true` for the built-in read-only naming presets (`.inviskaClassic` and `.mediaServer`).
    public var isBuiltInPreset: Bool {
        switch self {
        case .inviskaClassic, .mediaServer: true
        case .customTemplate: false
        }
    }
}

/// App-wide color scheme override (v1.1.0).
public enum AppAppearance: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// App-wide accent color override (v1.1.0).
public enum AppAccentColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case teal
    case blue
    case indigo
    case orange
    case graphite

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .system: "System"
        case .teal: "Teal"
        case .blue: "Blue"
        case .indigo: "Indigo"
        case .orange: "Orange"
        case .graphite: "Graphite"
        }
    }

    /// sRGB hex for brand colors that have no system equivalent. `.teal` is the Re:Inviska
    /// icon green (`#5E9A8E`); other cases return `nil` and map to the matching system color.
    public var brandHex: String? {
        switch self {
        case .teal: "#5E9A8E"
        case .system, .blue, .indigo, .orange, .graphite: nil
        }
    }
}

/// `UserDefaults` keys. v1.0.0 raw values are frozen: renaming one silently resets that
/// preference for every existing install.
public enum UserDefaultsKey {
    // v1.0.0
    public static let autoExpandFiles = "preferences.autoExpandFiles"
    public static let rememberOutputDirectory = "preferences.rememberOutputDirectory"
    public static let detectTagsAndCuesheets = "preferences.detectTagsAndCuesheets"
    public static let chapterFormat = "preferences.chapterFormat"
    public static let extractAttachmentsToFontsFolder = "preferences.extractAttachmentsToFontsFolder"
    public static let existingFileBehavior = "preferences.existingFileBehavior"
    public static let languageCodeFormat = "preferences.languageCodeFormat"
    public static let includeTrackNameInFilenames = "preferences.includeTrackNameInFilenames"
    public static let outputDirectoryPath = "state.outputDirectoryPath"
    public static let customToolsDirectoryPath = "tools.customDirectoryPath"

    // v1.1.0 preferences
    public static let createSubfolderPerFile = "preferences.createSubfolderPerFile"
    public static let appendForcedTag = "preferences.appendForcedTag"
    public static let filenameStyle = "preferences.filenameStyle"
    public static let checkForAppUpdatesOnLaunch = "preferences.checkForAppUpdatesOnLaunch"
    public static let appearance = "preferences.appearance"
    public static let accentColor = "preferences.accentColor"

    // v1.1.0 app update checker state (Milestone 1B)
    public static let lastAppUpdateCheckDate = "state.lastAppUpdateCheckDate"
    public static let dismissedAppUpdateVersion = "state.dismissedAppUpdateVersion"

    // v1.2.0 preferences (Wave 2A naming, templates & selection presets)
    public static let includeSDHTag = "preferences.includeSDHTag"
    public static let sdhTagStyle = "preferences.sdhTagStyle"
    public static let includeCommentaryTag = "preferences.includeCommentaryTag"
    public static let includeDefaultTag = "preferences.includeDefaultTag"
    public static let customFilenameTemplate = "preferences.customFilenameTemplate"
    public static let savedSelectionPresets = "preferences.savedSelectionPresets"
    public static let autoApplySelectionPresetID = "preferences.autoApplySelectionPresetID"

    // v1.2.0 preferences (Wave 2B fonts, chapters & subtitle conversion)
    public static let deduplicateBatchFonts = "preferences.deduplicateBatchFonts"
    public static let checkMissingASSFonts = "preferences.checkMissingASSFonts"
    public static let chapterExportFormat = "preferences.chapterExportFormat"
    public static let subtitleConversionFormat = "preferences.subtitleConversionFormat"

    // v1.2.0 preferences (Wave 3A progress bar, SSD concurrency, relaunch & notifications)
    public static let trackDisplayDensity = "preferences.trackDisplayDensity"
    public static let progressBarStyle = "preferences.progressBarStyle"
    public static let modernProgressManualDismissOnly = "preferences.modernProgressManualDismissOnly"
    public static let modernProgressDismissAfterDelay = "preferences.modernProgressDismissAfterDelay"
    public static let modernProgressDismissDelaySeconds = "preferences.modernProgressDismissDelaySeconds"
    public static let modernProgressDismissOnClickOutside = "preferences.modernProgressDismissOnClickOutside"
    public static let modernProgressDismissOnAddFiles = "preferences.modernProgressDismissOnAddFiles"
    public static let allowConcurrentSSDExtraction = "preferences.allowConcurrentSSDExtraction"
    public static let restoreFileListAtRelaunch = "preferences.restoreFileListAtRelaunch"
    public static let sendCompletionNotification = "preferences.sendCompletionNotification"
    public static let wrapRawStreamsInPlayableContainer = "preferences.wrapRawStreamsInPlayableContainer"

    // v1.2.0 state (Wave 3A relaunch file-list persistence)
    public static let persistedFileListPaths = "state.persistedFileListPaths"
}

public struct ExtractionPreferences: Equatable, Codable, Sendable {
    public static let defaultCustomFilenameTemplate = "{base}_track{id}_{lang}"
    public static let modernProgressDismissDelayRange: ClosedRange<Int> = 2...30
    public static let defaultModernProgressDismissDelaySeconds: Int = 10

    public static func clampedDismissDelaySeconds(_ seconds: Int) -> Int {
        min(
            max(seconds, modernProgressDismissDelayRange.lowerBound),
            modernProgressDismissDelayRange.upperBound
        )
    }

    public var autoExpandFiles: Bool
    public var rememberOutputDirectory: Bool
    public var detectTagsAndCuesheets: Bool
    public var chapterFormat: ChapterFormat
    public var extractAttachmentsToFontsFolder: Bool
    public var existingFileBehavior: ExistingFileBehavior
    public var languageCodeFormat: LanguageCodeFormat
    public var includeTrackNameInFilenames: Bool

    // v1.1.0 output layout & naming
    public var createSubfolderPerFile: Bool
    public var appendForcedTag: Bool
    public var filenameStyle: FilenameStyle

    // v1.1.0 app-level (stored here so one value persists and observes every preference)
    public var checkForAppUpdatesOnLaunch: Bool
    public var appearance: AppAppearance
    public var accentColor: AppAccentColor

    // v1.2.0 Media Server tag options (Media Server mode only)
    public var includeSDHTag: Bool
    public var sdhTagStyle: MediaServerSDHTagStyle
    public var includeCommentaryTag: Bool
    public var includeDefaultTag: Bool

    // v1.2.0 custom filename template & selection presets
    public var customFilenameTemplate: String
    public var savedSelectionPresets: [SelectionPreset]
    public var autoApplySelectionPresetID: UUID?

    // v1.2.0 Wave 2B batch fonts, chapters & subtitle post-processing
    public var deduplicateBatchFonts: Bool
    public var checkMissingASSFonts: Bool
    public var chapterExportFormat: ChapterExportFormat
    public var subtitleConversionFormat: SubtitleConversionFormat

    // v1.2.0 Wave 3A progress bar, SSD concurrency, relaunch & completion notifications
    public var trackDisplayDensity: TrackDisplayDensity
    public var progressBarStyle: ProgressBarStyle
    public var modernProgressManualDismissOnly: Bool
    public var modernProgressDismissAfterDelay: Bool
    public var modernProgressDismissDelaySeconds: Int {
        didSet {
            let clamped = Self.clampedDismissDelaySeconds(modernProgressDismissDelaySeconds)
            if modernProgressDismissDelaySeconds != clamped {
                modernProgressDismissDelaySeconds = clamped
            }
        }
    }
    public var modernProgressDismissOnClickOutside: Bool
    public var modernProgressDismissOnAddFiles: Bool
    public var allowConcurrentSSDExtraction: Bool
    public var restoreFileListAtRelaunch: Bool
    public var sendCompletionNotification: Bool
    public var wrapRawStreamsInPlayableContainer: Bool

    public init(
        autoExpandFiles: Bool = true,
        rememberOutputDirectory: Bool = true,
        detectTagsAndCuesheets: Bool = false,
        chapterFormat: ChapterFormat = .xml,
        extractAttachmentsToFontsFolder: Bool = true,
        existingFileBehavior: ExistingFileBehavior = .autoRename,
        languageCodeFormat: LanguageCodeFormat = .iso639_2,
        includeTrackNameInFilenames: Bool = false,
        createSubfolderPerFile: Bool = false,
        appendForcedTag: Bool = true,
        filenameStyle: FilenameStyle = .inviskaClassic,
        checkForAppUpdatesOnLaunch: Bool = true,
        appearance: AppAppearance = .system,
        accentColor: AppAccentColor = .system,
        includeSDHTag: Bool = true,
        sdhTagStyle: MediaServerSDHTagStyle = .sdh,
        includeCommentaryTag: Bool = true,
        includeDefaultTag: Bool = false,
        customFilenameTemplate: String = ExtractionPreferences.defaultCustomFilenameTemplate,
        savedSelectionPresets: [SelectionPreset] = [],
        autoApplySelectionPresetID: UUID? = nil,
        deduplicateBatchFonts: Bool = false,
        checkMissingASSFonts: Bool = true,
        chapterExportFormat: ChapterExportFormat = .xml,
        subtitleConversionFormat: SubtitleConversionFormat = .original,
        trackDisplayDensity: TrackDisplayDensity = .detailed,
        progressBarStyle: ProgressBarStyle = .modern,
        modernProgressManualDismissOnly: Bool = false,
        modernProgressDismissAfterDelay: Bool = true,
        modernProgressDismissDelaySeconds: Int = ExtractionPreferences.defaultModernProgressDismissDelaySeconds,
        modernProgressDismissOnClickOutside: Bool = false,
        modernProgressDismissOnAddFiles: Bool = true,
        allowConcurrentSSDExtraction: Bool = true,
        restoreFileListAtRelaunch: Bool = false,
        sendCompletionNotification: Bool = false,
        wrapRawStreamsInPlayableContainer: Bool = false
    ) {
        self.autoExpandFiles = autoExpandFiles
        self.rememberOutputDirectory = rememberOutputDirectory
        self.detectTagsAndCuesheets = detectTagsAndCuesheets
        self.chapterFormat = chapterFormat
        self.extractAttachmentsToFontsFolder = extractAttachmentsToFontsFolder
        self.existingFileBehavior = existingFileBehavior
        self.languageCodeFormat = languageCodeFormat
        self.includeTrackNameInFilenames = includeTrackNameInFilenames
        self.createSubfolderPerFile = createSubfolderPerFile
        self.appendForcedTag = appendForcedTag
        self.filenameStyle = filenameStyle
        self.checkForAppUpdatesOnLaunch = checkForAppUpdatesOnLaunch
        self.appearance = appearance
        self.accentColor = accentColor
        self.includeSDHTag = includeSDHTag
        self.sdhTagStyle = sdhTagStyle
        self.includeCommentaryTag = includeCommentaryTag
        self.includeDefaultTag = includeDefaultTag
        self.customFilenameTemplate = customFilenameTemplate
        self.savedSelectionPresets = savedSelectionPresets
        self.autoApplySelectionPresetID = autoApplySelectionPresetID
        self.deduplicateBatchFonts = deduplicateBatchFonts
        self.checkMissingASSFonts = checkMissingASSFonts
        self.chapterExportFormat = chapterExportFormat
        self.subtitleConversionFormat = subtitleConversionFormat
        self.trackDisplayDensity = trackDisplayDensity
        self.progressBarStyle = progressBarStyle
        self.modernProgressManualDismissOnly = modernProgressManualDismissOnly
        self.modernProgressDismissAfterDelay = modernProgressDismissAfterDelay
        self.modernProgressDismissDelaySeconds = Self.clampedDismissDelaySeconds(modernProgressDismissDelaySeconds)
        self.modernProgressDismissOnClickOutside = modernProgressDismissOnClickOutside
        self.modernProgressDismissOnAddFiles = modernProgressDismissOnAddFiles
        self.allowConcurrentSSDExtraction = allowConcurrentSSDExtraction
        self.restoreFileListAtRelaunch = restoreFileListAtRelaunch
        self.sendCompletionNotification = sendCompletionNotification
        self.wrapRawStreamsInPlayableContainer = wrapRawStreamsInPlayableContainer
    }

    // MARK: - Modern Progress Master-Switch Helpers

    /// Sets the manual-dismiss master switch while preserving every saved auto-dismiss trigger checkbox.
    public mutating func setModernProgressManualDismissOnly(_ enabled: Bool) {
        modernProgressManualDismissOnly = enabled
    }

    /// Toggles the delay auto-dismiss trigger; turning it on automatically clears `modernProgressManualDismissOnly`.
    public mutating func setModernProgressDismissAfterDelay(_ enabled: Bool) {
        modernProgressDismissAfterDelay = enabled
        if enabled {
            modernProgressManualDismissOnly = false
        }
    }

    /// Sets the delay auto-dismiss duration, clamped into `2...30` seconds.
    public mutating func setModernProgressDismissDelaySeconds(_ seconds: Int) {
        modernProgressDismissDelaySeconds = Self.clampedDismissDelaySeconds(seconds)
    }

    /// Toggles the click-outside auto-dismiss trigger; turning it on automatically clears `modernProgressManualDismissOnly`.
    public mutating func setModernProgressDismissOnClickOutside(_ enabled: Bool) {
        modernProgressDismissOnClickOutside = enabled
        if enabled {
            modernProgressManualDismissOnly = false
        }
    }

    /// Toggles the add-files auto-dismiss trigger; turning it on automatically clears `modernProgressManualDismissOnly`.
    public mutating func setModernProgressDismissOnAddFiles(_ enabled: Bool) {
        modernProgressDismissOnAddFiles = enabled
        if enabled {
            modernProgressManualDismissOnly = false
        }
    }

    private enum CodingKeys: String, CodingKey {
        case autoExpandFiles
        case rememberOutputDirectory
        case detectTagsAndCuesheets
        case chapterFormat
        case extractAttachmentsToFontsFolder
        case existingFileBehavior
        case languageCodeFormat
        case includeTrackNameInFilenames
        case createSubfolderPerFile
        case appendForcedTag
        case filenameStyle
        case checkForAppUpdatesOnLaunch
        case appearance
        case accentColor
        case includeSDHTag
        case sdhTagStyle
        case includeCommentaryTag
        case includeDefaultTag
        case customFilenameTemplate
        case savedSelectionPresets
        case autoApplySelectionPresetID
        case deduplicateBatchFonts
        case checkMissingASSFonts
        case chapterExportFormat
        case subtitleConversionFormat
        case trackDisplayDensity
        case progressBarStyle
        case modernProgressManualDismissOnly
        case modernProgressDismissAfterDelay
        case modernProgressDismissDelaySeconds
        case modernProgressDismissOnClickOutside
        case modernProgressDismissOnAddFiles
        case allowConcurrentSSDExtraction
        case restoreFileListAtRelaunch
        case sendCompletionNotification
        case wrapRawStreamsInPlayableContainer
    }

    /// Lenient decoding: a missing key (older payload) or an unknown enum raw value
    /// (newer payload after a downgrade) falls back to that field's default instead of throwing.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ExtractionPreferences()

        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }

        self.init(
            autoExpandFiles: value(.autoExpandFiles, defaults.autoExpandFiles),
            rememberOutputDirectory: value(.rememberOutputDirectory, defaults.rememberOutputDirectory),
            detectTagsAndCuesheets: value(.detectTagsAndCuesheets, defaults.detectTagsAndCuesheets),
            chapterFormat: value(.chapterFormat, defaults.chapterFormat),
            extractAttachmentsToFontsFolder: value(.extractAttachmentsToFontsFolder, defaults.extractAttachmentsToFontsFolder),
            existingFileBehavior: value(.existingFileBehavior, defaults.existingFileBehavior),
            languageCodeFormat: value(.languageCodeFormat, defaults.languageCodeFormat),
            includeTrackNameInFilenames: value(.includeTrackNameInFilenames, defaults.includeTrackNameInFilenames),
            createSubfolderPerFile: value(.createSubfolderPerFile, defaults.createSubfolderPerFile),
            appendForcedTag: value(.appendForcedTag, defaults.appendForcedTag),
            filenameStyle: value(.filenameStyle, defaults.filenameStyle),
            checkForAppUpdatesOnLaunch: value(.checkForAppUpdatesOnLaunch, defaults.checkForAppUpdatesOnLaunch),
            appearance: value(.appearance, defaults.appearance),
            accentColor: value(.accentColor, defaults.accentColor),
            includeSDHTag: value(.includeSDHTag, defaults.includeSDHTag),
            sdhTagStyle: value(.sdhTagStyle, defaults.sdhTagStyle),
            includeCommentaryTag: value(.includeCommentaryTag, defaults.includeCommentaryTag),
            includeDefaultTag: value(.includeDefaultTag, defaults.includeDefaultTag),
            customFilenameTemplate: value(.customFilenameTemplate, defaults.customFilenameTemplate),
            savedSelectionPresets: value(.savedSelectionPresets, defaults.savedSelectionPresets),
            autoApplySelectionPresetID: (try? container.decodeIfPresent(UUID.self, forKey: .autoApplySelectionPresetID))
                ?? defaults.autoApplySelectionPresetID,
            deduplicateBatchFonts: value(.deduplicateBatchFonts, defaults.deduplicateBatchFonts),
            checkMissingASSFonts: value(.checkMissingASSFonts, defaults.checkMissingASSFonts),
            chapterExportFormat: value(.chapterExportFormat, defaults.chapterExportFormat),
            subtitleConversionFormat: value(.subtitleConversionFormat, defaults.subtitleConversionFormat),
            trackDisplayDensity: value(.trackDisplayDensity, defaults.trackDisplayDensity),
            progressBarStyle: value(.progressBarStyle, defaults.progressBarStyle),
            modernProgressManualDismissOnly: value(.modernProgressManualDismissOnly, defaults.modernProgressManualDismissOnly),
            modernProgressDismissAfterDelay: value(.modernProgressDismissAfterDelay, defaults.modernProgressDismissAfterDelay),
            modernProgressDismissDelaySeconds: value(.modernProgressDismissDelaySeconds, defaults.modernProgressDismissDelaySeconds),
            modernProgressDismissOnClickOutside: value(.modernProgressDismissOnClickOutside, defaults.modernProgressDismissOnClickOutside),
            modernProgressDismissOnAddFiles: value(.modernProgressDismissOnAddFiles, defaults.modernProgressDismissOnAddFiles),
            allowConcurrentSSDExtraction: value(.allowConcurrentSSDExtraction, defaults.allowConcurrentSSDExtraction),
            restoreFileListAtRelaunch: value(.restoreFileListAtRelaunch, defaults.restoreFileListAtRelaunch),
            sendCompletionNotification: value(.sendCompletionNotification, defaults.sendCompletionNotification),
            wrapRawStreamsInPlayableContainer: value(.wrapRawStreamsInPlayableContainer, defaults.wrapRawStreamsInPlayableContainer)
        )
    }
}

// MARK: - UserDefaults Persistence

extension ExtractionPreferences {
    /// Reads every preference from `defaults`. Missing keys (a v1.0.0 / v1.1.0 install) and unknown
    /// raw values fall back to the documented defaults.
    public static func load(from defaults: UserDefaults) -> ExtractionPreferences {
        let fallback = ExtractionPreferences()

        func bool(_ key: String, _ value: Bool) -> Bool {
            defaults.object(forKey: key) as? Bool ?? value
        }

        func integer(_ key: String, _ value: Int) -> Int {
            guard let number = defaults.object(forKey: key) as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else {
                return value
            }
            return number.intValue
        }

        func choice<T: RawRepresentable>(_ key: String, _ value: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? value
        }

        let loadedPresets: [SelectionPreset] = {
            let rawData: Data? = defaults.data(forKey: UserDefaultsKey.savedSelectionPresets)
                ?? defaults.string(forKey: UserDefaultsKey.savedSelectionPresets).flatMap { $0.data(using: .utf8) }
            guard let rawData else { return fallback.savedSelectionPresets }
            return (try? JSONDecoder().decode([SelectionPreset].self, from: rawData)) ?? fallback.savedSelectionPresets
        }()

        let loadedAutoApplyID = defaults.string(forKey: UserDefaultsKey.autoApplySelectionPresetID)
            .flatMap(UUID.init(uuidString:))

        return ExtractionPreferences(
            autoExpandFiles: bool(UserDefaultsKey.autoExpandFiles, fallback.autoExpandFiles),
            rememberOutputDirectory: bool(UserDefaultsKey.rememberOutputDirectory, fallback.rememberOutputDirectory),
            detectTagsAndCuesheets: bool(UserDefaultsKey.detectTagsAndCuesheets, fallback.detectTagsAndCuesheets),
            chapterFormat: choice(UserDefaultsKey.chapterFormat, fallback.chapterFormat),
            extractAttachmentsToFontsFolder: bool(UserDefaultsKey.extractAttachmentsToFontsFolder, fallback.extractAttachmentsToFontsFolder),
            existingFileBehavior: choice(UserDefaultsKey.existingFileBehavior, fallback.existingFileBehavior),
            languageCodeFormat: choice(UserDefaultsKey.languageCodeFormat, fallback.languageCodeFormat),
            includeTrackNameInFilenames: bool(UserDefaultsKey.includeTrackNameInFilenames, fallback.includeTrackNameInFilenames),
            createSubfolderPerFile: bool(UserDefaultsKey.createSubfolderPerFile, fallback.createSubfolderPerFile),
            appendForcedTag: bool(UserDefaultsKey.appendForcedTag, fallback.appendForcedTag),
            filenameStyle: choice(UserDefaultsKey.filenameStyle, fallback.filenameStyle),
            checkForAppUpdatesOnLaunch: bool(UserDefaultsKey.checkForAppUpdatesOnLaunch, fallback.checkForAppUpdatesOnLaunch),
            appearance: choice(UserDefaultsKey.appearance, fallback.appearance),
            accentColor: choice(UserDefaultsKey.accentColor, fallback.accentColor),
            includeSDHTag: bool(UserDefaultsKey.includeSDHTag, fallback.includeSDHTag),
            sdhTagStyle: choice(UserDefaultsKey.sdhTagStyle, fallback.sdhTagStyle),
            includeCommentaryTag: bool(UserDefaultsKey.includeCommentaryTag, fallback.includeCommentaryTag),
            includeDefaultTag: bool(UserDefaultsKey.includeDefaultTag, fallback.includeDefaultTag),
            customFilenameTemplate: defaults.string(forKey: UserDefaultsKey.customFilenameTemplate) ?? fallback.customFilenameTemplate,
            savedSelectionPresets: loadedPresets,
            autoApplySelectionPresetID: loadedAutoApplyID,
            deduplicateBatchFonts: bool(UserDefaultsKey.deduplicateBatchFonts, fallback.deduplicateBatchFonts),
            checkMissingASSFonts: bool(UserDefaultsKey.checkMissingASSFonts, fallback.checkMissingASSFonts),
            chapterExportFormat: choice(UserDefaultsKey.chapterExportFormat, fallback.chapterExportFormat),
            subtitleConversionFormat: choice(UserDefaultsKey.subtitleConversionFormat, fallback.subtitleConversionFormat),
            trackDisplayDensity: choice(UserDefaultsKey.trackDisplayDensity, fallback.trackDisplayDensity),
            progressBarStyle: choice(UserDefaultsKey.progressBarStyle, fallback.progressBarStyle),
            modernProgressManualDismissOnly: bool(UserDefaultsKey.modernProgressManualDismissOnly, fallback.modernProgressManualDismissOnly),
            modernProgressDismissAfterDelay: bool(UserDefaultsKey.modernProgressDismissAfterDelay, fallback.modernProgressDismissAfterDelay),
            modernProgressDismissDelaySeconds: integer(UserDefaultsKey.modernProgressDismissDelaySeconds, fallback.modernProgressDismissDelaySeconds),
            modernProgressDismissOnClickOutside: bool(UserDefaultsKey.modernProgressDismissOnClickOutside, fallback.modernProgressDismissOnClickOutside),
            modernProgressDismissOnAddFiles: bool(UserDefaultsKey.modernProgressDismissOnAddFiles, fallback.modernProgressDismissOnAddFiles),
            allowConcurrentSSDExtraction: bool(UserDefaultsKey.allowConcurrentSSDExtraction, fallback.allowConcurrentSSDExtraction),
            restoreFileListAtRelaunch: bool(UserDefaultsKey.restoreFileListAtRelaunch, fallback.restoreFileListAtRelaunch),
            sendCompletionNotification: bool(UserDefaultsKey.sendCompletionNotification, fallback.sendCompletionNotification),
            wrapRawStreamsInPlayableContainer: bool(UserDefaultsKey.wrapRawStreamsInPlayableContainer, fallback.wrapRawStreamsInPlayableContainer)
        )
    }

    /// Writes every preference to `defaults` using the `UserDefaultsKey` raw values.
    public func persist(to defaults: UserDefaults) {
        defaults.set(autoExpandFiles, forKey: UserDefaultsKey.autoExpandFiles)
        defaults.set(rememberOutputDirectory, forKey: UserDefaultsKey.rememberOutputDirectory)
        defaults.set(detectTagsAndCuesheets, forKey: UserDefaultsKey.detectTagsAndCuesheets)
        defaults.set(chapterFormat.rawValue, forKey: UserDefaultsKey.chapterFormat)
        defaults.set(extractAttachmentsToFontsFolder, forKey: UserDefaultsKey.extractAttachmentsToFontsFolder)
        defaults.set(existingFileBehavior.rawValue, forKey: UserDefaultsKey.existingFileBehavior)
        defaults.set(languageCodeFormat.rawValue, forKey: UserDefaultsKey.languageCodeFormat)
        defaults.set(includeTrackNameInFilenames, forKey: UserDefaultsKey.includeTrackNameInFilenames)
        defaults.set(createSubfolderPerFile, forKey: UserDefaultsKey.createSubfolderPerFile)
        defaults.set(appendForcedTag, forKey: UserDefaultsKey.appendForcedTag)
        defaults.set(filenameStyle.rawValue, forKey: UserDefaultsKey.filenameStyle)
        defaults.set(checkForAppUpdatesOnLaunch, forKey: UserDefaultsKey.checkForAppUpdatesOnLaunch)
        defaults.set(appearance.rawValue, forKey: UserDefaultsKey.appearance)
        defaults.set(accentColor.rawValue, forKey: UserDefaultsKey.accentColor)
        defaults.set(includeSDHTag, forKey: UserDefaultsKey.includeSDHTag)
        defaults.set(sdhTagStyle.rawValue, forKey: UserDefaultsKey.sdhTagStyle)
        defaults.set(includeCommentaryTag, forKey: UserDefaultsKey.includeCommentaryTag)
        defaults.set(includeDefaultTag, forKey: UserDefaultsKey.includeDefaultTag)
        defaults.set(customFilenameTemplate, forKey: UserDefaultsKey.customFilenameTemplate)
        if let presetsData = try? JSONEncoder().encode(savedSelectionPresets) {
            defaults.set(presetsData, forKey: UserDefaultsKey.savedSelectionPresets)
        }
        if let autoApplySelectionPresetID {
            defaults.set(autoApplySelectionPresetID.uuidString, forKey: UserDefaultsKey.autoApplySelectionPresetID)
        } else {
            defaults.removeObject(forKey: UserDefaultsKey.autoApplySelectionPresetID)
        }
        defaults.set(deduplicateBatchFonts, forKey: UserDefaultsKey.deduplicateBatchFonts)
        defaults.set(checkMissingASSFonts, forKey: UserDefaultsKey.checkMissingASSFonts)
        defaults.set(chapterExportFormat.rawValue, forKey: UserDefaultsKey.chapterExportFormat)
        defaults.set(subtitleConversionFormat.rawValue, forKey: UserDefaultsKey.subtitleConversionFormat)
        defaults.set(trackDisplayDensity.rawValue, forKey: UserDefaultsKey.trackDisplayDensity)
        defaults.set(progressBarStyle.rawValue, forKey: UserDefaultsKey.progressBarStyle)
        defaults.set(modernProgressManualDismissOnly, forKey: UserDefaultsKey.modernProgressManualDismissOnly)
        defaults.set(modernProgressDismissAfterDelay, forKey: UserDefaultsKey.modernProgressDismissAfterDelay)
        defaults.set(Self.clampedDismissDelaySeconds(modernProgressDismissDelaySeconds), forKey: UserDefaultsKey.modernProgressDismissDelaySeconds)
        defaults.set(modernProgressDismissOnClickOutside, forKey: UserDefaultsKey.modernProgressDismissOnClickOutside)
        defaults.set(modernProgressDismissOnAddFiles, forKey: UserDefaultsKey.modernProgressDismissOnAddFiles)
        defaults.set(allowConcurrentSSDExtraction, forKey: UserDefaultsKey.allowConcurrentSSDExtraction)
        defaults.set(restoreFileListAtRelaunch, forKey: UserDefaultsKey.restoreFileListAtRelaunch)
        defaults.set(sendCompletionNotification, forKey: UserDefaultsKey.sendCompletionNotification)
        defaults.set(wrapRawStreamsInPlayableContainer, forKey: UserDefaultsKey.wrapRawStreamsInPlayableContainer)
    }
}

public enum SettingsTab: String, CaseIterable, Hashable, Sendable, Identifiable {
    case commandLineTools
    case preferences

    public var id: Self { self }

    public var title: String {
        switch self {
        case .commandLineTools: "Command-Line Tools"
        case .preferences: "Preferences"
        }
    }

    public var systemImage: String {
        switch self {
        case .commandLineTools: "wrench.and.screwdriver"
        case .preferences: "slider.horizontal.3"
        }
    }
}
