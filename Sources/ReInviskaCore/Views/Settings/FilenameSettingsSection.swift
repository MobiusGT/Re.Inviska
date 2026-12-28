import SwiftUI

struct FilenameSettingsSection: View {
    @Binding var preferences: ExtractionPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section(localized("Filenames")) {
            Picker(localized("Filename Style"), selection: $preferences.filenameStyle) {
                ForEach(FilenameStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            Picker(localized("Language Code Format"), selection: $preferences.languageCodeFormat) {
                ForEach(LanguageCodeFormat.allCases) { format in
                    Text(format.displayName).tag(format)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                if preferences.filenameStyle.isBuiltInPreset {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(localized("Include track name"), isOn: $preferences.includeTrackNameInFilenames)
                        Toggle(localized("Append .forced to forced tracks"), isOn: $preferences.appendForcedTag)
                    }
                    .transition(disclosure)
                }
                if preferences.filenameStyle == .mediaServer {
                    MediaServerTags(preferences: $preferences)
                        .transition(disclosure)
                } else if preferences.filenameStyle == .customTemplate {
                    TemplateEditor(template: $preferences.customFilenameTemplate)
                        .transition(disclosure)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .animation(ThemeMotion.progressTray(reduceMotion: reduceMotion), value: preferences.filenameStyle)

            FilenamePreviewRow(preferences: preferences)
        }
        .pickerStyle(.menu)
    }

    private var disclosure: AnyTransition {
        reduceMotion ? .opacity : .offset(y: -6).combined(with: .opacity)
    }
}

private struct MediaServerTags: View {
    @Binding var preferences: ExtractionPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Toggle(localized("Include SDH tag"), isOn: $preferences.includeSDHTag)
            Picker(localized("SDH tag style"), selection: $preferences.sdhTagStyle) {
                ForEach(MediaServerSDHTagStyle.allCases) { style in
                    Text(style.displayName).tag(style)
                }
            }
            .controlSize(.regular)
            .disabled(!preferences.includeSDHTag)
            Text("Without a language code, .hi falls back to .sdh.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle(localized("Include .commentary tag"), isOn: $preferences.includeCommentaryTag)
            Toggle(localized("Include .default tag"), isOn: $preferences.includeDefaultTag)
        }
    }
}

private struct TemplateEditor: View {
    @Binding var template: String
    @State private var selection: TextSelection?
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(localized("Custom template"))
                Spacer()
                Button(localized("Reset Default")) {
                    FilenameTemplateEditing.reset(&template, selection: &selection)
                }
                .disabled(template == ExtractionPreferences.defaultCustomFilenameTemplate)
            }
            TextField(localized("Custom template"), text: $template, selection: $selection)
                .labelsHidden()
                .font(.system(.body, design: .monospaced))
                .controlSize(.regular)
                .textFieldStyle(.roundedBorder)
                .focused($editing)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(FilenameTemplateEditing.tokens, id: \.self) { token in
                    Button {
                        FilenameTemplateEditing.insert(token, into: &template, selection: &selection)
                        editing = true
                    } label: {
                        Text(token)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity)
                    }
                    .help("Insert \(token)")
                }
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.small)
    }
}

enum FilenameTemplateEditing {
    static let tokens = [
        "{base}", "{id}", "{type}", "{typeIndex}", "{lang}", "{name}",
        "{codec}", "{forced}", "{sdh}", "{commentary}", "{default}", "{ext}"
    ]

    static func reset(_ text: inout String, selection: inout TextSelection?) {
        text = ExtractionPreferences.defaultCustomFilenameTemplate
        selection = nil
    }

    static func insert(_ token: String, into text: inout String, selection: inout TextSelection?) {
        let range: Range<String.Index>
        if case .selection(let selected) = selection?.indices,
           selected.upperBound <= text.endIndex,
           selected.lowerBound.samePosition(in: text) != nil,
           selected.upperBound.samePosition(in: text) != nil {
            range = selected
        } else {
            range = text.endIndex..<text.endIndex
        }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound) + token.count
        text.replaceSubrange(range, with: token)
        let caret = text.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) ?? text.endIndex
        selection = TextSelection(insertionPoint: caret)
    }
}

struct FilenamePreviewRow: View {
    let preferences: ExtractionPreferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(localized("Preview"))
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(Self.samples(for: preferences.filenameStyle)) { track in
                let path = FilenameFormatter.previewRelativeOutputPath(preferences: preferences, track: track)
                Text(path)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .contentTransition(reduceMotion ? .opacity : .interpolate)
                    .animation(ThemeMotion.valueChange(reduceMotion: reduceMotion), value: path)
                    .help(path)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    nonisolated static func samples(for style: FilenameStyle) -> [MKVTrack] {
        switch style {
        case .inviskaClassic:
            [FilenameFormatter.previewTrack]
        case .mediaServer, .customTemplate:
            [FilenameFormatter.previewTrack, FilenameFormatter.previewSDHTrack, FilenameFormatter.previewCommentaryTrack]
        }
    }
}
