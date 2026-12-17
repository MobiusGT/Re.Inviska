import SwiftUI

/// Native macOS tri-state checkbox (`off`, `mixed` `-`, `on`).
///
/// Built on SwiftUI's multi-source `Toggle`, so it draws the system checkbox (mixed dash included)
/// and follows the scene's `.tint` (the Accent Color preference, or the macOS accent for System)
/// exactly like the plain `Toggle` checkboxes next to it. An `NSButton` in an `NSViewRepresentable`
/// cannot read SwiftUI's tint and stayed on the system accent.
///
/// The owner decides the next state: a click, a Space press (Full Keyboard Access), or a VoiceOver
/// press calls `onToggle` exactly once.
public struct TriStateCheckbox: View, Equatable {
    public let state: TriStateSelection
    public let accessibilityLabel: String
    public let onToggle: () -> Void

    public init(
        state: TriStateSelection,
        accessibilityLabel: String,
        onToggle: @escaping () -> Void
    ) {
        self.state = state
        self.accessibilityLabel = accessibilityLabel
        self.onToggle = onToggle
    }

    /// Long Files List / Batch Extract lists skip `body` unless what the checkbox shows changed.
    /// `onToggle` is not compared: callers key each row by the item the closure acts on.
    public nonisolated static func == (lhs: TriStateCheckbox, rhs: TriStateCheckbox) -> Bool {
        lhs.state == rhs.state && lhs.accessibilityLabel == rhs.accessibilityLabel
    }

    public var body: some View {
        Toggle(sources: Self.sources(for: state, onToggle: onToggle), isOn: \.self) {
            Text(accessibilityLabel)
        }
        .toggleStyle(.checkbox)
        .labelsHidden()
    }

    /// `Toggle(sources:)` shows `on` when every source is on, `off` when none is, and `mixed`
    /// otherwise, so two sources encode `state` as `[any on, fully on]`.
    ///
    /// A click writes `!fullyOn` to every source (`.off` / `.mixed` → `true`, `.on` → `false`).
    /// That write always changes the "fully on" source, which alone forwards it (and only on a
    /// change), so one user action calls `onToggle` once, in any write order, whether SwiftUI
    /// writes every source or only the ones that change.
    static func sources(for state: TriStateSelection, onToggle: @escaping () -> Void) -> [Binding<Bool>] {
        let isAnyOn = state != .off
        let isFullyOn = state == .on
        return [
            Binding(get: { isAnyOn }, set: { _ in }),
            Binding(get: { isFullyOn }, set: { newValue in
                if newValue != isFullyOn {
                    onToggle()
                }
            })
        ]
    }
}
