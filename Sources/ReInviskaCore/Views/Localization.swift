import Foundation

// Native SwiftPM's generated accessor only searches the bundle root and the
// build directory. Resolve Contents/Resources first in a distributed app.
private let localizationBundle: Bundle = {
    if Bundle.main.bundleURL.pathExtension == "app" {
        return Bundle.main.url(forResource: "ReInviska_ReInviskaCore", withExtension: "bundle")
            .flatMap(Bundle.init(url:)) ?? .main
    }
    return .module
}()

func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: localizationBundle)
}
