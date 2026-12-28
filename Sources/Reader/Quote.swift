extension PageText {
    /// The passage as clean text: line breaks and runs of blanks become one space, and words split
    /// at the end of a line are whole again.
    ///
    /// - Parameters:
    ///   - words: what is known of the document's words, to tell its own hyphens from those of the
    ///     line ends. The words of this page are always used.
    ///   - isWord: a dictionary, asked about lower-case words the document does not settle.
    func quote(
        _ r: Range<Int>, words: DocumentWords = DocumentWords(), isWord: ((String) -> Bool)? = nil
    ) -> String {
        let chosen = characters(in: r)
        guard !chosen.isEmpty else { return "" }
        let text = Array(string)
        let lineStarts = Set(layout.map(\.characters.lowerBound))
        var joints: Joints?
        var clean = ""
        var place = chosen.lowerBound
        // The end of a word whose halves are joined already, so that the row change inside it says nothing.
        var joined = place
        while place < chosen.upperBound {
            let next = self.next(after: place)
            if let end = endOfWordSplitEarly(at: place, next: next, in: text, lineStarts: lineStarts) {
                (joined, place) = (end, next)
            } else if kinds[place] == .blank {
                if !clean.isEmpty, next < chosen.upperBound { clean += " " }
                place = next
            } else if next < chosen.upperBound, isSplit(at: place, next: next, in: text, lineStarts: lineStarts) {
                let known = joints ?? Joints(page: DocumentWords(string), document: words, isWord: isWord)
                joints = known
                let end = wordEnd(from: next)
                clean += known.joint(
                    text[place], before: String(text[wordStart(before: place)..<place]), after: String(text[next..<end]),
                    goesOn: end < text.count && Self.hyphens.contains(text[end]))
                place = next
            } else if text[place] == Self.softHyphen, place > 0, kinds[place - 1] == .word, lineStarts.contains(place) {
                // It can stand at the start of the next line as well as at the end of this one.
                place += 1
            } else {
                clean.append(text[place])
                place += 1
                if lineStarts.contains(place), place >= joined, place < chosen.upperBound, kinds[place] != .blank,
                    text[place] != Self.softHyphen, !isSplitLater(at: place, in: text)
                {
                    clean += " "
                }
            }
        }
        return clean
    }

    /// The first character after this one that is not blank.
    private func next(after place: Int) -> Int {
        var next = place + 1
        while next < kinds.count, kinds[next] == .blank { next += 1 }
        return next
    }

    /// Whether the row changes inside a word here, and the soft hyphen and line break that belong to
    /// it come some letters later: PDFKit can put them there in the string.
    private func isSplitLater(at place: Int, in text: [Character]) -> Bool {
        guard kinds[place] == .word, kinds[place - 1] == .word else { return false }
        let hyphen = wordEnd(from: place)
        guard hyphen < text.count, text[hyphen] == Self.softHyphen else { return false }
        return text[hyphen..<next(after: hyphen)].contains(where: \.isNewline)
    }

    /// The other way round: the soft hyphen and a blank come some letters before the row changes. Only
    /// that change tells them from a soft hyphen the author put before a blank.
    /// - Returns: where the word ends whose two halves they are between.
    private func endOfWordSplitEarly(at place: Int, next: Int, in text: [Character], lineStarts: Set<Int>) -> Int? {
        guard text[place] == Self.softHyphen, next > place + 1, place > 0, kinds[place - 1] == .word,
            !lineStarts.contains(next), !text[place..<next].contains(where: \.isNewline)
        else { return nil }
        let end = wordEnd(from: next)
        return lineStarts.contains { next < $0 && $0 < end } ? end : nil
    }

    private func wordStart(before end: Int) -> Int {
        var start = end
        while start > 0, kinds[start - 1] == .word { start -= 1 }
        return start
    }

    private func wordEnd(from start: Int) -> Int {
        var end = start
        while end < kinds.count, kinds[end] == .word { end += 1 }
        return end
    }

    static let softHyphen: Character = "\u{AD}"
    static let hyphens: Set<Character> = ["-", "\u{2010}", softHyphen]

    /// Whether the hyphen at `place` ends a line in the middle of a word.
    private func isSplit(at place: Int, next: Int, in text: [Character], lineStarts: Set<Int>) -> Bool {
        Self.hyphens.contains(text[place]) && place > 0 && kinds[place - 1] == .word
            && next < kinds.count && kinds[next] == .word
            && (lineStarts.contains(next) || text[place..<next].contains(where: \.isNewline))
    }
}
