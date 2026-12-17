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
    case bcp47

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .iso639_2: "3-letter ISO 639-2 (e.g. eng)"
        case .bcp47: "BCP 47 IETF (e.g. en-US)"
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

/// Track output naming scheme (v1.1.0).
public enum FilenameStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    /// `<baseName>_track<id>[_<trackName>][.<lang>][.forced].<ext>` (v1.0.0 parity).
    case inviskaClassic
    /// `<baseName>[_<trackName>][.<lang>][.forced].<ext>`, the sidecar layout media servers match.
    case mediaServer

    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .inviskaClassic: "Inviska Classic"
        case .mediaServer: "Media Server"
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
}

public struct ExtractionPreferences: Equatable, Codable, Sendable {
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
        accentColor: AppAccentColor = .system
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
            accentColor: value(.accentColor, defaults.accentColor)
        )
    }
}

// MARK: - UserDefaults Persistence

extension ExtractionPreferences {
    /// Reads every preference from `defaults`. Missing keys (a v1.0.0 install) and unknown
    /// raw values fall back to the documented defaults.
    public static func load(from defaults: UserDefaults) -> ExtractionPreferences {
        let fallback = ExtractionPreferences()

        func bool(_ key: String, _ value: Bool) -> Bool {
            defaults.object(forKey: key) as? Bool ?? value
        }

        func choice<T: RawRepresentable>(_ key: String, _ value: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? value
        }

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
            accentColor: choice(UserDefaultsKey.accentColor, fallback.accentColor)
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
