import Foundation
@testable import ReInviskaCore
import SwiftUI
import Testing

/// Pure, parallel-safe checks for the `--demo-mode` fixture: in-memory `UserDefaults`, offline stub
/// transport, no spawned processes.
@Suite("DemoSnapshotData")
@MainActor
struct DemoSnapshotDataTests {
    @Test("Fixture loads the four sample files with rich Batch Extract sections")
    func fixtureIsRich() throws {
        let model = DemoSnapshotData.makeDemoViewModel()

        #expect(model.isDemoSnapshotMode)
        #expect(model.files.map(\.fileName) == [
            "Sample_Feature_4K_HDR.mkv",
            "Open_Short_AV1_Demo.mkv",
            "Concert_Surround_Test.mka",
            "Web_Clip_Sample.webm"
        ])
        #expect(model.hasAnyCheckedItem)
        #expect(model.isToolsReady)
        #expect(model.toolInstallState == .installed)
        #expect(model.toolDiscovery.source == .appManaged)
        #expect(model.preferences.appearance == .dark)
        #expect(model.preferences.accentColor == .teal)
        #expect(model.currentAppVersion == DemoSnapshotData.appVersion)

        let positional = model.batchExtractItems.map(\.title)
        #expect(positional.contains("Audio Track 2"))
        #expect(positional.contains("Attachments"))

        let byLanguage = Dictionary(uniqueKeysWithValues: model.batchLanguageFlagItems.map { ($0.title, $0.selectionState) })
        #expect(!byLanguage.isEmpty)
        #expect(byLanguage["Audio: eng"] == .mixed)
        #expect(byLanguage["Audio: jpn"] == .mixed)
        #expect(byLanguage["Subtitles: eng"] == .mixed)
        #expect(byLanguage["Forced Subtitles"] == .on)

        let firstFile = try #require(model.files.first)
        #expect(model.selectedFileIDs == [firstFile.id])
    }

    @Test("Fixture contains only tilde-abbreviated paths, never a real home folder")
    func fixtureHasNoUserPaths() {
        let model = DemoSnapshotData.makeDemoViewModel()
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let homePath = home.path
        // Parent of every account's home folder (the users root), derived at runtime.
        let usersRoot = home.deletingLastPathComponent().path + "/"

        var strings = [model.outputDirectoryPath, model.customToolsDirectoryPath]
        strings += [model.toolDiscovery.mkvmergeURL, model.toolDiscovery.mkvextractURL].compactMap { $0?.path }
        for file in model.files {
            strings += [file.url.path, file.url.absoluteString, file.canonicalPath, file.rawJSON]
        }

        for string in strings {
            #expect(!string.contains(usersRoot), "\(string)")
            #expect(!string.contains(homePath), "\(string)")
        }
        for file in model.files {
            #expect(file.url.path.hasPrefix("~/"))
            #expect(!file.rawJSON.isEmpty)
        }
    }

    @Test("Fixture is deterministic across instances")
    func fixtureIsDeterministic() {
        let first = DemoSnapshotData.makeDemoViewModel()
        let second = DemoSnapshotData.makeDemoViewModel()
        #expect(first.files == second.files)
        #expect(first.batchExtractItems == second.batchExtractItems)
        #expect(first.batchLanguageFlagItems == second.batchLanguageFlagItems)
        #expect(first.preferences == second.preferences)
    }

    @Test("Demo mode keeps seeded tools and answers update checks offline")
    func demoModeStaysOffline() async {
        let model = DemoSnapshotData.makeDemoViewModel()
        let seeded = model.toolDiscovery

        await model.refreshToolStatus(checkLatestOnline: true)
        #expect(model.toolDiscovery == seeded)
        #expect(model.latestOfficialVersion == DemoSnapshotData.toolVersion)

        await model.checkForAppUpdates(manual: true)
        #expect(model.appUpdateStatus == .upToDate(latestVersion: DemoSnapshotData.appVersion))
        #expect(model.availableAppUpdate == nil)
        #expect(!model.shouldShowAppUpdateBanner)
    }

    @Test("Demo preferences stay in memory and never reach a persistent domain")
    func demoDoesNotPersistPreferences() {
        let model = DemoSnapshotData.makeDemoViewModel()
        model.preferences.filenameStyle = .mediaServer
        #expect(model.preferences.filenameStyle == .mediaServer)

        let domain = UserDefaults.standard.persistentDomain(forName: DemoSnapshotData.userDefaultsSuiteName)
        #expect(domain?[UserDefaultsKey.filenameStyle] == nil)
        #expect(domain?[UserDefaultsKey.outputDirectoryPath] == nil)
        #expect(UserDefaults.standard.string(forKey: UserDefaultsKey.outputDirectoryPath) != DemoSnapshotData.outputDirectoryPath)
    }

    struct LaunchCase: Sendable, CustomTestStringConvertible {
        let arguments: [String]
        let isDemoMode: Bool
        let settingsTab: SettingsTab?
        var testDescription: String { arguments.dropFirst().joined(separator: " ").isEmpty ? "(none)" : arguments.dropFirst().joined(separator: " ") }
    }

    @Test("Launch arguments", arguments: [
        LaunchCase(arguments: ["ReInviska"], isDemoMode: false, settingsTab: nil),
        LaunchCase(arguments: ["ReInviska", "--demo-settings"], isDemoMode: false, settingsTab: nil),
        LaunchCase(arguments: ["ReInviska", "--demo-mode"], isDemoMode: true, settingsTab: nil),
        LaunchCase(arguments: ["ReInviska", "--demo-mode", "--demo-settings"], isDemoMode: true, settingsTab: .preferences),
        LaunchCase(arguments: ["ReInviska", "--demo-settings=commandLineTools", "--demo-mode"], isDemoMode: true, settingsTab: .commandLineTools),
        LaunchCase(arguments: ["ReInviska", "--demo-mode", "--demo-settings=bogus"], isDemoMode: true, settingsTab: .preferences)
    ])
    func launchArguments(_ testCase: LaunchCase) {
        let options = DemoLaunchOptions(arguments: testCase.arguments)
        #expect(options.isDemoMode == testCase.isDemoMode)
        #expect(options.settingsTab == testCase.settingsTab)
    }

    @Test("--demo-scroll-bottom only takes effect in demo mode", arguments: [
        (["ReInviska", "--demo-scroll-bottom"], false),
        (["ReInviska", "--demo-mode", "--demo-settings=preferences"], false),
        (["ReInviska", "--demo-mode", "--demo-scroll-bottom"], true),
        (["ReInviska", "--demo-mode", "--demo-settings=preferences", "--demo-scroll-bottom"], true)
    ])
    func scrollSettingsToBottom(arguments: [String], expected: Bool) {
        let options = DemoLaunchOptions(arguments: arguments)
        #expect(options.scrollSettingsToBottom == expected)
    }

    @Test("Appearance and accent map to SwiftUI values; teal is #5E9A8E")
    func themeMapping() throws {
        #expect(AppAppearance.system.colorScheme == nil)
        #expect(AppAppearance.light.colorScheme == .light)
        #expect(AppAppearance.dark.colorScheme == .dark)
        #expect(AppAppearance.system.nsAppearanceName == nil)
        #expect(AppAppearance.dark.nsAppearanceName == .darkAqua)

        #expect(AppAccentColor.system.tintColor == nil)
        for accent in AppAccentColor.allCases where accent != .system {
            #expect(accent.tintColor != nil, "\(accent)")
        }

        let tealHex = try #require(AppAccentColor.teal.brandHex)
        let teal = try #require(AppAccentColor.srgbComponents(hex: tealHex))
        #expect(teal.red == 94.0 / 255 && teal.green == 154.0 / 255 && teal.blue == 142.0 / 255)
        #expect(AppAccentColor.srgbComponents(hex: "#12345") == nil)
        #expect(AppAccentColor.srgbComponents(hex: "#GG0000") == nil)
    }
}
