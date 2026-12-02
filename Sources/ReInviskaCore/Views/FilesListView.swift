import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct FilesListView: View {
    @Bindable var model: AppViewModel
    @Environment(\.appearsActive) private var appearsActive
    @FocusState private var isListFocused: Bool
    @State private var isDropTargeted = false

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Files List")
                    .font(.headline)

                if !model.files.isEmpty {
                    Text("(\(model.files.count))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if model.isInspectingFiles {
                    ProgressView()
                        .controlSize(.small)
                    Text("Inspecting…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    Color(nsColor: .textBackgroundColor)

                    if model.files.isEmpty {
                        emptyStateView
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else {
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(model.files) { file in
                                    fileSection(for: file)
                                }
                            }
                            .padding(8)
                            .frame(
                                minWidth: geometry.size.width,
                                minHeight: geometry.size.height,
                                alignment: .topLeading
                            )
                        }
                        .defaultScrollAnchor(.topLeading)
                    }
                    if isDropTargeted {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(0.08))
                            .allowsHitTesting(false)

                        if !model.files.isEmpty {
                            VStack {
                                Spacer()
                                Label("Drop MKV files or folders to add", systemImage: "plus.circle.fill")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(.regularMaterial, in: Capsule())
                                    .padding(.bottom, 14)
                            }
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                        lineWidth: isDropTargeted ? 2 : 1
                    )
            )
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onKeyPress(.delete) {
                guard !model.selectedFileIDs.isEmpty else { return .ignored }
                model.removeSelectedFiles()
                return .handled
            }
            .onKeyPress(.deleteForward) {
                guard !model.selectedFileIDs.isEmpty else { return .ignored }
                model.removeSelectedFiles()
                return .handled
            }
            .onDeleteCommand {
                model.removeSelectedFiles()
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("No Files Loaded", systemImage: "film.stack")
        } description: {
            Text("Drop MKV files or folders here, or press ⌘O")
        } actions: {
            HStack(spacing: 8) {
                Button("Add Files…") {
                    model.presentAddFilesPanel()
                }
                Button("Add Directory…") {
                    model.presentAddDirectoryPanel()
                }
            }
        }
        .padding()
    }

    @ViewBuilder
    private func fileSection(for file: MKVFile) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            fileHeaderRow(for: file)

            if file.isExpanded {
                ForEach(file.tracks) { track in
                    trackRow(file: file, track: track)
                }

                if file.hasChapters {
                    chaptersRow(file: file)
                }

                if model.preferences.detectTagsAndCuesheets && file.hasCuesheet {
                    cuesheetRow(file: file)
                }

                if file.hasTags {
                    tagsRow(file: file)
                }

                if file.hasAttachments {
                    attachmentsSection(for: file)
                }
            }
        }
        .padding(.bottom, 4)
    }

    private func fileHeaderRow(for file: MKVFile) -> some View {
        let isSelected = model.selectedFileIDs.contains(file.id)
        let selectionFill: Color = if isSelected {
            appearsActive ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.14)
        } else {
            .clear
        }

        return HStack(spacing: 6) {
            Button {
                model.toggleFileExpanded(id: file.id)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(file.isExpanded ? 90 : 0))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(file.isExpanded ? "Collapse \(file.fileName)" : "Expand \(file.fileName)")

            Image(systemName: "film")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Text(file.fileName)
                .font(.body.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(selectionFill)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            isListFocused = true
            model.selectFile(id: file.id, extendingSelection: false, rangeSelection: false)
            model.toggleFileExpanded(id: file.id)
        }
        .onTapGesture(count: 1) {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            isListFocused = true
            model.selectFile(
                id: file.id,
                extendingSelection: flags.contains(.command),
                rangeSelection: flags.contains(.shift)
            )
        }
        .contextMenu {
            if model.selectedFileIDs.count > 1 && model.selectedFileIDs.contains(file.id) {
                Button("Remove \(model.selectedFileIDs.count) Selected Files", systemImage: "trash", role: .destructive) {
                    model.removeSelectedFiles()
                }
            } else {
                Button("Remove File", systemImage: "trash", role: .destructive) {
                    model.removeFile(id: file.id)
                }
            }
            Button("Reveal in Finder", systemImage: "folder") {
                model.revealFileInFinder(file)
            }
            Divider()
            Button("Show mkvmerge JSON", systemImage: "curlybraces") {
                model.jsonInspectorFile = file
            }
        }
    }

    private func trackRow(file: MKVFile, track: MKVTrack) -> some View {
        HStack(spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { track.isSelected },
                    set: { model.setTrackSelected(fileID: file.id, trackID: track.id, isSelected: $0) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            Text(track.inviskaRowTitle)
                .font(.body)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if track.isDefault {
                flagBadge("Default")
            }

            if track.isForced {
                flagBadge("Forced")
            }

            Spacer(minLength: 8)
        }
        .padding(.leading, 24)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            model.setTrackSelected(fileID: file.id, trackID: track.id, isSelected: !track.isSelected)
        }
    }

    private func chaptersRow(file: MKVFile) -> some View {
        HStack(spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { file.extractChapters },
                    set: { model.setChaptersSelected(fileID: file.id, isSelected: $0) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            Text("Chapters - Number of Entries: \(file.chaptersCount)")
                .font(.body)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 8)
        }
        .padding(.leading, 24)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            model.setChaptersSelected(fileID: file.id, isSelected: !file.extractChapters)
        }
    }

    private func cuesheetRow(file: MKVFile) -> some View {
        HStack(spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { file.extractCuesheet },
                    set: { model.setCuesheetSelected(fileID: file.id, isSelected: $0) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            Text("Cuesheet")
                .font(.body)
                .lineLimit(1)

            Spacer(minLength: 8)
        }
        .padding(.leading, 24)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            model.setCuesheetSelected(fileID: file.id, isSelected: !file.extractCuesheet)
        }
    }

    private func tagsRow(file: MKVFile) -> some View {
        HStack(spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { file.extractTags },
                    set: { model.setTagsSelected(fileID: file.id, isSelected: $0) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            Text("Tags")
                .font(.body)
                .lineLimit(1)

            Spacer(minLength: 8)
        }
        .padding(.leading, 24)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            model.setTagsSelected(fileID: file.id, isSelected: !file.extractTags)
        }
    }

    @ViewBuilder
    private func attachmentsSection(for file: MKVFile) -> some View {
        HStack(spacing: 6) {
            Button {
                model.toggleAttachmentsExpanded(id: file.id)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(file.isAttachmentsExpanded ? 90 : 0))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(file.isAttachmentsExpanded ? "Collapse attachments" : "Expand attachments")

            TriStateCheckbox(
                state: file.attachmentsSelectionState,
                accessibilityLabel: "Attachments (\(file.attachments.count))"
            ) {
                model.toggleAllAttachments(fileID: file.id)
            }
            .frame(width: 16, height: 16)

            Text("Attachments (\(file.attachments.count))")
                .font(.body)
                .lineLimit(1)
                .onTapGesture {
                    model.toggleAllAttachments(fileID: file.id)
                }

            Spacer(minLength: 8)
        }
        .padding(.leading, 22)
        .padding(.vertical, 2)

        if file.isAttachmentsExpanded {
            ForEach(file.attachments) { attachment in
                HStack(spacing: 6) {
                    Toggle(
                        isOn: Binding(
                            get: { attachment.isSelected },
                            set: { model.setAttachmentSelected(fileID: file.id, attachmentID: attachment.id, isSelected: $0) }
                        )
                    ) {
                        EmptyView()
                    }
                    .toggleStyle(.checkbox)
                    .labelsHidden()

                    Text(attachment.fileName)
                        .font(.body)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if let size = attachment.size, size > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    Spacer(minLength: 8)
                }
                .padding(.leading, 56)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .onTapGesture {
                    model.setAttachmentSelected(
                        fileID: file.id,
                        attachmentID: attachment.id,
                        isSelected: !attachment.isSelected
                    )
                }
            }
        }
    }

    private func flagBadge(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
            )
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task {
            var droppedURLs: [URL] = []
            for provider in fileProviders {
                if let url = await Self.loadFileURL(from: provider) {
                    droppedURLs.append(url)
                }
            }
            if !droppedURLs.isEmpty {
                await model.addURLs(droppedURLs)
            }
        }
        return true
    }

    private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
