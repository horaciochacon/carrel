import PDFKit

extension PageText {
    /// Reads the page. Call it off the interface thread, or when the page is first used for selecting.
    init(page: PDFPage) {
        let string = page.string ?? ""
        let bounds = Self.bounds(of: string, on: page)
        let text = PageText(string: string, bounds: bounds)
        let crowded = text.crowdedLines
        self =
            crowded.isEmpty
            ? text : PageText(string: string, bounds: text.tightened(crowded, bounds: bounds, on: page))
    }

    /// Asks for the selection of each character. `PDFPage.characterBounds(at:)` looks made for this,
    /// but its index passes over line breaks and counts joined letters as one, so it drifts away
    /// from the string, and it gives text that runs up the page in other coordinates.
    private static func bounds(of string: String, on page: PDFPage) -> [CGRect] {
        let units = Array(string.utf16)
        var bounds = [CGRect](repeating: .null, count: units.count)
        var place = 0
        while place < units.count {
            guard let selection = page.selection(for: NSRange(location: place, length: 1)),
                selection.numberOfTextRanges(on: page) > 0
            else {
                place += 1
                continue
            }
            // Joined letters come together, and the last letter of a line with its line break.
            let whole = selection.range(at: 0, on: page)
            let end = min(units.count, max(place + 1, whole.location + whole.length))
            // Now and then the end of one line comes with the start of the next.
            var parts = [selection]
            if units[place..<end].dropLast().contains(10) { parts = selection.selectionsByLine() }
            var part = 0
            for unit in place..<end {
                if units[unit] == 10 { part += 1 }
                bounds[unit] = parts.isEmpty ? .null : parts[min(part, parts.count - 1)].bounds(for: page)
            }
            place = end
        }
        return bounds
    }

    // MARK: Lines that are too high

    /// Lines that reach far into another. PDFKit makes a line as high as its fonts say, and a
    /// mathematical font can say eight times the size of its letters.
    private var crowdedLines: [Int] {
        layout.indices.filter { index in
            let line = layout[index]
            guard line.direction == .right, !line.box.isNull else { return false }
            return layout.contains { other in
                guard line.sharesColumn(with: other), line.isAbove(other) || other.isAbove(line) else { return false }
                let overlap = min(line.box.maxY, other.box.maxY) - max(line.box.minY, other.box.minY)
                return overlap > min(line.box.height, other.box.height) / 4
            }
        }
    }

    /// Gives those lines the height of the letters drawn in them.
    private func tightened(_ crowded: [Int], bounds: [CGRect], on page: PDFPage) -> [CGRect] {
        var bounds = bounds
        let glyphs = Self.match((0..<page.numberOfCharacters).map(page.characterBounds(at:)), to: boxes)
        for index in crowded {
            let characters = layout[index].characters
            let drawn = characters.reduce(CGRect.null) { $0.union(glyphs[$1]) }
            guard !drawn.isNull else { continue }
            let room = drawn.height / 10
            let end = characters.upperBound < starts.count ? starts[characters.upperBound] : length
            for unit in starts[characters.lowerBound]..<end where bounds[unit].isUsable {
                bounds[unit].origin.y = drawn.minY - room
                bounds[unit].size.height = drawn.height + 2 * room
            }
        }
        return bounds
    }

    /// The box of each character's ink. The index of `characterBounds(at:)` drifts from the string,
    /// but slowly and in the same order, so each is looked for a little before and after its turn.
    static func match(_ glyphs: [CGRect], to boxes: [CGRect]) -> [CGRect] {
        var found = [CGRect](repeating: .null, count: boxes.count)
        var turn = 0
        for character in boxes.indices where !boxes[character].isNull {
            let box = boxes[character]
            let near = (turn - 8..<turn + 24).clamped(to: glyphs.indices)
            let match = near.first { index in
                let glyph = glyphs[index]
                return glyph.isUsable && abs(glyph.midX - box.midX) < max(1, box.width / 4)
                    && glyph.midY > box.minY && glyph.midY < box.maxY
            }
            if let match { found[character] = glyphs[match] }
            turn = (match ?? turn) + 1
        }
        return found
    }
}
