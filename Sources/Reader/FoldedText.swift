import Library

/// The text of a page as it is searched, and where each of its bytes comes from.
struct FoldedText: Sendable {
    /// Stands for a hyphen at the end of a line, which the word may or may not keep.
    private static let splitMark: UInt8 = 1
    private static let hyphen = UInt8(ascii: "-")
    private static let space = UInt8(ascii: " ")
    /// Accents that older typesetting puts beside the letter instead of on it.
    static let looseAccents: Set<Character> = ["´", "¨", "ˆ", "˜", "¸", "ˇ", "˘", "˙", "˚", "˝"]

    private var bytes: [UInt8] = []
    /// For each byte, where its character starts in the page's string, and how long that is.
    private var starts: [Int32] = []
    private var lengths: [UInt8] = []

    init(_ text: String) {
        let size = text.utf8.count
        bytes.reserveCapacity(size)
        starts.reserveCapacity(size)
        lengths.reserveCapacity(size)

        enum End { case word, hyphen, softHyphen, other }
        var end = End.other
        var blank: (start: Int, hasBreak: Bool)?
        var place = 0
        for character in text {
            let length = character.utf16.count
            defer { place += length }
            if character.isWhitespace {
                blank = (blank?.start ?? place, blank?.hasBreak == true || character.isNewline)
                continue
            }
            if let gap = blank {
                blank = nil
                if gap.hasBreak, end == .hyphen {
                    bytes[bytes.count - 1] = Self.splitMark
                } else if !(gap.hasBreak && end == .softHyphen), !bytes.isEmpty {
                    append(Self.space, from: gap.start, length: 1)
                }
            }
            if character == "\u{AD}" {
                end = end == .word ? .softHyphen : .other
                continue
            }
            if Self.looseAccents.contains(character) { continue }
            let isHyphen: Bool
            // Nearly every character, so without a list for each.
            if let ascii = character.asciiValue {
                if ascii >= Self.space { append(SearchText.fold(ascii), from: place, length: length) }
                isHyphen = ascii == Self.hyphen
            } else {
                let folded = SearchText.fold(String(character))
                for byte in folded { append(byte, from: place, length: length) }
                isHyphen = folded == [Self.hyphen]
            }
            if isHyphen {
                end = end == .word ? .hyphen : .other
            } else {
                end = character.isLetter || character.isNumber ? .word : .other
            }
        }
    }

    private mutating func append(_ byte: UInt8, from start: Int, length: Int) {
        bytes.append(byte)
        starts.append(Int32(start))
        lengths.append(UInt8(clamping: length))
    }

    /// What was typed, folded as pages are. Empty when there is nothing to look for.
    static func query(_ text: String) -> [UInt8] {
        FoldedText(text).bytes.map { $0 == splitMark ? hyphen : $0 }
    }

    /// Where the query stands in the page's string. Matches do not overlap.
    func ranges(of query: [UInt8]) -> [Range<Int>] {
        guard let first = query.first else { return [] }
        var found: [Range<Int>] = []
        bytes.withUnsafeBufferPointer { bytes in
            query.withUnsafeBufferPointer { query in
                var start = 0
                while start < bytes.count {
                    let byte = bytes[start]
                    guard byte == first || (byte == Self.splitMark && first == Self.hyphen),
                        let end = Self.end(of: query, in: bytes, from: start)
                    else {
                        start += 1
                        continue
                    }
                    found.append(Int(starts[start])..<Int(starts[end - 1]) + Int(lengths[end - 1]))
                    // The rest of a joined letter would give the same place again.
                    start = end
                    while start < bytes.count, starts[start] == starts[end - 1] { start += 1 }
                }
            }
        }
        return found
    }

    private static func end(
        of query: UnsafeBufferPointer<UInt8>, in bytes: UnsafeBufferPointer<UInt8>, from start: Int
    ) -> Int? {
        var place = start, matched = 0
        while matched < query.count {
            guard place < bytes.count else { return nil }
            if bytes[place] == splitMark {
                // "low-income", "low- and" and "population" can all be split at a line end.
                if query[matched] == hyphen {
                    matched += 1
                    if matched < query.count, query[matched] == space { matched += 1 }
                }
            } else if bytes[place] == query[matched] {
                matched += 1
            } else {
                return nil
            }
            place += 1
        }
        return place
    }
}
