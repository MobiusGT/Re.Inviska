@testable import ReInviskaCore
import SwiftUI
import Testing

/// Pure, parallel-safe checks for `TriStateCheckbox`'s `Toggle(sources:)` mapping. No view is hosted:
/// each test drives the source bindings the way SwiftUI does when the checkbox is clicked.
@Suite("TriStateCheckbox")
@MainActor
struct TriStateCheckboxTests {
    private final class Counter {
        var count = 0
    }

    private nonisolated static let states: [TriStateSelection] = [.off, .mixed, .on]

    @Test("Each state maps onto sources whose Toggle aggregate matches it", arguments: states)
    func sourcesEncodeState(state: TriStateSelection) {
        let values = TriStateCheckbox.sources(for: state) {}.map(\.wrappedValue)
        switch state {
        case .off: #expect(values == [false, false])
        case .mixed: #expect(values == [true, false])
        case .on: #expect(values == [true, true])
        }
    }

    @Test("A click writing every source calls onToggle once, in either order", arguments: states, [false, true])
    func clickWritingEverySourceTogglesOnce(state: TriStateSelection, reversedOrder: Bool) {
        let counter = Counter()
        let sources = TriStateCheckbox.sources(for: state) { counter.count += 1 }
        // SwiftUI's rule: all sources on → write `false`, otherwise (off or mixed) → write `true`.
        let newValue = !sources.allSatisfy(\.wrappedValue)
        for source in reversedOrder ? Array(sources.reversed()) : sources {
            source.wrappedValue = newValue
        }
        #expect(counter.count == 1)
    }

    @Test("A click writing only the sources that change still calls onToggle once", arguments: states)
    func clickWritingChangedSourcesTogglesOnce(state: TriStateSelection) {
        let counter = Counter()
        let sources = TriStateCheckbox.sources(for: state) { counter.count += 1 }
        let newValue = !sources.allSatisfy(\.wrappedValue)
        for source in sources where source.wrappedValue != newValue {
            source.wrappedValue = newValue
        }
        #expect(counter.count == 1)
    }

    @Test("Writing back unchanged values never calls onToggle", arguments: states)
    func unchangedWriteDoesNotToggle(state: TriStateSelection) {
        let counter = Counter()
        for source in TriStateCheckbox.sources(for: state, onToggle: { counter.count += 1 }) {
            let current = source.wrappedValue
            source.wrappedValue = current
        }
        #expect(counter.count == 0)
    }

    @Test("Equality compares state and label, never the closure")
    func equalityIgnoresClosure() {
        let checkbox = TriStateCheckbox(state: .mixed, accessibilityLabel: "Audio Track 1") {}
        let counter = Counter()
        #expect(checkbox == TriStateCheckbox(state: .mixed, accessibilityLabel: "Audio Track 1") { counter.count += 1 })
        #expect(checkbox != TriStateCheckbox(state: .on, accessibilityLabel: "Audio Track 1") {})
        #expect(checkbox != TriStateCheckbox(state: .mixed, accessibilityLabel: "Audio Track 2") {})
    }
}
