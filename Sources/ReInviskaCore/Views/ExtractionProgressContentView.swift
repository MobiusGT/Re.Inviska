import SwiftUI

/// Both presentations read the same run snapshot. Only the host controls placement.
struct ExtractionProgressContentView: View {
    let model: AppViewModel

    private var modern: Bool { model.activeProgressStyle == .modern }
    private var runningInTray: Bool { modern && model.isExtracting }

    var body: some View {
        VStack(alignment: .leading, spacing: modern ? 6 : 10) {
            HStack(spacing: 8) {
                if !modern || model.isExtracting {
                    ProgressStatusSymbol(model: model)
                }
                Text(statusTitle).font(.headline).help(statusTitle)
                if let estimate = model.estimatedTimeRemaining {
                    let remaining = Duration.seconds(estimate).formatted(.units(
                        allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2
                    ))
                    Text(localized("About \(remaining) remaining"))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if modern {
                    summary
                    Spacer(minLength: 0)
                    actions
                }
            }
            .lineLimit(1)

            HStack(spacing: 20) {
                meter(runningInTray ? localized("Overall") : localized("Overall · File \(model.currentFileIndex) of \(model.totalFilesInBatch)"),
                      value: model.overallBatchProgress)
                meter(model.currentFileName.isEmpty ? localized("Preparing…") : model.currentFileName,
                      value: model.currentFileProgress)
            }
            .font(.subheadline)

            if !modern {
                summary
                actions
            }
        }
    }

    @ViewBuilder private var summary: some View {
        let result = model.lastBatchPostProcessingSummary
        if !result.isEmpty {
            ViewThatFits(in: .horizontal) {
                summaryLabels.labelStyle(.titleAndIcon)
                summaryLabels.labelStyle(.iconOnly)
            }
            .font(.caption)
        }
    }

    private var summaryLabels: some View {
        let result = model.lastBatchPostProcessingSummary
        return HStack(spacing: 8) {
            if result.deduplicatedFontsCount > 0 {
                summaryItem(localized("Fonts deduplicated"), count: result.deduplicatedFontsCount, symbol: "textformat")
            }
            if result.convertedOutputsCount > 0 {
                summaryItem(localized("Converted"), count: result.convertedOutputsCount, symbol: "arrow.triangle.2.circlepath")
            }
            if result.hasMissingFonts {
                summaryItem(localized("Missing ASS Fonts"), count: result.missingFonts.count, symbol: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func summaryItem(_ title: String, count: Int, symbol: String) -> some View {
        HStack(spacing: 3) {
            Label(title, systemImage: symbol)
            Text(count, format: .number)
        }
        .accessibilityElement(children: .combine)
        .help("\(title) · \(count)")
    }

    private var actions: some View {
        HStack(spacing: 8) {
            CopyCommandButton(command: model.lastExecutedCommand)
            Button(localized("View Log")) { model.isShowingLogSheet = true }
            SaveLogButton(model: model)
            if !modern { Spacer(minLength: 0) }
            if model.isExtracting {
                Button(localized("Cancel"), role: .cancel) {
                    if model.isDemoSnapshotMode {
                        model.batchRunState = .idle
                    } else {
                        model.cancelExtraction()
                    }
                }
                .buttonStyle(.glassProminent)
                .tint(model.preferences.accentColor.tintColor)
            } else {
                Button(localized("Reveal in Finder")) { model.revealLastOutputInFinder() }
                if model.canRetryFailed {
                    dismissButton
                    Button(localized("Retry Failed")) { model.retryFailedExtractions() }
                        .buttonStyle(.glassProminent)
                        .tint(model.preferences.accentColor.tintColor)
                } else {
                    dismissButton
                        .buttonStyle(.glassProminent)
                        .tint(model.preferences.accentColor.tintColor)
                }
            }
        }
        .controlSize(.small)
        .buttonStyle(.glass)
        .tint(nil)
        .fixedSize(horizontal: modern, vertical: false)
    }

    private var dismissButton: some View {
        Button(modern ? localized("Dismiss") : localized("Close")) {
            if modern {
                model.dismissModernProgressTray()
            } else {
                model.dismissProgressSheet()
            }
        }
        .keyboardShortcut(modern ? nil : .defaultAction)
    }

    private func meter(_ label: String, value: Double) -> some View {
        let name = Text(label).lineLimit(1).truncationMode(.middle).help(label)
        let percent = Text(value, format: .percent.precision(.fractionLength(0))).monospacedDigit().fixedSize()
        let bar = ProgressView(value: value).progressViewStyle(.linear).accessibilityLabel(label)
        return Group {
            if modern {
                HStack(spacing: 8) {
                    name
                    bar.controlSize(.small).frame(minWidth: 84, maxWidth: .infinity)
                    percent
                }
            } else {
                VStack(spacing: 4) {
                    HStack {
                        name
                        Spacer(minLength: 4)
                        percent
                    }
                    bar
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var statusTitle: String {
        switch model.batchRunState {
        case .idle, .running:
            runningInTray ? localized("Extracting · File \(model.currentFileIndex) of \(model.totalFilesInBatch)")
                          : localized("Extracting Files…")
        case .completed: localized("Extraction Complete")
        case .completedWithWarnings(let count): localized("Completed with Warnings (\(count))")
        case .failed(let count): localized("Extraction Failed (\(count))")
        case .cancelled: localized("Extraction Cancelled")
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
