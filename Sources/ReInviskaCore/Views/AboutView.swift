import AppKit
import SwiftUI

public struct AboutView: View {
    public init() {}

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    private var buildVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? shortVersion
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)

            Text(AppConstants.appDisplayName)
                .font(.title2.weight(.bold))

            Text("Version \(shortVersion) (Build \(buildVersion)) · Apple Silicon")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Text("A native macOS 26 SwiftUI Matroska extractor inspired by Inviska MKV Extract v11, with modern codec support and 1-click official MKVToolNix tool management.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)

            Divider()
                .padding(.vertical, 4)

            Link(destination: AppConstants.githubRepositoryURL) {
                Label("github.com/MobiusGT/Re.Inviska", systemImage: "link")
                    .font(.caption)
            }
        }
        .padding(24)
        .frame(width: 360)
        .noInitialFocus()
    }
}
