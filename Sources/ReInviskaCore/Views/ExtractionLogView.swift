import AppKit
import SwiftUI

public struct ExtractionLogView: View {
    @Bindable var model: AppViewModel
    @Environment(\.dismiss) private var dismiss

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Extraction Log & mkvmerge Output")
                    .font(.headline)
                Spacer()
                Text("\(model.logs.count) entries")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            ZStack {
                Color(nsColor: .textBackgroundColor)

                if model.logs.isEmpty {
                    ContentUnavailableView(
                        "No Log Entries Yet",
                        systemImage: "doc.text",
                        description: Text("Commands and output from mkvmerge and mkvextract will appear here.")
                    )
                } else {
                    ScrollViewReader { proxy in
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(model.logs) { entry in
                                    Text(format(entry))
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(color(for: entry.level))
                                        .textSelection(.enabled)
                                        .id(entry.id)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .onAppear {
                            if let lastID = model.logs.last?.id {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            }
                        }
                        .onChange(of: model.logs.count) { _, _ in
                            if let lastID = model.logs.last?.id {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            }
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            )

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button("Copy All") {
                        Pasteboard.copy(model.logs.map(format).joined(separator: "\n"))
                    }
                    .disabled(model.logs.isEmpty)

                    CopyCommandButton(command: model.lastExecutedCommand)

                    Button("Clear Log") {
                        model.clearLogs()
                    }
                    .disabled(model.logs.isEmpty)

                    Spacer()

                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .buttonStyle(.glass)
            }
        }
        .padding(20)
        .frame(width: 680, height: 420)
        .noInitialFocus()
        .onExitCommand {
            dismiss()
        }
        .background(
            Button("") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .hidden()
        )
    }

    private func format(_ entry: LogEntry) -> String {
        let time = entry.timestamp.formatted(date: .omitted, time: .standard)
        let tag: String = switch entry.level {
        case .command: "CMD"
        case .info: "INFO"
        case .warning: "WARN"
        case .error: "ERR"
        }
        return "[\(time)] [\(tag)] \(entry.message)"
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .command: .secondary
        case .info: .primary
        case .warning: .orange
        case .error: .red
        }
    }
}

// MARK: - Copy Command

enum Pasteboard {
    @MainActor
    static func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}

/// Copies a shell-escaped `mkvextract` command (display/clipboard only, never executed) and shows
/// "Copied" for about 1.5 s. Disabled while `command` is `nil`.
struct CopyCommandButton: View {
    let command: String?
    @State private var copyCount = 0
    @State private var isShowingConfirmation = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            guard let command else { return }
            Pasteboard.copy(command)
            copyCount += 1
            AccessibilityNotification.Announcement("Command copied").post()
        } label: {
            // The hidden widest label keeps the button from resizing when its title flips.
            ZStack {
                Label("Copy Command", systemImage: "doc.on.doc").hidden()
                Label(
                    isShowingConfirmation ? "Copied" : "Copy Command",
                    systemImage: isShowingConfirmation ? "checkmark" : "doc.on.doc"
                )
                .contentTransition(.symbolEffect(.replace))
            }
        }
        .disabled(command == nil)
        .help(command == nil ? "No mkvextract command has run yet" : "Copy the last mkvextract command line")
        .animation(ThemeMotion.valueChange(reduceMotion: reduceMotion), value: isShowingConfirmation)
        .task(id: copyCount) {
            guard copyCount > 0 else { return }
            isShowingConfirmation = true
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            isShowingConfirmation = false
        }
    }
}
