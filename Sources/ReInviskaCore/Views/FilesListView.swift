import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct FilesListView: View {
    @Bindable var model: AppViewModel
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isListFocused: Bool
    @State private var isDropTargeted = false
    @State private var search = ""
    @State private var collapsedMatches: Set<UUID> = []
    @State private var fontRequest: FontRequest?
    @State private var installingFont = false
    @State private var fontFeedback: String?
    private let tint = ChromeTint()

    private struct FontRequest {
        let fileID: UUID
        let attachment: MKVAttachment
    }

    private var filtering: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        let files = TrackDisplay.filteredFiles(model.files, query: search, collapsed: collapsedMatches)
        let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        let rows = filtering
            ? AppViewModel.buildVisibleRows(files: files, detectTagsAndCuesheets: model.preferences.detectTagsAndCuesheets)
            : model.visibleFilesListRows
        let canDelete = !model.isExtracting && !model.selectedFileIDs.isEmpty
            && model.selectedFileIDs.allSatisfy { byID[$0] != nil }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(localized("Files List"))
                    .font(.headline)

                if !model.files.isEmpty {
                    Text(filtering ? "\(files.count) of \(model.files.count)" : "(\(files.count))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if installingFont {
                    ProgressView().controlSize(.small)
                    Text(localized("Installing font…")).font(.caption)
                }

                if model.isInspectingFiles {
                    ProgressView()
                        .controlSize(.small)
                    Text(localized("Inspecting…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .frame(minHeight: 20)

            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    Color(nsColor: .textBackgroundColor)

                    if model.files.isEmpty {
                        emptyStateView
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else if files.isEmpty {
                        ContentUnavailableView.search(text: search)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else {
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 1) {
                                ForEach(rows) { row in
                                    rowView(for: row, files: byID, canDeleteSelection: canDelete)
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
                    dropTargetOverlay(size: geometry.size)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isDropTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: .separatorColor)),
                        lineWidth: isDropTargeted ? 2 : 1
                    )
                    .animation(ThemeMotion.dropHover(reduceMotion: reduceMotion), value: isDropTargeted)
            }
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onKeyPress(.delete) {
                guard canDelete else { return .ignored }
                model.removeSelectedFiles()
                return .handled
            }
            .onKeyPress(.deleteForward) {
                guard canDelete else { return .ignored }
                model.removeSelectedFiles()
                return .handled
            }
            .onDeleteCommand {
                if canDelete { model.removeSelectedFiles() }
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleDrop(providers: providers)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .searchable(text: $search, placement: .toolbar, prompt: "Filter files and tracks")
        .onChange(of: search) { collapsedMatches.removeAll() }
        .confirmationDialog("Install Font?", isPresented: Binding(
            get: { fontRequest != nil }, set: { if !$0 { fontRequest = nil } }
        ), presenting: fontRequest) { request in
            Button("Install Font") { installFont(request) }
        } message: { request in
            Text("Install \(request.attachment.fileName) for this user? Existing files follow the \(model.preferences.existingFileBehavior.displayName) policy.")
        }
        .alert("Font Installation", isPresented: Binding(
            get: { fontFeedback != nil }, set: { if !$0 { fontFeedback = nil } }
        )) {} message: {
            Text(fontFeedback ?? "")
        }
    }

    private func installFont(_ request: FontRequest) {
        installingFont = true
        Task {
            defer { installingFont = false }
            do {
                switch try await model.installFont(request.attachment, from: request.fileID) {
                case .installed(let url): fontFeedback = "Installed \(url.lastPathComponent)."
                case .alreadyInstalled(let url): fontFeedback = "\(url.lastPathComponent) is already installed."
                case .skipped(let reason): fontFeedback = "Skipped. \(reason)"
                case .rejected(let reason), .failed(let reason): fontFeedback = "Couldn’t install font. \(reason)"
                }
            } catch {
                fontFeedback = error.localizedDescription
            }
        }
    }

    /// Drag-hover tint plus a floating Liquid Glass pill over the (still crisp, opaque) list content.
    /// The animation is scoped to this overlay so list rows never animate with the hover state.
    private func dropTargetOverlay(size: CGSize) -> some View {
        ZStack(alignment: .bottom) {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.tint.opacity(0.08))
                    .transition(.opacity)

                if !model.files.isEmpty {
                    Label("Drop MKV files or folders to add", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .glassEffect(.regular.tint(tint(model)).interactive(), in: .capsule)
                        .padding(.bottom, 14)
                        .transition(reduceMotion ? .identity : .move(edge: .bottom))
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .animation(ThemeMotion.dropHover(reduceMotion: reduceMotion), value: isDropTargeted)
    }

    private func toggleExpanded(fileID: UUID) {
        withAnimation(ThemeMotion.disclosure(reduceMotion: reduceMotion)) {
            if filtering {
                if !collapsedMatches.insert(fileID).inserted { collapsedMatches.remove(fileID) }
            } else {
                model.toggleFileExpanded(id: fileID)
            }
        }
    }

    private var emptyStateView: some View {
        ContentUnavailableView {
            Label("No Files Loaded", systemImage: "film.stack")
        } description: {
            Text(localized("Drop MKV files or folders here, or press ⌘O"))
        } actions: {
            HStack(spacing: 8) {
                Button("Add Files…") {
                    model.presentAddFilesPanel()
                }
                Button("Add Directory…") {
                    model.presentAddDirectoryPanel()
                }
            }
            .buttonStyle(.glass)
        }
        .padding()
    }

    @ViewBuilder
    private func rowView(for row: FilesListRow, files: [UUID: MKVFile], canDeleteSelection: Bool) -> some View {
        switch row {
        case .fileHeader(let fileID, let fileName, let isExpanded, let isFirst):
            let isSelected = model.selectedFileIDs.contains(fileID)
            let multiSelectedCount = (canDeleteSelection && isSelected && model.selectedFileIDs.count > 1) ? model.selectedFileIDs.count : 0
            FileHeaderRowView(
                fileName: fileName,
                isExpanded: isExpanded,
                isFirst: isFirst,
                isSelected: isSelected,
                multiSelectedCount: multiSelectedCount,
                appearsActive: appearsActive,
                canRemove: !model.isExtracting,
                onToggleExpanded: { toggleExpanded(fileID: fileID) },
                onSingleTap: { extending, range in
                    isListFocused = true
                    model.selectFile(id: fileID, extendingSelection: extending, rangeSelection: range)
                },
                onDoubleTap: {
                    isListFocused = true
                    model.selectFile(id: fileID, extendingSelection: false, rangeSelection: false)
                    toggleExpanded(fileID: fileID)
                },
                onRemoveSingle: { model.removeFile(id: fileID) },
                onRemoveSelected: { model.removeSelectedFiles() },
                onRevealInFinder: { model.revealFileInFinder(id: fileID) },
                onShowJSON: { model.presentJSONInspector(forFileID: fileID) },
                copyableCommand: { model.copyableCommand(for: fileID) }
            )
            .equatable()

        case .track(let fileID, let trackID, _, _, _, _):
            if let file = files[fileID], let track = file.tracks.first(where: { $0.id == trackID }) {
                TrackRowView(track: track, density: model.preferences.trackDisplayDensity) {
                    model.setTrackSelected(fileID: fileID, trackID: trackID, isSelected: $0)
                }
                .equatable()
                .draggable(FinderExport(model: model, file: file, item: .track(track)))
            }

        case .chapters(let fileID, let chaptersCount, let isSelected):
            if let file = files[fileID] {
                MetadataCheckboxRowView(
                    title: "Chapters - Number of Entries: \(chaptersCount)",
                    fixedHorizontal: true,
                    isSelected: isSelected,
                    onSetSelected: { model.setChaptersSelected(fileID: fileID, isSelected: $0) }
                )
                .equatable()
                .draggable(FinderExport(model: model, file: file, item: .chapters))
            }

        case .cuesheet(let fileID, let isSelected):
            MetadataCheckboxRowView(
                title: "Cuesheet",
                fixedHorizontal: false,
                isSelected: isSelected,
                onSetSelected: { model.setCuesheetSelected(fileID: fileID, isSelected: $0) }
            )
            .equatable()

        case .tags(let fileID, let isSelected):
            if let file = files[fileID] {
                MetadataCheckboxRowView(
                    title: "Tags",
                    fixedHorizontal: false,
                    isSelected: isSelected,
                    onSetSelected: { model.setTagsSelected(fileID: fileID, isSelected: $0) }
                )
                .equatable()
                .draggable(FinderExport(model: model, file: file, item: .tags))
            }

        case .attachmentsHeader(let fileID, let count, let isExpanded, let selectionState):
            AttachmentsHeaderRowView(
                count: count,
                isExpanded: isExpanded,
                selectionState: selectionState,
                onToggleExpanded: {
                    withAnimation(ThemeMotion.disclosure(reduceMotion: reduceMotion)) {
                        model.toggleAttachmentsExpanded(id: fileID)
                    }
                },
                onToggleAll: { model.toggleAllAttachments(fileID: fileID) }
            )
            .equatable()

        case .attachment(let fileID, let attachmentID, let fileName, let formattedSize, let isSelected):
            if let file = files[fileID], let attachment = file.attachments.first(where: { $0.id == attachmentID }) {
                AttachmentRowView(
                    fileName: fileName,
                    formattedSize: formattedSize,
                    isSelected: isSelected,
                    onSetSelected: { model.setAttachmentSelected(fileID: fileID, attachmentID: attachmentID, isSelected: $0) }
                )
                .equatable()
                .draggable(FinderExport(model: model, file: file, item: .attachment(attachment)))
                .contextMenu {
                    if FontDeduplicator.isFontAttachment(attachment) {
                        Button(localized("Install Font…"), systemImage: "textformat") {
                            fontRequest = FontRequest(fileID: fileID, attachment: attachment)
                        }
                        .disabled(installingFont || !model.isToolsReady || model.isDemoSnapshotMode)
                    }
                }
            }
        }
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

    /// Validates a dragged/dropped `NSItemProvider` payload and returns a standardized local `file://` URL,
    /// rejecting non-file URLs and relative strings (such as `--option` or `@file` payloads).
    nonisolated public static func validatedDroppedFileURL(from item: Any?) -> URL? {
        if let data = item as? Data {
            guard let url = URL(dataRepresentation: data, relativeTo: nil),
                  url.isFileURL else {
                return nil
            }
            let standardized = url.standardizedFileURL
            return standardized.path.hasPrefix("/") ? standardized : nil
        }

        if let url = item as? URL {
            guard url.isFileURL else { return nil }
            let standardized = url.standardizedFileURL
            return standardized.path.hasPrefix("/") ? standardized : nil
        }

        if let str = item as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: trimmed), url.isFileURL {
                let standardized = url.standardizedFileURL
                return standardized.path.hasPrefix("/") ? standardized : nil
            }
            if trimmed.hasPrefix("/") {
                return URL(fileURLWithPath: trimmed).standardizedFileURL
            }
            return nil
        }

        return nil
    }

    private static func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                continuation.resume(returning: Self.validatedDroppedFileURL(from: item))
            }
        }
    }
}

// MARK: - Lightweight Equatable Leaf Row Views

private struct FileHeaderRowView: View, Equatable {
    let fileName: String
    let isExpanded: Bool
    let isFirst: Bool
    let isSelected: Bool
    let multiSelectedCount: Int
    let appearsActive: Bool
    let canRemove: Bool
    let onToggleExpanded: () -> Void
    let onSingleTap: (Bool, Bool) -> Void
    let onDoubleTap: () -> Void
    let onRemoveSingle: () -> Void
    let onRemoveSelected: () -> Void
    let onRevealInFinder: () -> Void
    let onShowJSON: () -> Void
    /// Resolved only inside the context menu item, so the row itself never observes extraction state.
    let copyableCommand: () -> String?

    nonisolated static func == (lhs: FileHeaderRowView, rhs: FileHeaderRowView) -> Bool {
        lhs.fileName == rhs.fileName
            && lhs.isExpanded == rhs.isExpanded
            && lhs.isFirst == rhs.isFirst
            && lhs.isSelected == rhs.isSelected
            && lhs.multiSelectedCount == rhs.multiSelectedCount
            && lhs.appearsActive == rhs.appearsActive
            && lhs.canRemove == rhs.canRemove
    }

    var body: some View {
        let selectionFill: AnyShapeStyle = if isSelected {
            appearsActive ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(Color.secondary.opacity(0.14))
        } else {
            AnyShapeStyle(Color.clear)
        }

        HStack(spacing: 6) {
            Button(action: onToggleExpanded) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse \(fileName)" : "Expand \(fileName)")

            Image(systemName: "film")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Text(fileName)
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
        .padding(.top, isFirst ? 0 : 5)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            onDoubleTap()
        }
        .onTapGesture(count: 1) {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            onSingleTap(flags.contains(.command), flags.contains(.shift))
        }
        .contextMenu {
            if multiSelectedCount > 1 {
                Button("Remove \(multiSelectedCount) Selected Files", systemImage: "trash", role: .destructive) {
                    onRemoveSelected()
                }
                .disabled(!canRemove)
            } else {
                Button("Remove File", systemImage: "trash", role: .destructive) {
                    onRemoveSingle()
                }
                .disabled(!canRemove)
            }
            Button("Reveal in Finder", systemImage: "folder") {
                onRevealInFinder()
            }
            Divider()
            Button("Show mkvmerge JSON", systemImage: "curlybraces") {
                onShowJSON()
            }
            CopyCommandMenuItem(copyableCommand: copyableCommand)
        }
    }
}

/// "Copy mkvextract Command" context menu item. Its own view, so resolving the command (and the
/// observation it registers) stays out of the Equatable row's body.
private struct CopyCommandMenuItem: View {
    let copyableCommand: () -> String?

    var body: some View {
        Button("Copy mkvextract Command", systemImage: "terminal") {
            // Re-resolve on click so the copied command reflects the current checks and preferences.
            if let command = copyableCommand() {
                Pasteboard.copy(command)
            }
        }
        .disabled(copyableCommand() == nil)
    }
}

private struct TrackRowView: View, Equatable {
    let track: MKVTrack
    let density: TrackDisplayDensity
    let onSetSelected: (Bool) -> Void
    @Environment(\.locale) private var locale

    nonisolated static func == (lhs: TrackRowView, rhs: TrackRowView) -> Bool {
        lhs.track == rhs.track && lhs.density == rhs.density
    }

    var body: some View {
        let title = "\(track.type.inviskaLabelPrefix) \(track.typeIndex) · \(track.displayName)"
        let badges = TrackDisplay.badges(track, density: density, locale: locale)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Toggle(title, isOn: Binding(get: { track.isSelected }, set: { onSetSelected($0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    Text(title)
                    badgeStrip(badges, small: false)
                }
                .fixedSize()

                VStack(alignment: .leading, spacing: 2) {
                    Text(title).lineLimit(1).truncationMode(.middle).help(title)
                    badgeStrip(badges, small: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onSetSelected(!track.isSelected) }
        }
        .padding(.leading, 24)
        .padding(.vertical, 3)
        // The two-axis scroll view otherwise proposes unlimited width. Leave the
        // stack's 8-point insets and preserve horizontal scrolling for attachments.
        .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in max(0, width - 16) }
    }

    private func badgeStrip(_ badges: [TrackDisplay.Badge], small: Bool) -> some View {
        HStack(spacing: small ? 3 : 4) {
            ForEach(badges) { badge in
                Text(verbatim: badge.title)
                    .font((small ? Font.caption2 : .caption).weight(.medium))
                    .lineLimit(1)
                    .foregroundStyle(badge.isFlag ? .primary : .secondary)
                    .padding(.horizontal, small ? 4 : 5)
                    .padding(.vertical, small ? 0 : 1)
                    .background {
                        Capsule().fill(badge.isFlag ? AnyShapeStyle(.tint.opacity(0.20)) : AnyShapeStyle(.secondary.opacity(0.13)))
                    }
                    .help(badge.title)
            }
        }
    }
}

private struct MetadataCheckboxRowView: View, Equatable {
    let title: String
    let fixedHorizontal: Bool
    let isSelected: Bool
    let onSetSelected: (Bool) -> Void

    nonisolated static func == (lhs: MetadataCheckboxRowView, rhs: MetadataCheckboxRowView) -> Bool {
        lhs.title == rhs.title
            && lhs.fixedHorizontal == rhs.fixedHorizontal
            && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { isSelected },
                    set: { onSetSelected($0) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            if fixedHorizontal {
                Text(title)
                    .font(.body)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text(title)
                    .font(.body)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
        }
        .padding(.leading, 24)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            onSetSelected(!isSelected)
        }
    }
}

private struct AttachmentsHeaderRowView: View, Equatable {
    let count: Int
    let isExpanded: Bool
    let selectionState: TriStateSelection
    let onToggleExpanded: () -> Void
    let onToggleAll: () -> Void

    nonisolated static func == (lhs: AttachmentsHeaderRowView, rhs: AttachmentsHeaderRowView) -> Bool {
        lhs.count == rhs.count
            && lhs.isExpanded == rhs.isExpanded
            && lhs.selectionState == rhs.selectionState
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggleExpanded) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse attachments" : "Expand attachments")

            TriStateCheckbox(
                state: selectionState,
                accessibilityLabel: "Attachments (\(count))"
            ) {
                onToggleAll()
            }
            .frame(width: 16, height: 16)

            Text("Attachments (\(count))")
                .font(.body)
                .lineLimit(1)
                .onTapGesture {
                    onToggleAll()
                }

            Spacer(minLength: 8)
        }
        .padding(.leading, 22)
        .padding(.vertical, 2)
    }
}

private struct AttachmentRowView: View, Equatable {
    let fileName: String
    let formattedSize: String?
    let isSelected: Bool
    let onSetSelected: (Bool) -> Void

    nonisolated static func == (lhs: AttachmentRowView, rhs: AttachmentRowView) -> Bool {
        lhs.fileName == rhs.fileName
            && lhs.formattedSize == rhs.formattedSize
            && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        HStack(spacing: 6) {
            Toggle(
                isOn: Binding(
                    get: { isSelected },
                    set: { onSetSelected($0) }
                )
            ) {
                EmptyView()
            }
            .toggleStyle(.checkbox)
            .labelsHidden()

            Text(fileName)
                .font(.body)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if let formattedSize {
                Text(formattedSize)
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
            onSetSelected(!isSelected)
        }
    }
}
