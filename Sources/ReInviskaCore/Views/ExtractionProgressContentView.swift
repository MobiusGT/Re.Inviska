import SwiftUI

/// Both presentations read the same run snapshot. Only the host controls placement.
struct ExtractionProgressContentView: View {
    let model: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if model.activeProgressStyle == .classic || model.isExtracting {
                    ProgressStatusSymbol(model: model)
                }
                Text(statusTitle).font(.headline)
                Spacer()
                if let estimate = model.estimatedTimeRemaining {
                    let remaining = Duration.seconds(estimate).formatted(.units(
                        allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2
                    ))
                    Text("About \(remaining) remaining")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 20) {
                meter("Overall · File \(model.currentFileIndex) of \(model.totalFilesInBatch)",
                      value: model.overallBatchProgress)
                meter(model.currentFileName.isEmpty ? "Preparing…" : model.currentFileName,
                      value: model.currentFileProgress)
            }
            .font(.subheadline)

            let summary = model.lastBatchPostProcessingSummary
            if !summary.isEmpty {
                HStack(spacing: 14) {
                    if summary.deduplicatedFontsCount > 0 {
                        Label("Fonts deduplicated · \(summary.deduplicatedFontsCount)", systemImage: "textformat")
                    }
                    if summary.convertedOutputsCount > 0 {
                        Label("Converted · \(summary.convertedOutputsCount)", systemImage: "arrow.triangle.2.circlepath")
                    }
                    if summary.hasMissingFonts {
                        Label("Missing ASS fonts · \(summary.missingFonts.count)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .help("Open the extraction log for details")
                    }
                }
                .font(.caption)
            }

            HStack(spacing: 8) {
                CopyCommandButton(command: model.lastExecutedCommand)
                Button("View Log") { model.isShowingLogSheet = true }
                SaveLogButton(model: model)
                Spacer(minLength: 0)
                if model.isExtracting {
                    Button("Cancel", role: .cancel) { model.cancelExtraction() }
                } else {
                    if model.canRetryFailed {
                        Button("Retry Failed") { model.retryFailedExtractions() }
                    }
                    Button("Reveal in Finder") { model.revealLastOutputInFinder() }
                    Button("Close") {
                        if model.activeProgressStyle == .modern {
                            model.dismissModernProgressTray()
                        } else {
                            model.dismissProgressSheet()
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(model.activeProgressStyle == .classic ? .defaultAction : nil)
                }
            }
            .controlSize(.small)
            .buttonStyle(.glass)
        }
    }

    private func meter(_ label: String, value: Double) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).lineLimit(1).truncationMode(.middle).help(label)
                Spacer(minLength: 4)
                Text(value, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            ProgressView(value: value)
                .progressViewStyle(.linear)
                .accessibilityLabel(label)
        }
        .frame(maxWidth: .infinity)
    }

    private var statusTitle: String {
        switch model.batchRunState {
        case .idle, .running: "Extracting Files…"
        case .completed: "Extraction Complete"
        case .completedWithWarnings(let count): "Completed with Warnings (\(count))"
        case .failed(let count): "Extraction Failed (\(count))"
        case .cancelled: "Extraction Cancelled"
        }
    }
}

struct ProgressStatusSymbol: View {
    let model: AppViewModel

    var body: some View {
        let appearance: (symbol: String, color: Color) = switch model.batchRunState {
        case .idle, .running: ("arrow.down.doc", model.preferences.accentColor.tintColor ?? .accentColor)
        case .completed: ("checkmark.circle.fill", .green)
        case .completedWithWarnings: ("exclamationmark.triangle.fill", .orange)
        case .failed: ("xmark.octagon.fill", .red)
        case .cancelled: ("stop.circle.fill", .secondary)
        }
        Image(systemName: appearance.symbol)
            .foregroundStyle(appearance.color)
            .accessibilityHidden(true)
    }
}
