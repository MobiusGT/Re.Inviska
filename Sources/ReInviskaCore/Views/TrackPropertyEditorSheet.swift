import SwiftUI

struct TrackPropertyEditorSheet: View {
    let model: AppViewModel
    let showLog: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editLanguage = false
    @State private var language = "eng"
    @State private var defaultFlag: Bool?
    @State private var nameAction = NameAction.unchanged
    @State private var name = ""
    @State private var forcedFlag: Bool?
    @State private var awaitingConfirmation = false
    @State private var pending: [FilePropertyEditPlan] = []
    @State private var work: Task<Void, Never>?
    @State private var completion: MKVPropEditBatchResult?

    private enum NameAction { case unchanged, set, clear }

    private var patch: TrackPropertyEditPatch {
        let change: TrackNameChange? = switch nameAction {
        case .unchanged: nil
        case .set: .set(name)
        case .clear: .clear
        }
        return TrackPropertyEditPatch(
            language: editLanguage ? language : nil, isDefault: defaultFlag,
            nameChange: change, isForced: forcedFlag
        )
    }

    var body: some View {
        let plans = work == nil ? model.previewTrackPropertyEdits(patch: patch) : pending
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Edit Track Headers").font(.title2.bold())
                fields
                Label {
                    Text("mkvpropedit changes the source files in place. It creates no copies or backups.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.callout.weight(.medium))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor))
            .disabled(work != nil || completion != nil)
            Divider()
            if let completion {
                resultBanner(completion)
            } else {
                HeaderDiffPreview(plans: plans, validationError: patch.validationError)
            }
            Divider()
            footer(plans)
        }
        .frame(width: 680, height: 580)
        .noInitialFocus()
        .interactiveDismissDisabled(work != nil)
        .alert("Apply changes in place?", isPresented: $awaitingConfirmation, presenting: pending) { confirmed in
            Button("Apply Changes In Place", role: .destructive) {
                work = Task {
                    completion = await model.applyTrackPropertyEdits(plans: confirmed)
                    work = nil
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { confirmed in
            Text("This will update \(confirmed.countDescription) in place. No backup will be created. This cannot be undone.")
        }
    }

    private var fields: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                Text("Language")
                HStack {
                    Toggle("Change", isOn: $editLanguage)
                    TextField("Language code", text: $language, prompt: Text("eng or zh-TW"))
                        .labelsHidden()
                        .frame(width: 120)
                        .disabled(!editLanguage)
                    Menu("Common Codes") {
                        ForEach(["eng", "jpn", "spa", "fre", "ger", "zho", "ita", "kor", "por", "und"], id: \.self) { code in
                            Button("\(code) — \(languageName(code))") {
                                language = code
                                editLanguage = true
                            }
                        }
                    }
                    .fixedSize()
                    if let code = patch.language {
                        Text(languageName(code)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            GridRow {
                Text("Default")
                FlagPicker(flag: "Default", value: $defaultFlag)
            }
            GridRow {
                Text("Track Name")
                Picker("Track Name", selection: $nameAction) {
                    Text("Unchanged").tag(NameAction.unchanged)
                    Text("Set Name").tag(NameAction.set)
                    Text("Clear Name").tag(NameAction.clear)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }
            if nameAction == .set {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    TextField("New track name", text: $name).labelsHidden()
                }
            }
            GridRow {
                Text("Forced")
                FlagPicker(flag: "Forced", value: $forcedFlag)
            }
        }
        .textFieldStyle(.roundedBorder)
    }

    private func languageName(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: Locale.canonicalLanguageIdentifier(from: code)) ?? ""
    }

    private func resultBanner(_ result: MKVPropEditBatchResult) -> some View {
        let clean = !result.wasCancelled && result.refusal == nil && result.failureCount == 0
            && result.warningCount == 0 && result.refreshFailureCount == 0
        return Label {
            Text(result.summary)
        } icon: {
            Image(systemName: clean ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(clean ? Color.green : Color.orange)
        }
        .font(.headline)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func footer(_ plans: [FilePropertyEditPlan]) -> some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                if let work {
                    ProgressView().controlSize(.small)
                    Text("Updating track headers…")
                    Spacer()
                    Button("Cancel", role: .cancel) { work.cancel() }
                        .buttonStyle(.glass)
                } else if completion != nil {
                    Button("View Log") {
                        showLog()
                        dismiss()
                    }
                    .buttonStyle(.glass)
                    Spacer()
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.glassProminent)
                } else {
                    Spacer()
                    Button("Cancel", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.glass)
                    Button("Apply Changes In Place…") {
                        pending = plans
                        awaitingConfirmation = true
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(plans.isEmpty || !model.canEditTrackProperties)
                }
            }
            .tint(model.preferences.accentColor.tintColor)
            .padding(16)
        }
    }
}

private struct FlagPicker: View {
    let flag: String
    @Binding var value: Bool?

    var body: some View {
        Picker(flag, selection: $value) {
            Text("Unchanged").tag(nil as Bool?)
            Text("Set \(flag)").tag(true)
            Text("Clear \(flag)").tag(false)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }
}

private extension Array where Element == FilePropertyEditPlan {
    var countDescription: String {
        let tracks = changedTrackCount
        return "\(tracks) \(tracks == 1 ? "track" : "tracks") across \(count) \(count == 1 ? "file" : "files")"
    }
}

private struct HeaderDiffPreview: View {
    let plans: [FilePropertyEditPlan]
    let validationError: String?

    private func displayValue(_ value: String, for field: TrackPropertyFieldDiff) -> String {
        guard case .name = field.change else { return value }
        return value.isEmpty ? "No name" : "“\(value)”"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if plans.isEmpty {
                Text(validationError ?? "No changes to apply")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("Will update \(plans.countDescription) in place")
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(plans, id: \.fileID) { plan in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(plan.fileURL.lastPathComponent).bold()
                                Text(plan.fileURL.deletingLastPathComponent().path)
                                    .font(.caption).foregroundStyle(.secondary)
                                ForEach(plan.tracks, id: \.trackID) { track in
                                    Text("\(track.trackLabel) · ID \(track.trackID)").font(.subheadline.bold())
                                    Grid(alignment: .leading, horizontalSpacing: 12) {
                                        ForEach(track.fields, id: \.field) { field in
                                            GridRow {
                                                Text(field.field).foregroundStyle(.secondary)
                                                    .frame(width: 84, alignment: .leading)
                                                Text(verbatim: displayValue(field.before, for: field))
                                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                                Image(systemName: "arrow.right").accessibilityLabel("changes to")
                                                Text(verbatim: displayValue(field.after, for: field))
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                    }
                                }
                                DisclosureGroup("Command Preview") {
                                    Text(verbatim: plan.shellEscapedCommand)
                                        .font(.system(.caption, design: .monospaced))
                                }
                                Divider()
                            }
                            .textSelection(.enabled)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
