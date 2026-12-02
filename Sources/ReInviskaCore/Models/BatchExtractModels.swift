import Foundation

public enum BatchExtractKey: Hashable, Sendable, Identifiable {
    case track(type: MKVTrackType, index: Int)
    case chapters
    case cuesheet
    case tags
    case attachments

    public var id: Self { self }

    public var displayTitle: String {
        switch self {
        case .track(let type, let index):
            "\(type.batchLabelPrefix) \(index)"
        case .chapters:
            "Chapters"
        case .cuesheet:
            "Cuesheet"
        case .tags:
            "Tags"
        case .attachments:
            "Attachments"
        }
    }
}

public struct BatchExtractItem: Identifiable, Equatable, Sendable {
    public let key: BatchExtractKey
    public let selectionState: TriStateSelection

    public var id: BatchExtractKey { key }

    public var title: String { key.displayTitle }

    public init(key: BatchExtractKey, selectionState: TriStateSelection) {
        self.key = key
        self.selectionState = selectionState
    }
}
