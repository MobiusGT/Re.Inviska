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

            HStack {
                Button("Copy All") {
                    let fullText = model.logs.map(format).joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(fullText, forType: .string)
                }
                .disabled(model.logs.isEmpty)

                Button("Clear Log") {
                    model.clearLogs()
                }
                .disabled(model.logs.isEmpty)

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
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
