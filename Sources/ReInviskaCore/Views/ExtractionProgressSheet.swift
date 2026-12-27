import SwiftUI

public struct ExtractionProgressSheet: View {
    let model: AppViewModel

    public init(model: AppViewModel) {
        self.model = model
    }

    public var body: some View {
        ExtractionProgressContentView(model: model)
            .padding(20)
            .frame(width: 680)
            .noInitialFocus()
            .modifier(ExtractionLogSheet(model: model, inClassicSheet: true))
    }
}
