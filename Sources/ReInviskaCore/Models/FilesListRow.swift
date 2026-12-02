import Foundation

public enum FilesListRowID: Hashable, Sendable {
    case fileHeader(UUID)
    case track(fileID: UUID, trackID: Int)
    case chapters(UUID)
    case cuesheet(UUID)
    case tags(UUID)
    case attachmentsHeader(UUID)
    case attachment(fileID: UUID, attachmentID: Int)
}

public enum FilesListRow: Identifiable, Equatable, Sendable {
    case fileHeader(fileID: UUID, fileName: String, isExpanded: Bool, isFirst: Bool)
    case track(fileID: UUID, trackID: Int, title: String, isDefault: Bool, isForced: Bool, isSelected: Bool)
    case chapters(fileID: UUID, chaptersCount: Int, isSelected: Bool)
    case cuesheet(fileID: UUID, isSelected: Bool)
    case tags(fileID: UUID, isSelected: Bool)
    case attachmentsHeader(fileID: UUID, count: Int, isExpanded: Bool, selectionState: TriStateSelection)
    case attachment(fileID: UUID, attachmentID: Int, fileName: String, formattedSize: String?, isSelected: Bool)

    public var id: FilesListRowID {
        switch self {
        case .fileHeader(let fileID, _, _, _):
            return .fileHeader(fileID)
        case .track(let fileID, let trackID, _, _, _, _):
            return .track(fileID: fileID, trackID: trackID)
        case .chapters(let fileID, _, _):
            return .chapters(fileID)
        case .cuesheet(let fileID, _):
            return .cuesheet(fileID)
        case .tags(let fileID, _):
            return .tags(fileID)
        case .attachmentsHeader(let fileID, _, _, _):
            return .attachmentsHeader(fileID)
        case .attachment(let fileID, let attachmentID, _, _, _):
            return .attachment(fileID: fileID, attachmentID: attachmentID)
        }
    }
}
