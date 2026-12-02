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

public struct ExtractionPreferences: Equatable, Codable, Sendable {
    public var autoExpandFiles: Bool
    public var rememberOutputDirectory: Bool
    public var detectTagsAndCuesheets: Bool
    public var chapterFormat: ChapterFormat
    public var extractAttachmentsToFontsFolder: Bool
    public var existingFileBehavior: ExistingFileBehavior
    public var languageCodeFormat: LanguageCodeFormat
    public var includeTrackNameInFilenames: Bool

    public init(
        autoExpandFiles: Bool = true,
        rememberOutputDirectory: Bool = true,
        detectTagsAndCuesheets: Bool = false,
        chapterFormat: ChapterFormat = .xml,
        extractAttachmentsToFontsFolder: Bool = false,
        existingFileBehavior: ExistingFileBehavior = .overwrite,
        languageCodeFormat: LanguageCodeFormat = .iso639_2,
        includeTrackNameInFilenames: Bool = false
    ) {
        self.autoExpandFiles = autoExpandFiles
        self.rememberOutputDirectory = rememberOutputDirectory
        self.detectTagsAndCuesheets = detectTagsAndCuesheets
        self.chapterFormat = chapterFormat
        self.extractAttachmentsToFontsFolder = extractAttachmentsToFontsFolder
        self.existingFileBehavior = existingFileBehavior
        self.languageCodeFormat = languageCodeFormat
        self.includeTrackNameInFilenames = includeTrackNameInFilenames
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
