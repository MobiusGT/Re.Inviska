import AppKit
import SwiftUI

public struct ExtractionProgressSheet: View {
    @Bindable var model: AppViewModel
    @State private var isLogExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerView

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(model.currentFileName.isEmpty ? "Preparing…" : model.currentFileName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(Int((model.currentFileProgress * 100).rounded()))%")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: model.currentFileProgress, total: 1.0)
                    .progressViewStyle(.linear)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("File \(max(model.currentFileIndex, 1)) of \(max(model.totalFilesInBatch, 1))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Text("\(Int((model.overallBatchProgress * 100).rounded()))%")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: model.overallBatchProgress, total: 1.0)
                    .progressViewStyle(.linear)
            }

            DisclosureGroup("Extraction Log (\(model.logs.count))", isExpanded: $isLogExpanded) {
                logScrollView
                    .padding(.top, 6)
            }

            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    Button("Copy Log") {
                        copyLogToPasteboard()
                    }
                    .disabled(model.logs.isEmpty)

                    CopyCommandButton(command: model.lastExecutedCommand)

                    Spacer()

                    if model.isExtracting {
                        Button("Cancel", role: .cancel) {
                            model.cancelExtraction()
                        }
                    } else {
                        Button("Reveal in Finder") {
                            model.revealLastOutputInFinder()
                        }

                        Button("Done") {
                            model.dismissProgressSheet()
                        }
                        .buttonStyle(.glassProminent)
                        .keyboardShortcut(.defaultAction)
                    }
                }
                .buttonStyle(.glass)
            }
        }
        .padding(20)
        .frame(width: 560)
        .noInitialFocus()
        .onChange(of: model.batchRunState) { _, newState in
            if case .failed = newState {
                isLogExpanded = true
            } else if case .completedWithWarnings = newState {
                isLogExpanded = true
            }
        }
    }

    private var headerView: some View {
        HStack(spacing: 10) {
            Image(systemName: statusSymbolName)
                .font(.title2)
                .foregroundStyle(statusStyle)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, isActive: model.isExtracting && !reduceMotion)

            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(.headline)
                Text(statusSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }

    private var logScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(model.logs) { entry in
                        Text(formattedLogLine(entry))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(color(for: entry.level))
                            .textSelection(.enabled)
                            .id(entry.id)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 180)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .onChange(of: model.logs.count) { _, _ in
                if let lastID = model.logs.last?.id {
                    proxy.scrollTo(lastID, anchor: .bottom)
                }
            }
        }
    }

    private var statusSymbolName: String {
        switch model.batchRunState {
        case .idle, .running:
            return "arrow.down.doc"
        case .completed:
            return "checkmark.circle.fill"
        case .completedWithWarnings:
            return "exclamationmark.triangle.fill"
        case .failed:
            return "xmark.octagon.fill"
        case .cancelled:
            return "stop.circle.fill"
        }
    }

    private var statusStyle: AnyShapeStyle {
        switch model.batchRunState {
        case .idle, .running:
            return AnyShapeStyle(.tint)
        case .completed:
            return AnyShapeStyle(.green)
        case .completedWithWarnings:
            return AnyShapeStyle(.orange)
        case .failed:
            return AnyShapeStyle(.red)
        case .cancelled:
            return AnyShapeStyle(.secondary)
        }
    }

    private var statusTitle: String {
        switch model.batchRunState {
        case .idle, .running:
            return "Extracting Files…"
        case .completed:
            return "Extraction Complete"
        case .completedWithWarnings(let count):
            return "Completed with Warnings (\(count) file\(count == 1 ? "" : "s"))"
        case .failed(let count):
            return "Extraction Failed (\(count) file\(count == 1 ? "" : "s"))"
        case .cancelled:
            return "Extraction Cancelled"
        }
    }

    private var statusSubtitle: String {
        switch model.batchRunState {
        case .idle, .running:
            return "Running mkvextract in multi-mode GUI progress mode"
        case .completed:
            return "All selected tracks and attachments were extracted cleanly."
        case .completedWithWarnings:
            return "Extraction finished with warnings. Expand the log for details."
        case .failed:
            return "One or more files encountered errors. Inspect the log below."
        case .cancelled:
            return "The active mkvextract process was terminated."
        }
    }

    private func color(for level: LogLevel) -> Color {
        switch level {
        case .command: .secondary
        case .info: .primary
        case .warning: .orange
        case .error: .red
        }
    }

    private func formattedLogLine(_ entry: LogEntry) -> String {
        let tag: String = switch entry.level {
        case .command: "[CMD]"
        case .info: "[INFO]"
        case .warning: "[WARN]"
        case .error: "[ERR]"
        }
        return "\(tag) \(entry.message)"
    }

    private func copyLogToPasteboard() {
        Pasteboard.copy(model.logs.map(formattedLogLine).joined(separator: "\n"))
    }
}
