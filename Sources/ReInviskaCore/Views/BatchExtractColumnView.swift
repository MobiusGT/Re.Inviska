import SwiftUI

public struct BatchExtractColumnView: View {
    @Bindable var model: AppViewModel

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Batch Extract")
                    .font(.headline)

                ZStack {
                    Color(nsColor: .textBackgroundColor)

                    if model.batchExtractItems.isEmpty {
                        Text("Load files to select tracks in batch")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(12)
                    } else {
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 4) {
                                if showsLanguageFlagSection {
                                    BatchSectionHeader(title: "By Track Number")
                                }

                                ForEach(model.batchExtractItems) { item in
                                    BatchToggleRow(title: item.title, state: item.selectionState) {
                                        model.toggleBatchItem(item.key)
                                    }
                                }

                                if showsLanguageFlagSection {
                                    Divider()
                                        .padding(.vertical, 4)

                                    BatchSectionHeader(title: "By Language & Flag")

                                    ForEach(model.batchLanguageFlagItems) { item in
                                        BatchToggleRow(title: item.title, state: item.selectionState) {
                                            model.toggleBatchLanguageFlagItem(item.key)
                                        }
                                    }
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                )
            }
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 6) {
                Text("For selected tracks:")
                    .font(.headline)

                Toggle("Extract timecodes", isOn: $model.extractTimecodes)
                    .toggleStyle(.checkbox)

                Toggle("Extract cues", isOn: $model.extractCues)
                    .toggleStyle(.checkbox)
            }
            .padding(.top, 2)

            VStack(spacing: 8) {
                Button {
                    model.clearList()
                } label: {
                    Text("Clear List")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.regular)
                .disabled(model.files.isEmpty || model.isExtracting)
                .help("Clear all loaded files (Shift-Command-C)")

                Button {
                    model.beginExtraction()
                } label: {
                    Text("Begin")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!model.canBeginExtraction)
                .help("Begin extracting checked items (Shift-Command-B)")
            }
            .padding(.top, 2)
        }
        .frame(width: 240)
    }

    private var showsLanguageFlagSection: Bool {
        !model.batchLanguageFlagItems.isEmpty
    }
}

/// Small secondary label separating the positional and language/flag Batch Extract lists.
private struct BatchSectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One tri-state Batch Extract row; clicking the title toggles it like the checkbox.
private struct BatchToggleRow: View {
    let title: String
    let state: TriStateSelection
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            TriStateCheckbox(state: state, accessibilityLabel: title, onToggle: onToggle)
                .frame(width: 16, height: 16)

            Text(title)
                .font(.body)
                .lineLimit(1)

            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
    }
}
