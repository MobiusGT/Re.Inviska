import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The log presents from the frontmost sheet. Wait for dismissal before retrying,
/// since the next run may use a different presentation style.
struct ExtractionLogSheet: ViewModifier {
    let model: AppViewModel
    let inClassicSheet: Bool
    @State private var retryOnDismiss = false

    func body(content: Content) -> some View {
        let presented = Binding(
            get: { model.isShowingLogSheet && model.isShowingProgressSheet == inClassicSheet },
            set: { model.isShowingLogSheet = $0 }
        )
        content.sheet(isPresented: presented, onDismiss: {
            if retryOnDismiss {
                retryOnDismiss = false
                model.retryFailedExtractions()
            }
        }) {
            ExtractionLogView(model: model, onRetry: { retryOnDismiss = true })
                .reInviskaTheme(model)
        }
    }
}

struct SaveLogButton: View {
    let model: AppViewModel
    @State private var failure: String?

    var body: some View {
        Button(localized("Save Log…")) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Re.Inviska Extraction Log.txt"
            panel.allowedContentTypes = [.plainText]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try model.saveExtractionLog(to: url)
            } catch {
                failure = error.localizedDescription
            }
        }
        .disabled(model.logs.isEmpty)
        .alert(localized("Couldn’t Save Log"), isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {} message: {
            Text(failure ?? "")
        }
    }
}

public struct ExtractionLogView: View {
    @Bindable var model: AppViewModel
    @Environment(\.dismiss) private var dismiss

    private let onRetry: (() -> Void)?

    public init(model: AppViewModel, onRetry: (() -> Void)? = nil) {
        self.model = model
        self.onRetry = onRetry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(localized("Extraction Log & mkvmerge Output"))
                    .font(.headline)
                Spacer()
                Text("\(model.logs.count) entries")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if !model.missingFontsByFileName.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(localized("Missing ASS Fonts"), systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(.orange)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(model.missingFontsByFileName.keys.sorted(), id: \.self) { file in
                                Text("\(file) — \(model.missingFontsByFileName[file, default: []].joined(separator: ", "))")
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxHeight: 64)
                }
                .padding(10)
                .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 8))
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
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(model.logs) { entry in
                                    Text(verbatim: format(entry))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(color(for: entry.level))
                                        .textSelection(.enabled)
                                        .id(entry.id)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .defaultScrollAnchor(.topLeading, for: .alignment)
                        .onAppear {
                            if let lastID = model.logs.last?.id {
                                proxy.scrollTo(lastID)
                            }
                        }
                        .onChange(of: model.logs.count) { _, _ in
                            if let lastID = model.logs.last?.id {
                                proxy.scrollTo(lastID)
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
                    Button(localized("Copy All")) {
                        Pasteboard.copy(model.logs.map(format).joined(separator: "\n"))
                    }
                    .disabled(model.logs.isEmpty)

                    CopyCommandButton(command: model.lastExecutedCommand)

                    SaveLogButton(model: model)

                    Button(localized("Clear Log")) {
                        model.clearLogs()
                    }
                    .disabled(model.logs.isEmpty)

                    Spacer()

                    if model.canRetryFailed {
                        Button(localized("Retry Failed")) {
                            dismiss()
                            if let onRetry { onRetry() } else { model.retryFailedExtractions() }
                        }
                    }

                    Button(localized("Done")) {
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                    .tint(model.preferences.accentColor.tintColor)
                    .keyboardShortcut(.defaultAction)
                }
                .buttonStyle(.glass)
                .tint(nil)
            }
        }
        .padding(20)
        .frame(width: 700, height: 420)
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
/// “Copied” for about 1.5 s. Disabled while `command` is `nil`.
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
                Label(localized("Copy Command"), systemImage: "doc.on.doc").hidden()
                Label(
                    isShowingConfirmation ? localized("Copied") : localized("Copy Command"),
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
