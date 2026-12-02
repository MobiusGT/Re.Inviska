import Combine
import Foundation

/// Mirrors dynamic flags into an `ObservableObject` observed by the `App` scene so macOS menu bar items
/// reliably update their enabled state and labels on macOS 26.
@MainActor
public final class MenuState: ObservableObject {
    @Published public private(set) var hasFiles: Bool = false
    @Published public private(set) var canBeginExtraction: Bool = false
    @Published public private(set) var isExtracting: Bool = false
    @Published public private(set) var isShowingLog: Bool = false

    public init() {}

    public func update(
        hasFiles: Bool,
        canBeginExtraction: Bool,
        isExtracting: Bool,
        isShowingLog: Bool
    ) {
        if self.hasFiles != hasFiles { self.hasFiles = hasFiles }
        if self.canBeginExtraction != canBeginExtraction { self.canBeginExtraction = canBeginExtraction }
        if self.isExtracting != isExtracting { self.isExtracting = isExtracting }
        if self.isShowingLog != isShowingLog { self.isShowingLog = isShowingLog }
    }
}
