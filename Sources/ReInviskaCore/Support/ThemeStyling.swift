import AppKit
import SwiftUI

// MARK: - Preference → SwiftUI / AppKit Mapping

public extension AppAppearance {
    /// Value for `.preferredColorScheme(_:)`; `nil` follows the system setting.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// App-wide AppKit appearance; `nil` follows the system setting.
    var nsAppearanceName: NSAppearance.Name? {
        switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
    }
}

public extension AppAccentColor {
    /// Value for `.tint(_:)`; `nil` keeps the system accent color.
    var tintColor: Color? {
        switch self {
        case .system:
            nil
        case .teal:
            brandHex.flatMap(Self.srgbComponents(hex:)).map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) }
        case .blue:
            .blue
        case .indigo:
            .indigo
        case .orange:
            .orange
        case .graphite:
            .gray
        }
    }

    /// Fill for the Settings swatch. `.system` shows a fixed multicolor wheel (not the live system accent)
    /// so demo screenshots render the same on every Mac.
    var swatchStyle: AnyShapeStyle {
        if let tintColor {
            return AnyShapeStyle(tintColor)
        }
        return AnyShapeStyle(AngularGradient(
            colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red],
            center: .center
        ))
    }

    /// Parses `#RRGGBB` (leading `#` optional) into sRGB components in `0...1`.
    static func srgbComponents(hex: String) -> (red: Double, green: Double, blue: Double)? {
        var digits = Substring(hex.trimmingCharacters(in: .whitespacesAndNewlines))
        if digits.hasPrefix("#") { digits = digits.dropFirst() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let value = UInt32(digits, radix: 16) else {
            return nil
        }
        return (
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

// MARK: - Live Theme Application

/// Mirrors `AppAppearance` into `NSApp.appearance`, so AppKit-hosted UI (About panel, open panels,
/// alerts, menus, `NSButton` checkboxes) follows the preference live alongside SwiftUI.
@MainActor
public enum AppThemeController {
    public static func apply(_ appearance: AppAppearance) {
        // `NSApp` is nil in headless test runners that never create `NSApplication.shared`.
        let application: NSApplication? = NSApp
        guard let application else { return }

        let target = appearance.nsAppearanceName.flatMap(NSAppearance.init(named:))
        if application.appearance?.name != target?.name {
            application.appearance = target
        }
        // Returning to System must also clear any per-window override left by `.preferredColorScheme`.
        if target == nil {
            for window in application.windows where window.appearance != nil {
                window.appearance = nil
            }
        }
    }
}

/// Applies the Appearance and Accent Color preferences to one scene root (main window, sheet,
/// Settings, About). Reads `model.preferences` in its own body, so changes apply live without a relaunch.
struct ReInviskaThemeModifier: ViewModifier {
    let model: AppViewModel

    func body(content: Content) -> some View {
        let appearance = model.preferences.appearance
        content
            .preferredColorScheme(appearance.colorScheme)
            .tint(model.preferences.accentColor.tintColor)
            .onChange(of: appearance, initial: true) { _, newValue in
                AppThemeController.apply(newValue)
            }
    }
}

public extension View {
    /// Applies Re:Inviska's Appearance (`.preferredColorScheme`) and Accent Color (`.tint`) preferences.
    func reInviskaTheme(_ model: AppViewModel) -> some View {
        modifier(ReInviskaThemeModifier(model: model))
    }
}

// MARK: - Motion

/// Shared springs with reduced-motion alternatives.
enum ThemeMotion {
    static func progressTray(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .smooth(duration: 0.35)
    }

    /// File / attachment disclosure.
    static func disclosure(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: 0.28, bounce: 0.1)
    }

    /// Top banner insertion and dismissal.
    static func banner(reduceMotion: Bool) -> Animation? {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(duration: 0.4, bounce: 0.18)
    }

    /// Drag-and-drop hover highlight.
    static func dropHover(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.2)
    }

    /// Small in-place value changes (filename preview, copy confirmation).
    static func valueChange(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .snappy(duration: 0.2)
    }
}

// The system adapts regular glass to accessibility settings. Remove the decorative
// wash in high contrast and reduce transparency so it never competes with text.
struct ChromeTint: DynamicProperty {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.appearsActive) private var appearsActive

    @MainActor func callAsFunction(_ model: AppViewModel) -> Color? {
        guard !reduceTransparency, contrast != .increased else { return nil }
        if #available(macOS 27, *), !appearsActive { return nil }
        return (model.preferences.accentColor.tintColor ?? .accentColor).opacity(0.16)
    }
}
