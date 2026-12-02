import AppKit
import SwiftUI

/// Clears initial first-responder focus when a window or sheet opens so no stray focus ring appears.
public struct NoInitialFocusModifier: ViewModifier {
    public init() {}

    public func body(content: Content) -> some View {
        content.background(NoInitialFocusHelper())
    }
}

private struct NoInitialFocusHelper: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(nil)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

public extension View {
    func noInitialFocus() -> some View {
        modifier(NoInitialFocusModifier())
    }
}
