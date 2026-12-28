/// One line of a note with the ending it had, so that joining lines gives the same bytes back.
/// Read byte by byte: Swift sees "\r\n" as one character and joins an accent to the mark before
/// it, either of which would hide a line or its first character.
struct NoteLine {
    var content: Substring
    var ending: Substring

    static func split(_ text: String) -> [NoteLine] {
        let bytes = text.utf8
        var lines: [NoteLine] = []
        var start = bytes.startIndex
        var position = start
        while position < bytes.endIndex {
            let byte = bytes[position]
            guard byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") else {
                position = bytes.index(after: position)
                continue
            }
            var next = bytes.index(after: position)
            if byte == UInt8(ascii: "\r"), next < bytes.endIndex, bytes[next] == UInt8(ascii: "\n") {
                next = bytes.index(after: next)
            }
            lines.append(NoteLine(content: text[start..<position], ending: text[position..<next]))
            start = next
            position = next
        }
        if start < bytes.endIndex { lines.append(NoteLine(content: text[start...], ending: "")) }
        return lines
    }

    static func join(_ lines: some Sequence<NoteLine>) -> String {
        var text = ""
        for line in lines {
            text += line.content
            text += line.ending
        }
        return text
    }

    /// New lines end as the note's first line does.
    static func ending(of lines: [NoteLine]) -> Substring {
        lines.first { !$0.ending.isEmpty }?.ending ?? "\n"
    }

    var isBlank: Bool { content.utf8.allSatisfy(\.isSpaceOrTab) }
}

extension StringProtocol {
    /// `contains`, byte by byte: the library's own takes most of the time of reading a note.
    func holds(_ word: String) -> Bool {
        guard let first = word.utf8.first else { return true }
        var rest = utf8[...]
        while let found = rest.firstIndex(of: first) {
            rest = rest[found...]
            if rest.starts(with: word.utf8) { return true }
            rest = rest.dropFirst()
        }
        return false
    }
}

extension UInt8 {
    var isSpaceOrTab: Bool { self == UInt8(ascii: " ") || self == UInt8(ascii: "\t") }
}

/// The kinds of line that can end a thought or hide such a line inside code.
enum Marker {
    case heading
    /// A quote line; `id` is there when it ends in ` ^id`.
    case quote(holdsLink: Bool, id: String?)
    case fence(mark: UInt8, length: Int, canClose: Bool)
    /// `===` or `---`, which makes a heading of the text right above it.
    case underline

    /// - Parameter text: a line without its indentation.
    init?(_ text: Substring) {
        let bytes = text.utf8
        switch bytes.first {
        case UInt8(ascii: "#"):
            let after = bytes.drop { $0 == UInt8(ascii: "#") }
            guard bytes.count - after.count <= 6, after.first?.isSpaceOrTab ?? true else { return nil }
            self = .heading
        case UInt8(ascii: ">"):
            self = .quote(holdsLink: text.holds("carrel://"), id: Self.blockID(text))
        case let sign? where sign == UInt8(ascii: "=") || sign == UInt8(ascii: "-"):
            guard bytes.drop(while: { $0 == sign }).allSatisfy(\.isSpaceOrTab) else { return nil }
            self = .underline
        case let mark? where mark == UInt8(ascii: "`") || mark == UInt8(ascii: "~"):
            let after = bytes.drop { $0 == mark }
            let length = bytes.count - after.count
            // Backticks later on the line make it inline code.
            guard length >= 3, mark != UInt8(ascii: "`") || !after.contains(mark) else { return nil }
            self = .fence(mark: mark, length: length, canClose: after.allSatisfy(\.isSpaceOrTab))
        default:
            return nil
        }
    }

    private static func blockID(_ text: Substring) -> String? {
        var line = text
        while line.utf8.last?.isSpaceOrTab == true { line = line[..<line.utf8.index(before: line.endIndex)] }
        guard let space = line.utf8.lastIndex(where: \.isSpaceOrTab) else { return nil }
        let word = line[line.utf8.index(after: space)...]
        guard word.utf8.count > 1, word.utf8.first == UInt8(ascii: "^") else { return nil }
        return String(word[word.utf8.index(after: word.startIndex)...])
    }
}

/// A line that starts with a marker, or with backslashes that take a marker's meaning away.
struct MarkedLine {
    let marker: Marker
    let backslashes: Int
    /// Where the backslashes or the marker start.
    let start: Substring.Index

    init?(_ line: Substring) {
        let bytes = line.utf8
        let unindented = bytes.drop { $0 == UInt8(ascii: " ") }
        // Four spaces make a line code or part of a list.
        guard bytes.count - unindented.count <= 3 else { return nil }
        let rest = unindented.drop { $0 == UInt8(ascii: "\\") }
        guard let marker = Marker(line[rest.startIndex...]) else { return nil }
        self.marker = marker
        backslashes = unindented.count - rest.count
        start = unindented.startIndex
    }

    var isUnderline: Bool {
        if case .underline = marker { return true }
        return false
    }

    var isQuote: Bool {
        if case .quote = marker { return true }
        return false
    }
}

/// The quote that opens a highlight's block: adjacent `>` lines, since an editor may have
/// rewrapped the one line the app wrote, that hold a `carrel://` link and end in ` ^id`.
struct BlockQuote {
    let id: String
    let lines: Range<Int>

    /// Each ` ^id` after a link ends a quote, so quotes that touch stay apart.
    /// - Parameter escapedToo: also count lines with backslashes in front.
    static func all(in marked: [MarkedLine?], escapedToo: Bool = false) -> [BlockQuote] {
        var quotes: [BlockQuote] = []
        var start: Int?
        var hasLink = false
        for (line, mark) in marked.enumerated() {
            guard let mark, escapedToo || mark.backslashes == 0, case .quote(let holdsLink, let id) = mark.marker else {
                start = nil
                hasLink = false
                continue
            }
            let first = start ?? line
            start = first
            hasLink = hasLink || holdsLink
            if hasLink, let id {
                quotes.append(BlockQuote(id: id, lines: first..<(line + 1)))
                start = nil
                hasLink = false
            }
        }
        return quotes
    }
}
