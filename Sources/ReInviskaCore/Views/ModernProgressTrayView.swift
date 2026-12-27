import SwiftUI

struct ModernProgressTrayView: View {
    let model: AppViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var surfaces
    private let tint = ChromeTint()

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 6) {
                // The outcome emerges from the persistent progress surface.
                if !model.isExtracting, model.batchRunState != .idle {
                    ProgressStatusSymbol(model: model)
                        .font(.title2)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular.tint(tint(model)), in: .circle)
                        .glassEffectID("outcome", in: surfaces)
                        .glassEffectTransition(reduceMotion ? .materialize : .matchedGeometry)
                }

                ExtractionProgressContentView(model: model)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .glassEffect(.regular.tint(tint(model)), in: .rect(cornerRadius: 18))
                    .glassEffectID("progress", in: surfaces)
            }
        }
        .animation(ThemeMotion.progressTray(reduceMotion: reduceMotion), value: model.batchRunState)
        .contentShape(Rectangle())
        .onHover { model.setModernProgressHovered($0) }
        .onDisappear { model.setModernProgressHovered(false) }
    }
}
