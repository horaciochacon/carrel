import Library

/// One change of a paper's highlights, which undo turns round.
@MainActor final class HighlightChange {
    let paper: String
    let name: String
    let was: [Highlight]
    let now: [Highlight]
    /// The one it takes back.
    let reverses: HighlightChange?
    /// Thoughts the user knows will go with their highlights.
    let agreed: [String: String]
    /// Thoughts it has really taken out of the note. Only these come back with undo.
    var removed: [String: String] = [:]
    /// The ids of those that Try Again has brought back since. What they say now is newer.
    var returned: Set<String> = []
    /// The highlights it took away, as they were then. The colour may have been changed outside.
    var taken: [String: Highlight] = [:]
    /// Thoughts it has put back.
    var restored: [String: String] = [:]
    /// It has left everything as it was, so there is nothing to take back either.
    var hasFailed = false

    init(_ name: String, in paper: String, from was: [Highlight], to now: [Highlight], agreed: [String: String] = [:]) {
        self.name = name
        self.paper = paper
        self.was = was
        self.now = now
        self.agreed = agreed
        reverses = nil
    }

    init(reversing other: HighlightChange) {
        name = other.name
        paper = other.paper
        (was, now) = (other.now, other.was.map { other.taken[$0.id] ?? $0 })
        agreed = other.restored
        reverses = other
    }

    /// The highlights it brings back that had a thought.
    var comingBack: [(Highlight, String)] {
        now.compactMap { highlight in reverses?.removed[highlight.id].map { (highlight, $0) } }
    }

    /// Those that are not there while everything is as it was before.
    var added: Set<String> { Set(now.map(\.id)).subtracting(was.map(\.id)) }

    var ids: Set<String> { Set((was + now).map(\.id)) }
    var gone: Set<String> { Set(was.map(\.id)).subtracting(now.map(\.id)) }
}
