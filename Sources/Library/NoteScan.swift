/// What each line of a note, or of a thought, is.
enum LineKind { case quote, heading, fenced, text }

/// Tells the blocks and headings of a note from those that only stand in code.
struct NoteScan {
    private(set) var kinds: [LineKind]
    private(set) var quotes: [BlockQuote] = []
    private let marked: [MarkedLine?]

    /// - Parameter inThought: the lines are a thought being written, which holds no blocks.
    init(_ lines: [Substring], inThought: Bool = false) {
        marked = lines.map(MarkedLine.init)
        kinds = [LineKind](repeating: .text, count: lines.count)
        let found = inThought ? [] : BlockQuote.all(in: marked)
        let sections = inThought ? [] : lines.indices.filter { Self.isHighlightsHeading(lines[$0]) }
        var coming = found[...]
        var isThought = inThought
        var line = 0
        while line < lines.count {
            while let next = coming.first, next.lines.lowerBound < line { coming.removeFirst() }
            if let quote = coming.first, quote.lines.lowerBound == line {
                quotes.append(quote)
                for inside in quote.lines { kinds[inside] = .quote }
                isThought = true
                line = quote.lines.upperBound
                continue
            }
            defer { line += 1 }
            guard let mark = marked[line], mark.backslashes == 0 else { continue }
            switch mark.marker {
            case .quote: break
            case .underline:
                guard let first = paragraph(above: line, in: lines) else { continue }
                for part in first...line { kinds[part] = .heading }
                isThought = false
            case .heading:
                kinds[line] = .heading
                isThought = false
            case .fence(let character, let length, _):
                // A fence left open in a thought must not swallow the blocks after it.
                let limit = isThought ? coming.first?.lines.lowerBound ?? lines.count : lines.count
                guard let end = closing(line, mark: character, length: length, before: limit) else { continue }
                let inside = (line + 1)..<end
                if !isThought, coming.contains(where: { inside.contains($0.lines.lowerBound) }),
                    Self.runsIntoHighlights(inside, sections: sections)
                {
                    continue
                }
                for code in line...end { kinds[code] = .fenced }
                line = end
            }
        }
    }

    /// The text that a `===` or `---` makes a heading of.
    /// - Returns: its first line; nil if there is none, or if the text goes on from a list, a quote
    ///   or a table, below which such a line is a rule or text like any other.
    private func paragraph(above underline: Int, in lines: [Substring]) -> Int? {
        var first = underline
        while first > 0, kinds[first - 1] == .text, !Self.endsParagraph(lines[first - 1]) {
            // A lone `-` that underlines nothing is a list item without words, which only takes
            // in what is indented below it.
            if Self.isLoneDash(lines[first - 1]), first < underline {
                if lines[first].utf8.first?.isSpaceOrTab == true { return nil }
                break
            }
            first -= 1
            if let mark = marked[first], mark.backslashes == 0, !mark.isUnderline { return nil }
            if Self.beginsOther(lines[first]) { return nil }
        }
        // Four spaces make code of a first line, as a tab does.
        guard first < underline, !Self.isDeep(lines[first]), !Self.isItem(lines[first]) else { return nil }
        return first
    }

    /// Whether a line such as `---` goes on with a list or a table, told only by lines that are the
    /// same with and without the backslashes of a thought.
    static func isBelowListOrTable(_ line: Int, in lines: [Substring], marked: [MarkedLine?]) -> Bool {
        for above in lines[..<line].indices.reversed() {
            if marked[above] != nil || endsParagraph(lines[above]) { return false }
            if beginsOther(lines[above]) { return true }
        }
        return false
    }

    private static func isDeep(_ line: Substring) -> Bool { line.hasPrefix("    ") || line.hasPrefix("\t") }

    private static func isLoneDash(_ line: Substring) -> Bool {
        !isDeep(line) && line.utf8.filter { !$0.isSpaceOrTab }.elementsEqual("-".utf8)
    }

    /// Blank, or a rule such as `---`.
    private static func endsParagraph(_ line: Substring) -> Bool {
        let signs = line.utf8.filter { !$0.isSpaceOrTab }
        guard let first = signs.first else { return true }
        return !isDeep(line) && signs.count >= 3 && "-*_".utf8.contains(first) && signs.allSatisfy { $0 == first }
    }

    /// A list item, or the `|---|` of a table, right below text.
    private static func beginsOther(_ line: Substring) -> Bool {
        let signs = line.utf8.filter { !$0.isSpaceOrTab }
        if signs.contains(UInt8(ascii: "|")), signs.contains(UInt8(ascii: "-")), signs.allSatisfy("|-:".utf8.contains) { return true }
        return isItem(line, belowText: true)
    }

    /// `- `, `* `, `+ `, `1. ` or `1) `.
    /// - Parameter belowText: only what is an item there too. "2020. " may be the end of a sentence.
    private static func isItem(_ line: Substring, belowText: Bool = false) -> Bool {
        guard !isDeep(line) else { return false }
        let text = line.utf8.drop(while: \.isSpaceOrTab)
        let digits = text.prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        let mark = text.dropFirst(digits.count)
        guard let sign = mark.first, (digits.isEmpty ? "-*+" : ".)").utf8.contains(sign) else { return false }
        let words = mark.dropFirst()
        guard words.first?.isSpaceOrTab ?? true else { return false }
        return !belowText || (digits.isEmpty || digits.elementsEqual("1".utf8)) && !words.allSatisfy(\.isSpaceOrTab)
    }

    static func isHighlightsHeading(_ line: Substring) -> Bool {
        line.utf8.starts(with: "## Highlights".utf8) && line.utf8.dropFirst(13).allSatisfy(\.isSpaceOrTab)
    }

    private func closing(_ open: Int, mark: UInt8, length: Int, before limit: Int) -> Int? {
        ((open + 1)..<max(open + 1, limit)).first { line in
            guard let other = marked[line], other.backslashes == 0,
                case .fence(mark, let count, true) = other.marker
            else { return false }
            return count >= length
        }
    }

    /// A fence left open above the real Highlights section would pair with one in a thought and
    /// hide every block between. That is how it is read when the section lies inside, unless the
    /// fence opens right on its heading or another such section follows: then it is a sample.
    private static func runsIntoHighlights(_ inside: Range<Int>, sections: [Int]) -> Bool {
        guard let first = sections.first(where: inside.contains), first != inside.lowerBound else { return false }
        return !sections.contains { $0 >= inside.upperBound }
    }
}

/// Thoughts as they stand in the note. A line that would end the thought gets a backslash in
/// front, and so does a line that already looks escaped, so that taking one backslash off again
/// always gives what was typed.
enum ThoughtText {
    /// - Parameter fencesToo: escape every fence, so that none can pair with one outside.
    static func escape(_ lines: [Substring], fencesToo: Bool = false) -> [Substring] {
        let kinds =
            fencesToo
            ? [LineKind](repeating: .text, count: lines.count) : NoteScan(lines, inThought: true).kinds
        return change(lines, kinds: kinds) { line, mark in line[..<mark.start] + "\\" + line[mark.start...] }
    }

    /// - Parameter kinds: what the lines are within the whole note.
    static func unescape(_ lines: [Substring], kinds: [LineKind]) -> [Substring] {
        change(lines, kinds: kinds) { line, mark in
            guard mark.backslashes > 0 else { return line }
            return line[..<mark.start] + line[line.utf8.index(after: mark.start)...]
        }
    }

    static func hasFence(_ lines: [Substring]) -> Bool {
        lines.contains { line in
            if case .fence = MarkedLine(line)?.marker { return true }
            return false
        }
    }

    /// Changes the lines whose backslashes matter. Block ends are found with backslashes ignored,
    /// so the same lines are picked before and after escaping.
    private static func change(
        _ lines: [Substring], kinds: [LineKind], with edit: (Substring, MarkedLine) -> Substring
    ) -> [Substring] {
        let marked = lines.map(MarkedLine.init)
        let ends = Set(BlockQuote.all(in: marked, escapedToo: true).map { $0.lines.upperBound - 1 })
        return lines.indices.map { line in
            guard let mark = marked[line] else { return lines[line] }
            // Below a blank line, a list or a table, `===` and `---` make no heading.
            let isIdle =
                mark.isUnderline
                && (line == lines.startIndex || lines[line - 1].utf8.allSatisfy(\.isSpaceOrTab)
                    || NoteScan.isBelowListOrTable(line, in: lines, marked: marked))
            let matters = mark.isQuote ? ends.contains(line) : kinds[line] != .fenced && !isIdle
            return matters ? edit(lines[line], mark) : lines[line]
        }
    }
}
