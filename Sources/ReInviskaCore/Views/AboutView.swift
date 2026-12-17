import AppKit
import SwiftUI

public struct AboutView: View {
    let model: AppViewModel

    public init(model: AppViewModel) {
        self.model = model
    }

    /// `CFBundleVersion`, shown only when it adds information beyond the marketing version.
    private var buildSuffix: String {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty, build != model.currentAppVersion else {
            return ""
        }
        return " (Build \(build))"
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
                .accessibilityHidden(true)

            Text(AppConstants.appDisplayName)
                .font(.title2.weight(.bold))

            Text("Version \(model.currentAppVersion)\(buildSuffix) · Apple Silicon")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .textSelection(.enabled)

            Text("A native macOS 26 SwiftUI Matroska extractor inspired by Inviska MKV Extract v11, with modern codec support and the built-in MKVToolNix Installer.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)

            Divider()
                .padding(.vertical, 4)

            VStack(spacing: 10) {
                AppUpdateStatusLabel(model: model)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 34)

                AppUpdateActionButtons(model: model)
                    .controlSize(.small)
            }

            Divider()
                .padding(.vertical, 4)

            Link(destination: AppConstants.githubRepositoryURL) {
                Label("github.com/MobiusGT/Re.Inviska", systemImage: "link")
                    .font(.caption)
            }
            // `Link` draws in the fixed system link color; follow the Accent Color preference instead.
            .foregroundStyle(.tint)
        }
        .padding(24)
        .frame(width: 360)
        .noInitialFocus()
    }
}
