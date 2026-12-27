import SwiftUI
import UniformTypeIdentifiers

/// Finder requests the representation lazily. A VobSub track travels as one
/// folder so the receiver never gets a .sub without its companion .idx.
struct FinderExport: Transferable {
    let model: AppViewModel
    let fileID: UUID
    let item: DragExportItem
    let name: String
    let isFolder: Bool

    @MainActor
    init(model: AppViewModel, file: MKVFile, item: DragExportItem) {
        self.model = model
        self.fileID = file.id
        self.item = item
        let preferences = model.preferences
        switch item {
        case .track(let track):
            let filename = FilenameFormatter.trackFilename(baseName: file.baseName, track: track, preferences: preferences)
            isFolder = !CodecExtensionMapper.mapping(for: track).companionExtensions.isEmpty
            name = isFolder ? (filename as NSString).deletingPathExtension : filename
        case .attachment(let attachment):
            name = FilenameFormatter.attachmentFilename(for: attachment)
            isFolder = false
        case .chapters:
            name = FilenameFormatter.chaptersFilename(
                baseName: file.baseName, format: preferences.chapterFormat, exportFormat: preferences.chapterExportFormat
            )
            isFolder = false
        case .tags:
            name = FilenameFormatter.tagsFilename(baseName: file.baseName)
            isFolder = false
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .folder) { value in
            try await value.export()
        }
        .exportingCondition { $0.isFolder }
        .suggestedFileName { $0.name }

        FileRepresentation(exportedContentType: .data) { value in
            try await value.export()
        }
        .exportingCondition { !$0.isFolder }
        .suggestedFileName { $0.name }
    }

    @MainActor
    private func export() async throws -> SentTransferredFile {
        do {
            let result = try await model.exportItemForDrag(item, from: fileID)
            model.retainFinderExport(result)
            if isFolder && result.companionFileURLs.isEmpty {
                throw TrackDragExportError.outputNotProduced
            }
            return SentTransferredFile(isFolder ? result.stagingDirectory : result.exportedFileURL)
        } catch {
            if !Task.isCancelled { model.alertErrorMessage = error.localizedDescription }
            throw error
        }
    }
}
