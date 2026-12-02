import AppKit
import SwiftUI

public struct JSONInspectorSheet: View {
    public let file: MKVFile
    @Environment(\.dismiss) private var dismiss

    public init(file: MKVFile) {
        self.file = file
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

            ScrollView([.vertical, .horizontal]) {
                Text(file.rawJSON.isEmpty ? "{}" : file.rawJSON)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
            )

            HStack {
                Button("Copy JSON") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.rawJSON, forType: .string)
                }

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
