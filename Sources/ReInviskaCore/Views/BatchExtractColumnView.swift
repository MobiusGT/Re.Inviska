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
                                ForEach(model.batchExtractItems) { item in
                                    HStack(spacing: 6) {
                                        TriStateCheckbox(
                                            state: item.selectionState,
                                            accessibilityLabel: item.title
                                        ) {
                                            model.toggleBatchItem(item.key)
                                        }
                                        .frame(width: 16, height: 16)

                                        Text(item.title)
                                            .font(.body)
                                            .lineLimit(1)

                                        Spacer(minLength: 4)
                                    }
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        model.toggleBatchItem(item.key)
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
}
