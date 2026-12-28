import SwiftUI

public struct BatchExtractColumnView: View {
    @Bindable var model: AppViewModel

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(localized("Batch Extract")).font(.headline)
                    Spacer()
                    SelectionPresetsMenu(model: model)
                }

                ZStack {
                    Color(nsColor: .textBackgroundColor)

                    if model.batchExtractItems.isEmpty {
                        Text(localized("Load files to select tracks in batch"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(12)
                    } else {
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 4) {
                                TrackNameMatchView(model: model)
                                Divider()
                                BatchSectionHeader(title: localized("By Track Number"))

                                ForEach(model.batchExtractItems) { item in
                                    BatchToggleRow(title: item.title, state: item.selectionState) {
                                        model.toggleBatchItem(item.key)
                                    }
                                }

                                if !model.batchLanguageFlagItems.isEmpty {
                                    Divider()
                                        .padding(.vertical, 4)

                                    BatchSectionHeader(title: localized("By Language & Flag"))

                                    ForEach(model.batchLanguageFlagItems) { item in
                                        BatchToggleRow(title: item.title, state: item.selectionState) {
                                            model.toggleBatchLanguageFlagItem(item.key)
                                        }
                                    }
                                }
                                if !model.batchCodecItems.isEmpty {
                                    Divider().padding(.vertical, 4)
                                    BatchSectionHeader(title: localized("By Codec"))
                                    ForEach(model.batchCodecItems) { item in
                                        BatchToggleRow(title: item.title, state: item.selectionState) {
                                            model.toggleBatchCodecItem(item.key)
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

            HStack(spacing: 12) {
                Toggle(localized("Timecodes"), isOn: $model.extractTimecodes)
                    .help("Extract timecodes for selected tracks")
                Toggle(localized("Cues"), isOn: $model.extractCues)
                    .help("Extract cues for selected tracks")
            }
            .toggleStyle(.checkbox)
        }
        .frame(width: 240)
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
                .help(title)

            Spacer(minLength: 4)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture(perform: onToggle)
    }
}

private struct TrackNameMatchView: View {
    let model: AppViewModel
    @State private var query = ""
    @State private var isRegex = false
    @State private var type: MKVTrackType?

    var body: some View {
        DisclosureGroup(localized("Track Name Match")) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(isRegex ? "Regular expression" : "Contains…", text: $query)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    TrackTypePicker(type: $type).labelsHidden()
                    Toggle("Regex", isOn: $isRegex)
                }
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if SelectionRule.isValidNamePattern(query, isRegex: isRegex) {
                        let count = model.matchingTrackCount(forNameQuery: query, isRegex: isRegex, trackType: type)
                        BatchToggleRow(
                            title: count == 1 ? "1 matching track" : "\(count) matching tracks",
                            state: model.selectionState(matchingTrackName: query, isRegex: isRegex, trackType: type)
                        ) {
                            model.toggleTracks(matchingName: query, isRegex: isRegex, trackType: type)
                        }
                        .disabled(count == 0)
                    } else {
                        Label("Invalid expression", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .controlSize(.small)
            .padding(.vertical, 4)
        }
    }
}

struct TrackTypePicker: View {
    @Binding var type: MKVTrackType?

    var body: some View {
        Picker("Track type", selection: $type) {
            Text("All types").tag(nil as MKVTrackType?)
            ForEach(MKVTrackType.allCases, id: \.self) { type in
                Text(type.rawValue.capitalized).tag(type)
            }
        }
    }
}
