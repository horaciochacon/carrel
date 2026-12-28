import Foundation

/// A regular expression that is kept. `NSRegularExpression` rather than `Regex`, because a shared
/// `Regex` is not `Sendable`.
struct Pattern: Sendable {
    private let expression: NSRegularExpression?

    init(_ pattern: String, ignoringCase: Bool = false) {
        // Every pattern is a literal in this module, and the fixtures run them all.
        expression = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? .caseInsensitive : [])
    }

    func replacing(in text: String, with template: String) -> String {
        guard let expression else { return text }
        return expression.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    func isFound(in text: some StringProtocol) -> Bool {
        let text = String(text)
        return expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// What stands after the last match.
    func rest(afterLastIn text: String) -> Substring? {
        let matches = expression?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        return matches.last.flatMap { Range($0.range, in: text) }.map { text[$0.upperBound...] }
    }

    /// The groups of the first match, the whole match first.
    func groups(in text: String) -> [String]? {
        guard let match = expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { group in
            Range(match.range(at: group), in: text).map { String(text[$0]) } ?? ""
        }
    }
}
