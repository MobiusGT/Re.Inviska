import SwiftUI

struct WorkflowSettingsSections: View {
    @Bindable var model: AppViewModel

    var body: some View {
        Section("Files & Inspection") {
            Toggle("Expand files to show tracks", isOn: $model.preferences.autoExpandFiles)
            Toggle("Detect tags and cuesheets when adding files", isOn: $model.preferences.detectTagsAndCuesheets)
            Toggle("Remember output directory", isOn: $model.preferences.rememberOutputDirectory)
            Toggle("Restore file list at relaunch", isOn: $model.preferences.restoreFileListAtRelaunch)
        }
        .controlSize(.mini)

        Section("Workflow") {
            Toggle(isOn: $model.preferences.allowConcurrentSSDExtraction) {
                Text("Extract up to 2 files concurrently on internal SSDs")
                Text("External drives, hard disks and network volumes stay at one file at a time.")
            }
            Toggle("Send completion notification in background", isOn: $model.preferences.sendCompletionNotification)
        }
        .controlSize(.mini)

        SelectionPresetsSection(model: model)
    }
}

private struct SelectionPresetsSection: View {
    let model: AppViewModel
    @State private var deletion: SelectionPreset?

    var body: some View {
        let presets = model.preferences.savedSelectionPresets
        Section("Selection Presets") {
            if presets.isEmpty {
                Text("Create a preset from the Presets menu in the main window.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Auto-Apply to New Files", selection: Binding(
                    get: { model.activeAutoApplySelectionPreset?.id },
                    set: model.setAutoApplySelectionPreset
                )) {
                    Text("None").tag(nil as UUID?)
                    ForEach(presets) { preset in
                        Text(preset.name).tag(preset.id)
                    }
                }
                .pickerStyle(.menu)

                ForEach(presets) { preset in
                    HStack {
                        Text(preset.name)
                            .lineLimit(1)
                            .help(preset.name)
                        if preset.id == model.preferences.autoApplySelectionPresetID {
                            Label("Auto-Apply", systemImage: "checkmark")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                        Spacer()
                        Button("Delete \(preset.name)…", systemImage: "trash", role: .destructive) {
                            deletion = preset
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Delete \(preset.name)…")
                    }
                }
            }
        }
        .confirmationDialog("Delete “\(deletion?.name ?? "")”?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { preset in
            Button("Delete Preset", role: .destructive) { model.deleteSelectionPreset(id: preset.id) }
        }
    }
}
