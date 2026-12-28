import CoreGraphics

extension PageText {
    /// Lines that start a paragraph: there is more space above them than the lines around them
    /// have, or their first word is indented.
    func paragraphStarts() -> [Int] {
        let above = layout.indices.map { nearest(to: $0) { other, line in other.isAbove(line) } }
        let below = layout.indices.map { nearest(to: $0) { other, line in line.isAbove(other) } }
        let gaps = above.compactMap { $0?.gap }.sorted()
        guard !gaps.isEmpty else { return [] }
        let usual = gaps[gaps.count / 2]
        return layout.indices.dropFirst().filter { index in
            // After a step up the page a column starts, which says nothing about its first line.
            let isTop = layout[index].isAbove(layout[index - 1])
            if let gap = above[index]?.gap, !isTop {
                var near: [CGFloat] = []
                if let before = above[index].flatMap({ above[$0.line] })?.gap { near.append(before) }
                if let after = below[index], above[after.line]?.line == index { near.append(after.gap) }
                if gap > 1.5 * usual || gap > 1.25 * (near.min() ?? .infinity) { return true }
            }
            return isIndented(index, above: isTop ? nil : above[index]?.line, below: below, usual: usual)
        }
    }

    private typealias Neighbour = (line: Int, gap: CGFloat)

    /// The nearest line of the same column on one side.
    private func nearest(to index: Int, where isBeyond: (Line, Line) -> Bool) -> Neighbour? {
        let line = layout[index]
        var nearest: Neighbour?
        for (other, candidate) in layout.enumerated() where candidate.sharesColumn(with: line) && isBeyond(candidate, line) {
            let gap = abs(candidate.box.midY - line.box.midY)
            if gap < nearest?.gap ?? .infinity { nearest = (other, gap) }
        }
        return nearest
    }

    /// Whether only the first line of what starts here is set in, and it runs on to the right edge.
    ///
    /// That leaves out headings and formulas in the middle, which end early, and the lines of a
    /// list, which start with their mark or go on as far in as they began.
    private func isIndented(_ index: Int, above: Int?, below: [Neighbour?], usual: CGFloat) -> Bool {
        guard let second = below[index], second.gap <= 1.5 * usual else { return false }
        let line = layout[index].box, next = layout[second.line].box
        let height = min(line.height, next.height)
        let isLevel = { (one: CGFloat, other: CGFloat) in abs(one - other) < 0.3 * height }
        let indent = line.minX - next.minX
        guard indent > 0.6 * height, indent < 5 * height, canOpenParagraph(index) else { return false }

        // Another line must show that the second one stands at the edge of the column.
        let third = below[second.line].flatMap { $0.gap <= 1.5 * usual ? layout[$0.line].box : nil }
        let before = above.map { layout[$0].box }
        if let before, isLevel(before.minX, line.minX) { return false }
        guard [before, third].contains(where: { $0.map { isLevel($0.minX, next.minX) } ?? false }) else { return false }
        let right = [before, next, third].compactMap { $0?.maxX }.max() ?? next.maxX
        // Shorter lines are the cells of a table or the labels of a figure.
        return line.maxX > right - 3 * height && line.width > 10 * height
    }

    /// Not in the middle of a sentence, as after a formula, and not with a bullet, or a number or
    /// letter with a full stop or bracket after it.
    private func canOpenParagraph(_ index: Int) -> Bool {
        let line = lines[index]
        let units = string.utf16
        let from = units.index(units.startIndex, offsetBy: line.lowerBound)
        let text = string[from..<units.index(from, offsetBy: line.count)]
        if text.first?.isLowercase == true { return false }
        return text.prefixMatch(of: /[•◦▪■●○∙·*–—-]|\(?([0-9]{1,3}|[A-Za-z]|[ivx]{1,4})[.)]\s/) == nil
    }
}
