import SwiftUI

struct SelectionPresetsMenu: View {
    let model: AppViewModel
    @State private var creating = false
    @State private var deletion: SelectionPreset?

    var body: some View {
        let presets = model.preferences.savedSelectionPresets
        Menu(localized("Presets"), systemImage: "bookmark") {
            if !presets.isEmpty {
                Section(localized("Apply to All Files")) {
                    ForEach(presets) { preset in
                        Button(preset.name) { model.applySelectionPreset(id: preset.id) }
                            .disabled(model.files.isEmpty)
                    }
                }
                Menu(localized("Auto-Apply to New Files")) {
                    Picker("Preset", selection: Binding(
                        get: { model.activeAutoApplySelectionPreset?.id },
                        set: { model.setAutoApplySelectionPreset(id: $0) }
                    )) {
                        Text("None").tag(nil as UUID?)
                        ForEach(presets) { preset in
                            Text(preset.name).tag(preset.id)
                        }
                    }
                    .pickerStyle(.inline)
                }
                Menu(localized("Delete Preset…")) {
                    ForEach(presets) { preset in
                        Button(preset.name) { deletion = preset }
                    }
                }
                Divider()
            }
            Button(localized("New Selection Preset…")) { creating = true }
        }
        .fixedSize()
        .controlSize(.small)
        .help(localized("Selection Presets"))
        .sheet(isPresented: $creating) {
            NewSelectionPresetView(model: model).reInviskaTheme(model)
        }
        .confirmationDialog("Delete “\(deletion?.name ?? "")”?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { preset in
            Button("Delete Preset", role: .destructive) { model.deleteSelectionPreset(id: preset.id) }
        }
    }
}

private struct NewSelectionPresetView: View {
    let model: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rule = SelectionRule()
    @State private var attachments = false
    @State private var chapters = false
    @State private var tags = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicateName: Bool {
        model.preferences.savedSelectionPresets.contains { $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame }
    }

    private var validPattern: Bool {
        guard let pattern = rule.namePattern, !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return true
        }
        return SelectionRule.isValidNamePattern(pattern, isRegex: rule.isRegex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Selection Preset").font(.headline)
            TextField("Preset name", text: $name)
            if duplicateName {
                Text("Choose a unique preset name.").foregroundStyle(.secondary)
            }
            Divider()
            Text("Select tracks matching all specified criteria").font(.subheadline.bold())
            TrackTypePicker(type: $rule.trackType)
            HStack {
                TextField("Language code", text: field(\.language))
                TextField("Codec", text: field(\.codecQuery))
            }
            HStack {
                TextField("Track name contains…", text: field(\.namePattern))
                Toggle("Regex", isOn: $rule.isRegex)
            }
            if !validPattern {
                Label("Invalid regular expression", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)]) {
                ForEach(SelectionTrackFlag.allCases) { flag in
                    Toggle(flag.displayName, isOn: Binding(
                        get: { rule.requiredFlags.contains(flag) },
                        set: { if $0 { rule.requiredFlags.insert(flag) } else { rule.requiredFlags.remove(flag) } }
                    ))
                }
            }
            Divider()
            HStack {
                Toggle("Attachments", isOn: $attachments)
                Toggle("Chapters", isOn: $chapters)
                Toggle("Tags", isOn: $tags)
            }
            Text("Applying a preset replaces the current selection in every loaded file.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(.glass)
                Button("Save Preset") {
                    model.saveSelectionPreset(SelectionPreset(
                        name: trimmedName, rules: rule.hasAnyCriterion ? [rule] : [],
                        selectAttachments: attachments, selectChapters: chapters, selectTags: tags
                    ))
                    dismiss()
                }
                .disabled(trimmedName.isEmpty || duplicateName || !validPattern
                          || !(rule.hasAnyCriterion || attachments || chapters || tags))
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func field(_ path: WritableKeyPath<SelectionRule, String?>) -> Binding<String> {
        Binding(get: { rule[keyPath: path] ?? "" }, set: { rule[keyPath: path] = $0 })
    }
}
