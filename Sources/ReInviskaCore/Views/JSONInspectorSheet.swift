import AppKit
import SwiftUI

public struct JSONInspectorSheet: View {
    public let file: MKVFile
    private let loadJSON: (@MainActor () async throws -> String)?

    @Environment(\.dismiss) private var dismiss
    @State private var jsonText: String
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?

    public init(
        file: MKVFile,
        loadJSON: (@MainActor () async throws -> String)? = nil
    ) {
        self.file = file
        self.loadJSON = loadJSON
        _jsonText = State(initialValue: file.rawJSON)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("mkvmerge JSON Output")
                    .font(.headline)
                Text(file.url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            ZStack {
                Color(nsColor: .textBackgroundColor)

                if isLoading {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Running mkvmerge -J…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    ContentUnavailableView(
                        "Unable to Load mkvmerge JSON",
                        systemImage: "exclamationmark.triangle",
                        description: Text(errorMessage)
                    )
                    .padding()
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        Text(jsonText.isEmpty ? "{}" : jsonText)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            )

            HStack {
                Button("Copy JSON") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(jsonText, forType: .string)
                }
                .disabled(isLoading || jsonText.isEmpty)

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 480)
        .noInitialFocus()
        .task(id: file.id) {
            guard jsonText.isEmpty, let loadJSON else { return }
            isLoading = true
            errorMessage = nil
            do {
                jsonText = try await loadJSON()
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
        .onExitCommand {
            dismiss()
        }
        .background(
            Button("") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .hidden()
        )
    }
}
