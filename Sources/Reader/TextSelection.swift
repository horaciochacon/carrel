import CoreGraphics

/// The start of a character in a PDF, as an offset into its page's string.
struct Spot: Comparable, Hashable, Sendable {
    var page: Int
    var offset: Int

    static func < (one: Spot, other: Spot) -> Bool { (one.page, one.offset) < (other.page, other.offset) }
}

/// What the keys have selected, which can go on over a page break.
struct TextSelection: Equatable, Sendable {
    /// Where it began. As in Vim, the characters at both ends belong to it.
    var anchor: Spot
    /// The end that moves.
    var head: Spot
    /// Where up and down want to be.
    var column: CGFloat?
    /// After `}` the head stands on the next paragraph, of which nothing is meant.
    var stopsBeforeHead = false

    init(at spot: Spot) { (anchor, head) = (spot, spot) }

    init(from anchor: Spot, to head: Spot) { (self.anchor, self.head) = (anchor, head) }

    var pages: ClosedRange<Int> { min(anchor, head).page...max(anchor, head).page }

    /// Its part of one page, without the blanks around it.
    func range(on page: Int, of text: PageText) -> Range<Int> {
        let (first, last) = (min(anchor, head), max(anchor, head))
        guard page >= first.page, page <= last.page else { return 0..<0 }
        let start = page == first.page ? first.offset : 0
        var end = text.length
        if page == last.page { end = stopsBeforeHead && head > anchor ? last.offset : text.end(of: last.offset) }
        return start < end ? text.trimmed(start..<end) : 0..<0
    }
}

/// Moves a selection by the motions of one page, and on to the next page where a page ends.
struct TextWalk {
    enum Step: Equatable { case done(TextSelection), needs(page: Int) }

    /// Enough for any use. Every step looks at the lines of a page, and a slip on the number keys
    /// must not hold up the app.
    private static let mostSteps = 400

    let pageCount: Int
    /// The text of a page, or nil while it is not there yet.
    let text: (Int) -> PageText?

    func move(_ selection: TextSelection, _ motion: Motion, count: Int) -> Step {
        guard let page = text(selection.head.page) else { return .needs(page: selection.head.page) }
        var moved = selection
        moved.stopsBeforeHead = false
        let whole = page.move(selection.head.offset, motion, count: count, column: &moved.column)
        guard let way = motion.way, whole == selection.head.offset || page.isEdge(whole, way) else {
            moved.head.offset = whole
            moved.stopsBeforeHead = motion == .paragraph
            return .done(moved)
        }
        // Somewhere on the way the page ended, so each step is taken on its own.
        moved.column = selection.column
        for _ in 0..<min(count, Self.mostSteps) {
            guard let page = text(moved.head.page) else { return .needs(page: moved.head.page) }
            if let next = page.step(moved.head.offset, motion, column: &moved.column) {
                moved.head.offset = next
                moved.stopsBeforeHead = motion == .paragraph && !page.isEdge(next, .onwards)
                continue
            }
            var number = moved.head.page + way.rawValue
            while (0..<pageCount).contains(number) {
                guard let other = text(number) else { return .needs(page: number) }
                if !other.isBlank { break }
                number += way.rawValue
            }
            guard (0..<pageCount).contains(number), let other = text(number) else {
                // As in Vim, down on the last line stays where it is.
                if motion != .up, motion != .down { moved.head.offset = page.edge(way) }
                moved.stopsBeforeHead = false
                break
            }
            moved.head = Spot(page: number, offset: other.entry(motion, column: moved.column))
            moved.stopsBeforeHead = motion == .paragraph
        }
        return .done(moved)
    }
}

enum Way: Int { case back = -1, onwards = 1 }

extension Motion {
    /// Where it leaves a page; nil for those that stay on their line.
    fileprivate var way: Way? {
        switch self {
        case .wordForward, .wordEnd, .paragraph, .down: .onwards
        case .wordBack, .up: .back
        case .lineStart, .lineEnd: nil
        }
    }
}

extension PageText {
    /// The first or the last character that is not blank.
    fileprivate func edge(_ way: Way) -> Int {
        guard let first = layout.first, let last = layout.last else { return 0 }
        return starts[way == .back ? first.characters.lowerBound : last.characters.upperBound - 1]
    }

    /// Whether a motion may have stopped here because the page ends. Up and down can do so on any
    /// line at the head or foot of a column, so they are always taken in steps from there.
    fileprivate func isEdge(_ offset: Int, _ way: Way) -> Bool {
        if offset == edge(way) { return true }
        let line = lines.firstIndex { $0.contains(offset) }
        return line == (way == .back ? order.first : order.last)
    }

    /// One step, or nil when it would leave the page.
    fileprivate func step(_ offset: Int, _ motion: Motion, column: inout CGFloat?) -> Int? {
        let next = move(offset, motion, count: 1, column: &column)
        if next == offset { return nil }
        // From the last word `w` goes to its end, which is only right when nothing follows.
        if motion == .wordForward, next == edge(.onwards), !isTokenStart(character(at: next)) { return nil }
        return next
    }

    /// Where a motion that comes from another page arrives.
    fileprivate func entry(_ motion: Motion, column: CGFloat?) -> Int {
        switch motion {
        case .wordEnd:
            var place = character(at: edge(.back))
            while place + 1 < kinds.count, kinds[place + 1] == kinds[place] { place += 1 }
            return starts[place]
        case .wordBack:
            var place = character(at: edge(.onwards))
            while !isTokenStart(place) { place -= 1 }
            return starts[place]
        case .down: return nearest(to: column, in: order.first)
        case .up: return nearest(to: column, in: order.last)
        default: return edge(.back)
        }
    }

    private func isTokenStart(_ place: Int) -> Bool { place == 0 || kinds[place - 1] != kinds[place] }

    private func nearest(to column: CGFloat?, in line: Int?) -> Int {
        guard let line = line.map({ layout[$0] }) else { return 0 }
        return starts[character(nearest: column ?? line.box.minX, in: line)]
    }

    /// Where the character that begins at an offset ends.
    func end(of offset: Int) -> Int {
        guard !starts.isEmpty else { return 0 }
        let next = character(at: offset) + 1
        return next < starts.count ? starts[next] : length
    }

    /// Whole characters, without blanks at the ends. Empty when there is nothing else.
    func trimmed(_ range: Range<Int>) -> Range<Int> {
        let inside = characters(in: range).filter { kinds[$0] != .blank }
        guard let first = inside.first, let last = inside.last else { return 0..<0 }
        return starts[first]..<end(of: starts[last])
    }
}
