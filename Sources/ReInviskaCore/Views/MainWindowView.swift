import AppKit
import SwiftUI

public struct MainWindowView: View {
    @Bindable var model: AppViewModel
    @Environment(\.openSettings) private var openSettings

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !model.isToolsReady {
                missingToolsBanner
                Divider()
            }

            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    FilesListView(model: model)
                    outputDirectoryBar
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                BatchExtractColumnView(model: model)
                    .frame(maxHeight: .infinity)
            }
            .padding(16)
        }
        .frame(minWidth: 760, minHeight: 480)
        .noInitialFocus()
        .task {
            await model.performStartupChecks()
        }
        .sheet(isPresented: $model.isShowingProgressSheet) {
            ExtractionProgressSheet(model: model)
                .interactiveDismissDisabled(model.isExtracting)
        }
        .sheet(item: $model.jsonInspectorFile) { file in
            JSONInspectorSheet(file: file) {
                try await model.loadJSONForInspector(file: file)
            }
        }
        .sheet(isPresented: $model.isShowingLogSheet) {
            ExtractionLogView(model: model)
        }
        .alert(
            "Re:Inviska",
            isPresented: Binding(
                get: { model.alertErrorMessage != nil },
                set: { if !$0 { model.alertErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                model.alertErrorMessage = nil
            }
        } message: {
            Text(model.alertErrorMessage ?? "")
        }
    }

    private var missingToolsBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("MKVToolNix command-line tools are required")
                    .font(.subheadline.weight(.semibold))
                Text("mkvmerge or mkvextract was not found. Install them with MKVToolNix Installer in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Open Settings to Install…") {
                model.selectedSettingsTab = .commandLineTools
                openSettings()
                NSApp.activate(ignoringOtherApps: true)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var outputDirectoryBar: some View {
        HStack(spacing: 8) {
            Text("Output Directory:")
                .font(.body)
                .fixedSize()

            TextField(
                "Leave blank to extract to source directory",
                text: $model.outputDirectoryPath
            )
            .textFieldStyle(.roundedBorder)

            Button {
                model.presentOutputDirectoryPanel()
            } label: {
                Image(systemName: "folder")
            }
            .help("Choose Output Directory (Shift-Command-O)")
            .accessibilityLabel("Choose Output Directory")
        }
    }
}
