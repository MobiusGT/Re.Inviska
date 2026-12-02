import Foundation

public struct SemanticVersion: Equatable, Hashable, Comparable, Sendable, CustomStringConvertible {
    public let rawString: String
    public let components: [Int]

    public var description: String { rawString }

    public init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let stripped = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed

        let parts = stripped.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }

        var nums: [Int] = []
        nums.reserveCapacity(parts.count)
        for part in parts {
            guard let value = Int(part), value >= 0 else { return nil }
            nums.append(value)
        }

        self.rawString = stripped
        self.components = nums
    }

    /// Extracts the first semantic version token from output such as `mkvmerge v99.0 ('Buka') 64-bit`.
    public static func extractFirst(from text: String) -> SemanticVersion? {
        let pattern = #"(?:^|[^0-9])v?([0-9]+(?:\.[0-9]+)+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return SemanticVersion(String(text[captureRange]))
    }

    private var normalizedComponents: [Int] {
        var result = components
        while result.count > 1 && result.last == 0 {
            result.removeLast()
        }
        return result
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        lhs.normalizedComponents == rhs.normalizedComponents
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(normalizedComponents)
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let maxLen = max(lhs.components.count, rhs.components.count)
        for index in 0..<maxLen {
            let l = index < lhs.components.count ? lhs.components[index] : 0
            let r = index < rhs.components.count ? rhs.components[index] : 0
            if l != r {
                return l < r
            }
        }
        return false
    }
}
