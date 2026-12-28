import Foundation
@testable import ReInviskaCore
import Testing

@Suite("SwiftPM localization")
struct LocalizationTests {
    @Test("English catalog is readable from the core bundle")
    func englishCatalog() throws {
        let bundle = Bundle.module
        let keys = ["Track Info", "Compact", "Detailed", "Extracting · File %lld of %lld",
                    "Add Files…", "Extracting Files…", "Progress Style", "Track Name", "Low disk space",
                    "Extraction Failed (%lld)", "Apply Changes In Place…"]
        // Swift Build compiles catalogs. Older SwiftPM versions copy the catalog verbatim.
        if let url = bundle.url(forResource: "Localizable", withExtension: "xcstrings") {
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
            let catalog = try #require(json as? [String: Any])
            #expect(catalog["sourceLanguage"] as? String == "en")
            let strings = try #require(catalog["strings"] as? [String: Any])
            for key in keys {
                let entry = try #require(strings[key] as? [String: Any])
                let translations = try #require(entry["localizations"] as? [String: [String: [String: String]]])
                #expect(translations["en"]?["stringUnit"]?["value"] == key)
            }
        } else {
            let url = try #require(bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: "en"))
            let english = try #require(Bundle(url: url.deletingLastPathComponent()))
            for key in keys {
                #expect(english.localizedString(forKey: key, value: "missing", table: nil) == key)
            }
        }
    }

    @Test("Progress formatting keeps both file numbers")
    func progressFormatting() {
        let index = 2
        let total = 3
        #expect(localized("Extracting · File \(index) of \(total)") == "Extracting · File 2 of 3")
        #expect(localized("Overall · File \(index) of \(total)") == "Overall · File 2 of 3")
    }
}
