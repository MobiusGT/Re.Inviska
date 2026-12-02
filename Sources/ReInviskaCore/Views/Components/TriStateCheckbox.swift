import AppKit
import SwiftUI

/// Native macOS tri-state checkbox (`off`, `mixed` `-`, `on`) backed by `NSButton`.
public struct TriStateCheckbox: NSViewRepresentable {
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

    public func makeCoordinator() -> Coordinator {
        Coordinator(onToggle: onToggle)
    }

    public func makeNSView(context: Context) -> NSButton {
        let button = NSButton(
            checkboxWithTitle: "",
            target: context.coordinator,
            action: #selector(Coordinator.clicked(_:))
        )
        button.allowsMixedState = true
        button.controlSize = .regular
        button.setAccessibilityLabel(accessibilityLabel)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .vertical)
        applyState(to: button)
        return button
    }

    public func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.onToggle = onToggle
        nsView.setAccessibilityLabel(accessibilityLabel)
        applyState(to: nsView)
    }

    private func applyState(to button: NSButton) {
        let target: NSControl.StateValue = switch state {
        case .off: .off
        case .mixed: .mixed
        case .on: .on
        }
        if button.state != target {
            button.state = target
        }
    }

    @MainActor
    public final class Coordinator: NSObject {
        var onToggle: () -> Void

        init(onToggle: @escaping () -> Void) {
            self.onToggle = onToggle
        }

        @objc func clicked(_ sender: NSButton) {
            onToggle()
        }
    }
}
