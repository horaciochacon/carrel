import Foundation

/// Finds where sentences end in the text of a document. Only a sure end counts: taking "et al." for
/// one would hide the country behind it, while a missed end only makes more letters count.
struct Sentences {
    struct Start { let page: Int, offset: Int }

    static let marks = Set(".?!".utf8)
    private static let openers = Set("([{\"'“‘«".utf16), closers = Set(")]}\"'”’»".utf16)
    /// Between the numbers of several references.
    private static let joiners = Set(",-–".utf16)
    private static let abbreviations: Set<String> = [
        "al", "ann", "app", "approx", "apr", "art", "aug", "ca", "cf", "ch", "chap", "col", "dec", "dem", "dept", "dr", "ed",
        "eds", "eq", "eqs", "esp", "est", "etc", "feb", "fed", "fig", "figs", "gen", "gov", "inc", "incl", "is", "jan", "jr",
        "jul", "jun", "ltd", "mar", "max", "min", "mr", "mrs", "ms", "mt", "no", "nos", "nov", "oct", "op", "para", "pp", "prof",
        "pt", "ref", "refs", "rep", "resp", "rev", "sec", "sect", "sep", "sept", "sr", "st", "supp", "suppl", "tab", "univ",
        "viz", "vol", "vols", "vs",
    ]

    private let pages: [[UInt16]]

    init(_ pages: [String]) { self.pages = pages.map { Array($0.utf16) } }

    static func isSign(_ byte: UInt8) -> Bool { !(byte.isLetterByte || byte.isDigit) }

    /// Where the next sentence begins, if one surely ends with the mark at this place.
    func next(after mark: Int, on page: Int) -> Start? {
        let text = pages[page]
        guard let sign = UInt8(exactly: text[mark]), Self.marks.contains(sign),
            sign != UInt8(ascii: ".") || !isAbbreviation(before: mark, text)
        else { return nil }
        var place = mark + 1
        func skip(_ fits: (UInt16) -> Bool) { while place < text.count, fits(text[place]) { place += 1 } }
        skip(Self.closers.contains)
        // The number of a reference, as in "trees.12 The".
        if mark > 0, Self.isLetter(text[mark - 1]) || Self.closers.contains(text[mark - 1]) {
            skip { Self.isDigit($0) || Self.joiners.contains($0) }
        }
        guard place == text.count || Self.isBlank(text[place]) else { return nil }
        skip(Self.isBlank)
        if place < text.count { return beginsSentence(text[place...]) ? Start(page: page, offset: place) : nil }
        for later in pages.indices.dropFirst(page + 1) {
            guard let first = pages[later].firstIndex(where: { !Self.isBlank($0) }) else { continue }
            return beginsSentence(pages[later][first...]) ? Start(page: later, offset: first) : nil
        }
        return Start(page: page, offset: text.count)
    }

    private func beginsSentence(_ text: ArraySlice<UInt16>) -> Bool {
        text.first { !Self.openers.contains($0) }.flatMap { Unicode.Scalar($0) }?.properties.isUppercase == true
    }

    /// As in "Kenya, Figure 2. Among all", which may go on.
    private static let numbered = #"\b(figures?|figs?|tables?|tab|nos?)\.?\s*[a-z]?\d+([.,–-]\d+)*$"#

    /// Also initials, "e.g." and "U.S.", and anything else with a point inside.
    private func isAbbreviation(before mark: Int, _ text: [UInt16]) -> Bool {
        let word = text[..<mark].suffix(12).reversed().prefix(while: Self.isLetter)
        guard !word.isEmpty else {
            guard mark > 0, Self.isDigit(text[mark - 1]) else { return false }
            return String(decoding: text[..<mark].suffix(30), as: UTF16.self)
                .range(of: Self.numbered, options: [.regularExpression, .caseInsensitive]) != nil
        }
        let first = mark - word.count
        if word.count == 1 || first > 0 && text[first - 1] == UInt16(UInt8(ascii: ".")) { return true }
        return Self.abbreviations.contains(String(decoding: word.reversed(), as: UTF16.self).lowercased())
    }

    private static func isLetter(_ unit: UInt16) -> Bool { Unicode.Scalar(unit)?.properties.isAlphabetic == true }
    private static func isDigit(_ unit: UInt16) -> Bool { (UInt16(48)...57).contains(unit) }
    private static func isBlank(_ unit: UInt16) -> Bool { Unicode.Scalar(unit)?.properties.isWhitespace == true }
}
