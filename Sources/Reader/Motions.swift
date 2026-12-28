import CoreGraphics

/// The movements of Vim that make sense in a page of text.
enum Motion: Sendable { case wordForward, wordBack, wordEnd, lineStart, lineEnd, paragraph, up, down }

extension PageText {
    /// Where a motion from `i` ends: the start of a character. It stays on the page, however
    /// large the count.
    func move(_ i: Int, _ m: Motion, count: Int) -> Int {
        var column: CGFloat?
        return move(i, m, count: count, column: &column)
    }

    /// The same for one press after another.
    ///
    /// - Parameter column: where up and down want to be, also after a shorter line. They set it and
    ///   the other motions clear it. Clear it too when the place changes in another way, as by a click.
    func move(_ i: Int, _ m: Motion, count: Int, column: inout CGFloat?) -> Int {
        guard let first = layout.first, let last = layout.last else { return 0 }
        let ends = first.characters.lowerBound...last.characters.upperBound - 1
        let from = character(at: i)
        guard count > 0 else { return starts[from] }
        if m != .up, m != .down { column = nil }
        let to =
            switch m {
            // The blanks around the text lie outside `ends`, and nothing goes the wrong way from there.
            case .wordForward: max(from, repeated(count, from: from) { wordForward($0, within: ends) })
            case .wordBack: min(from, repeated(count, from: from) { wordBack($0, within: ends) })
            case .wordEnd: max(from, repeated(count, from: from) { wordEnd($0, within: ends) })
            case .lineStart: layout[line(of: from)].characters.lowerBound
            case .lineEnd: lineEnd(from, count: count)
            case .paragraph: max(from, paragraph(from, count: count) ?? ends.upperBound)
            case .up: vertical(from, by: count, down: false, column: &column)
            case .down: vertical(from, by: count, down: true, column: &column)
            }
        return starts[to]
    }

    /// Stops as soon as a step leads nowhere, so a count of a million costs nothing.
    private func repeated(_ count: Int, from: Int, _ step: (Int) -> Int) -> Int {
        var place = from
        for _ in 0..<count {
            let next = step(place)
            if next == place { break }
            place = next
        }
        return place
    }

    // MARK: Words

    private func wordForward(_ from: Int, within ends: ClosedRange<Int>) -> Int {
        var place = from
        while place <= ends.upperBound, kinds[place] == kinds[from], kinds[from] != .blank { place += 1 }
        while place <= ends.upperBound, kinds[place] == .blank { place += 1 }
        return min(place, ends.upperBound)
    }

    private func wordEnd(_ from: Int, within ends: ClosedRange<Int>) -> Int {
        var place = from + 1
        while place <= ends.upperBound, kinds[place] == .blank { place += 1 }
        while place < ends.upperBound, kinds[place + 1] == kinds[place] { place += 1 }
        return min(place, ends.upperBound)
    }

    private func wordBack(_ from: Int, within ends: ClosedRange<Int>) -> Int {
        var place = from - 1
        while place >= ends.lowerBound, kinds[place] == .blank { place -= 1 }
        while place > ends.lowerBound, kinds[place - 1] == kinds[place] { place -= 1 }
        return max(place, ends.lowerBound)
    }

    // MARK: Lines

    /// The line a character is on. The blanks after a line count as part of it.
    private func line(of character: Int) -> Int {
        max(0, (layout.firstIndex { $0.characters.lowerBound > character } ?? layout.count) - 1)
    }

    /// The last letter of the line, also from the blanks after it, which show nothing. With a
    /// count, the end of a line further down, as in Vim.
    private func lineEnd(_ from: Int, count: Int) -> Int {
        var column: CGFloat?
        let place = count > 1 ? vertical(from, by: count - 1, down: true, column: &column) : from
        return layout[line(of: place)].characters.upperBound - 1
    }

    /// Goes to the character nearest to the wanted column.
    private func vertical(_ from: Int, by count: Int, down: Bool, column wanted: inout CGFloat?) -> Int {
        let start = line(of: from)
        var current = start
        var goal = wanted ?? column(of: from, in: layout[current])
        for _ in 0..<count {
            guard let next = neighbour(of: current, down: down, goal: goal) else { break }
            // In another column, the same distance from its edge.
            let old = layout[current], new = layout[next]
            if !old.box.isNull, !new.box.isNull, !old.sharesColumn(with: new),
                old.direction != new.direction || !contains(goal, new)
            {
                goal += new.box.minX - old.box.minX
            }
            current = next
        }
        wanted = goal
        if current == start { return from }
        return character(nearest: goal, in: layout[current])
    }

    /// The character of a line that is nearest to a column.
    func character(nearest goal: CGFloat, in line: Line) -> Int {
        let placed = line.characters.filter { !boxes[$0].isNull }
        return placed.min { abs(middle($0, line) - goal) < abs(middle($1, line) - goal) } ?? line.characters.lowerBound
    }

    private func middle(_ character: Int, _ line: Line) -> CGFloat { line.direction.upright(boxes[character]).midX }

    private func contains(_ goal: CGFloat, _ line: Line) -> Bool { line.box.minX <= goal && goal <= line.box.maxX }

    private func column(of character: Int, in line: Line) -> CGFloat {
        let placed = line.characters.clamped(to: 0..<character + 1).last { !boxes[$0].isNull }
        return placed.map { middle($0, line) } ?? 0
    }

    private func neighbour(of index: Int, down: Bool, goal: CGFloat) -> Int? {
        let line = layout[index]
        // Only onwards in the order of reading, so that no number of presses walks in a circle.
        let onwards = down ? Array(order[(turns[index] + 1)...]) : order[..<turns[index]].reversed()
        let under = onwards.filter { other in
            let other = layout[other]
            return (down ? line.isAbove(other) : other.isAbove(line))
                && (line.sharesColumn(with: other) || contains(goal, other))
        }
        if !under.isEmpty { return nearest(to: line, among: under, goal: goal) }
        // At the foot of a column the next one follows, and after a page number in a corner the text.
        // Pieces beside this line are on the same row, which is neither up nor down.
        return onwards.first { other in
            let other = layout[other]
            guard other.direction == line.direction, !line.box.isNull, !other.box.isNull else {
                return other.direction == line.direction || other.direction == mainDirection
            }
            return line.isAbove(other) || other.isAbove(line)
        }
    }

    /// How most of the page runs, whatever stands sideways in its margin.
    private var mainDirection: Direction {
        var sizes: [Direction: Int] = [:]
        for line in layout { sizes[line.direction, default: 0] += line.characters.count }
        return sizes.max { $0.value < $1.value }?.key ?? .right
    }

    /// The nearest row may hold several pieces: this is the one closest to the goal.
    private func nearest(to line: Line, among lines: [Int], goal: CGFloat) -> Int? {
        func distance(_ other: Int) -> CGFloat { abs(layout[other].box.midY - line.box.midY) }
        func miss(_ other: Int) -> CGFloat { max(0, layout[other].box.minX - goal, goal - layout[other].box.maxX) }
        guard let shortest = lines.map(distance).min() else { return nil }
        return lines.filter { distance($0) <= shortest + line.box.height / 2 }
            .min { (miss($0), distance($0)) < (miss($1), distance($1)) }
    }

    // MARK: Paragraphs

    private func paragraph(_ from: Int, count: Int) -> Int? {
        let current = line(of: from)
        let next = paragraphStarts().filter { $0 > current }
        return next.count < count ? nil : layout[next[count - 1]].characters.lowerBound
    }
}
