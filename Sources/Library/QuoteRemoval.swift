/// Takes the app's own words out of a block's quote: the highlight's passage, the link with the
/// brackets around it, and the ` ^id`. The user may have written anywhere in the quote, so the
/// rest stays where it is.
struct QuoteRemoval {
    private struct Mark {
        let scalar: Unicode.Scalar
        let line: Int
        var isRemoved = false

        var isSpace: Bool { scalar.properties.isWhitespace }
        /// What a passage is compared by, so that line breaks and Markdown marks do not matter.
        var isWord: Bool { QuoteRemoval.isWord(scalar) }
    }

    /// The quote's text without its `>` markers, a line break after each line.
    private var marks: [Mark] = []

    /// - Returns: the lines that stay; none when the user added no words.
    static func rest(of quote: ArraySlice<NoteLine>, id: String, passage: String, partLabel: String?) -> [NoteLine] {
        let lines = Array(quote)
        var removal = QuoteRemoval()
        for (line, text) in lines.enumerated() {
            removal.marks += text.content[markerEnd(text.content)...].unicodeScalars.map { Mark(scalar: $0, line: line) }
            removal.marks.append(Mark(scalar: "\n", line: line))
        }
        removal.removeID()
        let link = removal.removeLink(to: id, partLabel: partLabel)
        removal.removePassage(passage, near: link)
        return removal.kept(of: lines)
    }

    private static func isWord(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isAlphabetic || scalar.properties.numericType != nil
    }

    /// After the `>` and the space that follows it.
    private static func markerEnd(_ line: Substring) -> Substring.Index {
        let bytes = line.utf8
        guard let marker = bytes.firstIndex(of: UInt8(ascii: ">")) else { return line.startIndex }
        let end = bytes.index(after: marker)
        return end < bytes.endIndex && bytes[end] == UInt8(ascii: " ") ? bytes.index(after: end) : end
    }

    private func isAt(_ place: Int, _ word: String) -> Bool {
        marks.dropFirst(place).lazy.map(\.scalar).starts(with: word.unicodeScalars)
    }

    private mutating func remove(_ places: Range<Int>) {
        for place in places { marks[place].isRemoved = true }
    }

    // MARK: Id and link

    private mutating func removeID() {
        guard let last = marks.lastIndex(where: { !$0.isSpace }) else { return }
        let start = marks[..<last].lastIndex { $0.isSpace }.map { $0 + 1 } ?? 0
        remove(start..<(last + 1))
    }

    /// - Returns: where the link was, or the end of the quote when it holds none to this highlight.
    private mutating func removeLink(to id: String, partLabel: String?) -> Range<Int> {
        guard var link = address(of: id) else { return marks.endIndex..<marks.endIndex }
        remove(link)
        if link.lowerBound > 0, marks[link.lowerBound - 1].scalar == "<", isAt(link.upperBound, ">") {
            link = (link.lowerBound - 1)..<(link.upperBound + 1)
            remove(link)
        }

        // `[p. 3](…)`, where words the user put in the label or after the address stay.
        var isOurs = true
        if link.lowerBound >= 2, isAt(link.lowerBound - 2, "]("), let open = labelStart(before: link.lowerBound - 2) {
            let label = (open + 1)..<(link.lowerBound - 2)
            remove(label.upperBound..<link.lowerBound)
            remove(open..<(open + 1))
            if isPage(label, of: partLabel) { remove(label) } else { isOurs = false }
            var end = link.upperBound
            if let close = marks[end...].firstIndex(where: { $0.scalar == ")" }) {
                if marks[end..<close].contains(where: { !$0.isSpace }) { isOurs = false }
                remove(close..<(close + 1))
                end = close + 1
            }
            link = open..<end
        }

        let before = marks[..<link.lowerBound].lastIndex { !$0.isSpace }
        let after = marks[link.upperBound...].firstIndex { !$0.isSpace }
        if isOurs, let before, let after, marks[before].scalar == "(", marks[after].scalar == ")" {
            remove(before..<(before + 1))
            remove(after..<(after + 1))
            link = before..<(after + 1)
        }
        return link
    }

    /// The last one, should the user have pasted a link to the same highlight.
    private func address(of id: String) -> Range<Int>? {
        for start in marks.indices.reversed() where marks[start].scalar == "c" && isAt(start, "carrel://") {
            let end = marks[start...].firstIndex { $0.isSpace || $0.scalar == ")" || $0.scalar == ">" } ?? marks.endIndex
            let text = String(String.UnicodeScalarView(marks[start..<end].map(\.scalar)))
            if text.hasSuffix("/" + KeyLinks.encoded(id)) { return start..<end }
        }
        return nil
    }

    private func labelStart(before end: Int) -> Int? {
        var depth = 0
        for place in marks[..<end].indices.reversed() {
            if marks[place].scalar == "]" { depth += 1 }
            if marks[place].scalar == "[" {
                if depth == 0 { return place }
                depth -= 1
            }
        }
        return nil
    }

    /// The app's own label, `p. 3` or `Appendix, p. 3`, however it is spaced or broken over lines.
    private func isPage(_ label: Range<Int>, of partLabel: String?) -> Bool {
        let text = marks[label].lazy.filter { !$0.isSpace }.map(\.scalar)
        let start = ((partLabel.map { $0 + "," } ?? "") + "p.").unicodeScalars.filter { !$0.properties.isWhitespace }
        return [Array("p.".unicodeScalars), Array(start)].contains { start in
            let number = text.dropFirst(start.count)
            return text.starts(with: start) && !number.isEmpty && number.allSatisfy { ("0"..."9").contains($0) }
        }
    }

    // MARK: Passage

    /// Removes the passage where it stands as whole words nearest the link, on either side of it.
    /// When it does not, the user has edited it and it stays.
    private mutating func removePassage(_ passage: String, near link: Range<Int>) {
        let wanted = passage.unicodeScalars.filter { !$0.properties.isWhitespace }
        // A passage of signs alone, such as "→", has no words to go by.
        let hasWords = wanted.contains(where: Self.isWord)
        func counts(_ scalar: Unicode.Scalar) -> Bool {
            hasWords ? Self.isWord(scalar) : !scalar.properties.isWhitespace
        }
        let letters = wanted.filter(counts).map { $0 }
        guard !letters.isEmpty else { return }

        var best: (places: [Int], distance: Int)?
        for side in [0..<link.lowerBound, link.upperBound..<marks.endIndex] {
            let places = side.filter { !marks[$0].isRemoved && counts(marks[$0].scalar) }
            guard places.count >= letters.count else { continue }
            for start in 0...(places.count - letters.count) {
                let found = places[start..<(start + letters.count)]
                guard zip(found, letters).allSatisfy({ marks[$0].scalar == $1 }),
                    let first = found.first, let last = found.last, isWholeWords(first, last)
                else { continue }
                let distance = side.lowerBound == 0 ? link.lowerBound - last : first - link.upperBound
                if distance < best?.distance ?? .max { best = (Array(found), distance) }
            }
        }
        guard let places = best?.places, let first = places.first, let last = places.last else { return }
        for place in places { marks[place].isRemoved = true }

        // The passage's own signs go too. One that is not in it was typed by the user.
        var signs = wanted.split(omittingEmptySubsequences: false, whereSeparator: counts).map(Array.init)
        var before = first
        for sign in signs.removeFirst().reversed() {
            guard let place = marks[..<before].lastIndex(where: { !$0.isSpace }), marks[place].scalar == sign else { break }
            marks[place].isRemoved = true
            before = place
        }
        var after = last
        for sign in signs.removeLast() {
            guard let place = marks[(after + 1)...].firstIndex(where: { !$0.isSpace }), marks[place].scalar == sign else { break }
            marks[place].isRemoved = true
            after = place
        }
        for (gap, ends) in zip(signs, zip(places, places.dropFirst())) {
            var gap = gap
            for place in (ends.0 + 1)..<ends.1 {
                if marks[place].isSpace || Self.emphasis.contains(marks[place].scalar) {
                    marks[place].isRemoved = true
                } else if let sign = gap.firstIndex(of: marks[place].scalar) {
                    gap.remove(at: sign)
                    marks[place].isRemoved = true
                }
            }
        }
        // `**passage**` leaves no stars behind.
        while before > 0, after + 1 < marks.endIndex, marks[before - 1].scalar == marks[after + 1].scalar,
            Self.emphasis.contains(marks[before - 1].scalar)
        {
            before -= 1
            after += 1
            marks[before].isRemoved = true
            marks[after].isRemoved = true
        }
    }

    private static let emphasis: Set<Unicode.Scalar> = ["*", "_", "=", "~", "\\"]

    private func isWholeWords(_ first: Int, _ last: Int) -> Bool {
        (first == 0 || !marks[first - 1].isWord) && (last + 1 == marks.endIndex || !marks[last + 1].isWord)
    }

    // MARK: What stays

    private func kept(of lines: [NoteLine]) -> [NoteLine] {
        let byLine = marks.split { $0.scalar == "\n" }.reduce(into: [Int: ArraySlice<Mark>]()) { result, line in
            if let first = line.first { result[first.line] = line }
        }
        var hasWords = false
        let rest = lines.enumerated().compactMap { number, line -> NoteLine? in
            guard let marks = byLine[number] else { return line }
            guard marks.contains(where: \.isRemoved) else {
                hasWords = hasWords || marks.contains { !$0.isSpace }
                return line
            }
            let text = Self.tidied(marks)
            guard text.contains(where: { !$0.properties.isWhitespace }) else { return nil }
            hasWords = true
            let marker = line.content[..<Self.markerEnd(line.content)]
            return NoteLine(content: marker + String(text), ending: line.ending)
        }
        return hasWords ? rest : []
    }

    /// Without the space that would be left over where something was taken out.
    private static func tidied(_ marks: ArraySlice<Mark>) -> String.UnicodeScalarView {
        var text = String.UnicodeScalarView()
        var isGap = false
        func endsInSpace() -> Bool { text.last?.properties.isWhitespace == true }
        for mark in marks {
            if mark.isRemoved {
                isGap = true
            } else if isGap, mark.isSpace, text.isEmpty || endsInSpace() || text.last == "(" {
                continue
            } else {
                if isGap, mark.scalar == ")" { while endsInSpace() { text.removeLast() } }
                // Two words must not become one.
                if isGap, mark.isWord, let last = text.last, isWord(last) { text.append(" ") }
                text.append(mark.scalar)
                isGap = false
            }
        }
        if isGap { while endsInSpace() { text.removeLast() } }
        return text
    }
}
