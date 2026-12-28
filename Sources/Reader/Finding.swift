import Foundation
import Kit

/// One search in a PDF: what was found so far, in the order of the pages, and which match the user
/// is at.
struct Finding {
    struct Match: Hashable {
        var page: Int
        var range: Range<Int>
    }

    let query: String
    /// Where the user was, whose first match comes first.
    let start: Int
    private(set) var pages: [Int: [Range<Int>]] = [:]
    private(set) var count = 0
    private(set) var current: Match?
    private(set) var isOver = false
    /// Steps to matches that are not known yet.
    private var owed = 0

    init(query: String, start: Int) {
        self.query = query
        self.start = start
    }

    mutating func add(_ found: [PageMatches]) {
        for page in found {
            pages[page.page] = page.ranges
            count += page.ranges.count
        }
        advance()
    }

    /// Every page has been searched.
    mutating func finish() {
        isOver = true
        advance()
    }

    /// Goes to the first match, as soon as it is known which one that is.
    /// - Parameters:
    ///   - offset: 1 for the next one from where the user was, -1 for the one before, round either end.
    ///   - isPast: whether a match on the first page comes before that place.
    mutating func begin(_ offset: Int = 1, isPast: (Match) -> Bool = { _ in false }) {
        guard current == nil, count > 0 else { return }
        let next = (pages[start] ?? []).count { isPast(Match(page: start, range: $0)) }
        guard isOver || next < count else { return }
        guard let match = match(offset > 0 ? next + offset - 1 : next + offset) else { return }
        current = match
        advance()
    }

    /// Goes there now, or when it is known which match that is.
    mutating func step(_ offset: Int) {
        owed += offset
        advance()
    }

    /// The user has gone elsewhere.
    mutating func dropSteps() { owed = 0 }

    private mutating func advance() {
        guard owed != 0, let current, count > 0 else { return }
        var now = 0
        for page in order {
            if page == current.page, let own = pages[page]?.firstIndex(of: current.range) {
                now += own
                break
            }
            now += pages[page]?.count ?? 0
        }
        guard let match = match(now + owed) else { return }
        self.current = match
        owed = 0
    }

    /// The pages in the order they are searched in, which is the order they become known in.
    private var order: [Int] { pages.keys.sorted { ($0 < start ? 1 : 0, $0) < ($1 < start ? 1 : 0, $1) } }

    /// The match with a number in that order, round either end once the end is known.
    private func match(_ number: Int) -> Match? {
        guard isOver || (0..<count).contains(number) else { return nil }
        var goal = (number % count + count) % count
        for page in order {
            let ranges = pages[page] ?? []
            if goal < ranges.count { return Match(page: page, range: ranges[goal]) }
            goal -= ranges.count
        }
        return nil
    }

    /// The number of the current match, from 0.
    private var place: Int? {
        guard let current, let own = pages[current.page]?.firstIndex(of: current.range) else { return nil }
        return pages.reduce(own) { $0 + ($1.key < current.page ? $1.value.count : 0) }
    }

    /// "3 of 17".
    var text: String {
        guard !query.allSatisfy(\.isWhitespace) else { return "" }
        guard count > 0 else { return isOver ? "Not found" : "" }
        // The number still grows while pages are being read.
        return "\((place ?? 0) + 1) of \(count)\(isOver ? "" : "…")"
    }
}

/// What `/` is doing in one reader.
struct FindState {
    var finding: Finding?
    var search: Task<Void, Never>?
    /// For `n` after the field was closed.
    var lastQuery = ""
    /// Where the user was when the field got the keyboard. Nil whenever it does not have it.
    var origin: PagePosition?
    /// What the user saw when they last asked for a match. A match that comes later than their next
    /// move must not take them away from there. Nil when they have gone on in another way.
    var place: PagePosition?
    /// Shows what has been found since it was shown last.
    var showing: Task<Void, Never>?

    mutating func stop() {
        showing?.cancel()
        showing = nil
        search?.cancel()
        search = nil
        finding = nil
    }
}
