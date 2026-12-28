/// A note's lines with its blocks found.
struct Body {
    struct Block {
        let id: String
        let quote: Range<Int>
        /// From its first line with words to its last; empty when there are none.
        let thought: Range<Int>

        var end: Int { thought.isEmpty ? quote.upperBound : thought.upperBound }
    }

    let lines: [NoteLine]
    private let kinds: [LineKind]
    let blocks: [Block]

    init(_ lines: [NoteLine]) {
        self.lines = lines
        let start = FrontMatter.bodyStart(lines)
        let scan = NoteScan(lines[start...].map(\.content))
        let kinds = [LineKind](repeating: .fenced, count: start) + scan.kinds
        self.kinds = kinds
        blocks = scan.quotes.map { found in
            let quote = (found.lines.lowerBound + start)..<(found.lines.upperBound + start)
            var first = quote.upperBound
            var end = first
            while end < kinds.count, kinds[end] == .text || kinds[end] == .fenced { end += 1 }
            while first < end, lines[first].isBlank { first += 1 }
            while end > first, lines[end - 1].isBlank { end -= 1 }
            return Block(id: found.id, quote: quote, thought: first..<end)
        }
    }

    func thought(of block: Block) -> String {
        ThoughtText.unescape(lines[block.thought].map(\.content), kinds: Array(kinds[block.thought]))
            .joined(separator: "\n")
    }

    // MARK: Changing one block

    /// The note's text with the thought on `h` written, replaced or, when empty, removed.
    /// - Parameters:
    ///   - thought: the lines to write, escaped.
    ///   - typed: the same lines as the user gave them.
    ///   - quote: the quote line for a new block.
    func setting(
        _ thought: [Substring], replacing typed: [Substring], on h: Highlight, partLabel: String?, quote: Substring,
        order: [String]
    ) -> String {
        var lines = lines
        let ending = NoteLine.ending(of: lines)
        let blank = NoteLine(content: "", ending: ending)
        let new = thought.map { NoteLine(content: $0, ending: ending) }

        // Of two blocks with one id the one with words is shown, so it is the one to change.
        let same = blocks.filter { $0.id == h.id }
        if let block = same.first(where: { !$0.thought.isEmpty }) ?? same.first {
            if new.isEmpty {
                remove(block, passage: h.text, partLabel: partLabel, from: &lines, blank: blank)
            } else if block.thought.isEmpty {
                Self.insert(new, at: block.quote.upperBound, in: &lines, blank: blank)
            } else if !self.thought(of: block).utf8.elementsEqual(typed.joined(separator: "\n").utf8) {
                let next = block.thought.upperBound
                // A quote that ends the thought must not run into the next block's.
                if next < lines.count, !lines[next].isBlank { lines.insert(blank, at: next) }
                let lastEnding = lines[next - 1].ending
                lines.replaceSubrange(block.thought, with: new)
                lines[block.thought.lowerBound + new.count - 1].ending = lastEnding
            }
        } else if !new.isEmpty {
            var block = [NoteLine(content: quote, ending: ending), blank] + new
            let place = place(for: h.id, order: order)
            if place == nil { block = [NoteLine(content: "## Highlights", ending: ending), blank] + block }
            Self.insert(block, at: place ?? lines.count, in: &lines, blank: blank)
        }
        return NoteLine.join(lines)
    }

    private func remove(
        _ block: Block, passage: String, partLabel: String?, from lines: inout [NoteLine], blank: NoteLine
    ) {
        let rest = QuoteRemoval.rest(of: lines[block.quote], id: block.id, passage: passage, partLabel: partLabel)
        var end = block.end
        if rest.isEmpty {
            // Blank lines on both sides would add up; keep those before.
            if block.quote.lowerBound == 0 || lines[block.quote.lowerBound - 1].isBlank {
                while end < lines.count, lines[end].isBlank { end += 1 }
            }
        }
        lines.replaceSubrange(block.quote.lowerBound..<end, with: rest)
        // A quote of the user's left above must not run into the next block's, nor the text above
        // into a heading that a `===` or `---` further down makes.
        let next = block.quote.lowerBound + rest.count
        guard next > 0, next < lines.count, !lines[next - 1].isBlank, !lines[next].isBlank else { return }
        let below = lines[next...].prefix { !$0.isBlank }
        if MarkedLine(lines[next - 1].content)?.isQuote == true
            || below.contains(where: { MarkedLine($0.content)?.isUnderline == true })
        {
            lines.insert(blank, at: next)
        }
    }

    /// Inserts with a blank line on each side where there is none.
    private static func insert(_ new: [NoteLine], at place: Int, in lines: inout [NoteLine], blank: NoteLine) {
        var new = new
        if place < lines.count, !lines[place].isBlank { new.append(blank) }
        if place > 0, !lines[place - 1].isBlank { new.insert(blank, at: 0) }
        if place > 0, lines[place - 1].ending.isEmpty { lines[place - 1].ending = blank.ending }
        lines.insert(contentsOf: new, at: place)
    }

    /// The line before which a new block goes; nil when the note has no place for blocks yet.
    private func place(for id: String, order: [String]) -> Int? {
        let own = order.firstIndex(of: id) ?? order.endIndex
        for earlier in order[..<own].reversed() {
            if let block = blocks.last(where: { $0.id == earlier }) { return block.end }
        }
        for later in order[own...] {
            if let block = blocks.first(where: { $0.id == later }) { return block.quote.lowerBound }
        }
        let heading = lines.indices.last {
            kinds[$0] == .heading && NoteScan.isHighlightsHeading(lines[$0].content)
        }
        if let heading {
            // After what the user wrote there: words below a new block would become its thought.
            var end = heading + 1
            while end < lines.count, kinds[end] != .heading { end += 1 }
            while lines[end - 1].isBlank { end -= 1 }
            return end
        }
        return blocks.last?.end
    }
}
