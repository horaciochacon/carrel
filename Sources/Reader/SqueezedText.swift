import Foundation
import Library

/// Text without what differs between two files that say the same: case, accents, blanks, line breaks
/// and the hyphens between two letters. A passage as `PageText.quote` stores it and the page it
/// comes from are the same when squeezed, whatever `quote` decided about a split word.
///
/// Hyphens at numbers stay, since "-0.5" does not say what "0.5" says, and so does a blank between two
/// digits, since "12 3" is not "1 23".
struct SqueezedText: Sendable {
    private(set) var bytes: [UInt8] = []
    /// For each byte, where its character starts and ends in the text, as UTF-16 offsets.
    private var starts: [Int32] = []
    private var ends: [Int32] = []
    /// Whether a new word begins with this byte. The second half of a split word does not begin one.
    private var isApart: [Bool] = []
    /// Of the text it was made from.
    let length: Int
    /// Whether the text stops at the hyphen of a word that goes on elsewhere.
    private(set) var endsSplit = false

    private static let hyphens: Set<Character> = ["-", "\u{2010}", "\u{2011}", "–", "—", "\u{AD}"]

    init(_ text: String) {
        length = text.utf16.count
        bytes.reserveCapacity(length)
        starts.reserveCapacity(length)
        ends.reserveCapacity(length)
        isApart.reserveCapacity(length)

        var place = 0
        /// Whether the last character was a letter, with nothing after it.
        var isAfterLetter = false
        var blank = true, lineBreak = false
        /// One right after a letter, of which the next character decides.
        var hyphen: (character: Character, start: Int)?
        for character in text {
            let start = place
            place += character.utf16.count
            if character.isWhitespace {
                blank = true
                if character.isNewline { lineBreak = true }
                isAfterLetter = false
                continue
            }
            if FoldedText.looseAccents.contains(character) { continue }
            if isAfterLetter, Self.hyphens.contains(character) {
                hyphen = (character, start)
                (blank, lineBreak, isAfterLetter) = (false, false, false)
                continue
            }
            var startsWord = blank
            if let split = hyphen {
                if split.character == "\u{AD}" {
                    startsWord = blank && !lineBreak
                } else if character.isNumber {
                    append(UInt8(ascii: "-"), from: split.start, to: split.start + 1, isApart: false)
                    startsWord = false
                } else {
                    startsWord = !lineBreak
                }
            }
            // Nearly every character is ASCII, so without a list for each.
            let ascii = character.asciiValue.map { SearchText.fold($0) }
            let folded = ascii == nil ? SearchText.fold(String(character)).filter { $0 >= 32 } : []
            // Without one it is such as a soft hyphen that comes after something else.
            guard let first = ascii ?? folded.first, first >= 32 else { continue }
            if blank, hyphen == nil, bytes.last?.isDigit == true, first.isDigit {
                append(UInt8(ascii: " "), from: start - 1, to: start, isApart: true)
            }
            append(first, from: start, to: place, isApart: startsWord)
            for byte in folded.dropFirst() { append(byte, from: start, to: place, isApart: false) }
            hyphen = nil
            (blank, lineBreak) = (false, false)
            isAfterLetter = character.isLetter
        }
        endsSplit = hyphen != nil
    }

    private mutating func append(_ byte: UInt8, from start: Int, to end: Int, isApart: Bool) {
        bytes.append(byte)
        starts.append(Int32(start))
        ends.append(Int32(end))
        self.isApart.append(isApart)
    }

    // MARK: Looking

    /// Every place where the words begin. Two may overlap.
    func places(of words: [UInt8]) -> [Range<Int>] {
        guard !words.isEmpty else { return [] }
        var found: [Range<Int>] = []
        bytes.withUnsafeBytes { bytes in
            words.withUnsafeBytes { words in
                guard let base = bytes.baseAddress, let sought = words.baseAddress else { return }
                var start = 0
                while start + words.count <= bytes.count, let match = memmem(base + start, bytes.count - start, sought, words.count) {
                    start = base.distance(to: UnsafeRawPointer(match))
                    found.append(start..<start + words.count)
                    start += 1
                }
            }
        }
        return found
    }

    /// Where the bytes stand in the text, in whole characters.
    func range(of place: Range<Int>) -> Range<Int> { Int(starts[place.lowerBound])..<Int(ends[place.upperBound - 1]) }

    /// The byte of the first character that begins at an offset of the text or after it.
    func byte(at offset: Int) -> Int { starts.firstIndex { $0 >= offset } ?? bytes.count }

    // MARK: Around a place

    /// What belongs to the same word or number as the first byte and stands before it, when that makes
    /// it say something else: "in" before "significant", "1" before "0.5", or the minus of a number.
    func cutOff(before place: Range<Int>) -> ArraySlice<UInt8> {
        let first = place.lowerBound
        guard first > 0, !isApart[first] else { return [] }
        let (last, next) = (bytes[first - 1], bytes[first])
        let isInside = first > 1 && !isApart[first - 1]
        let isCut =
            starts[first - 1] == starts[first] || last.isLetterByte && next.isLetterByte
            || next.isDigit
                && (last.isDigit || last.isDecimalMark && isInside && bytes[first - 2].isDigit
                    || last == UInt8(ascii: "-") && !(isInside && (bytes[first - 2].isDigit || bytes[first - 2].isLetterByte)))
        guard isCut else { return [] }
        var start = first
        while start > 0, !isApart[start] { start -= 1 }
        return bytes[start..<first]
    }

    /// The same for what follows the last byte.
    func cutOff(after place: Range<Int>) -> ArraySlice<UInt8> {
        let end = place.upperBound
        guard end < bytes.count, !isApart[end] else { return [] }
        let (last, next) = (bytes[end - 1], bytes[end])
        let isCut =
            starts[end - 1] == starts[end] || last.isLetterByte && next.isLetterByte
            || last.isDigit && (next.isDigit || next.isDecimalMark && end + 1 < bytes.count && !isApart[end + 1] && bytes[end + 1].isDigit)
        guard isCut else { return [] }
        var stop = end + 1
        while stop < bytes.count, !isApart[stop] { stop += 1 }
        return bytes[end..<stop]
    }

    func before(_ place: Range<Int>, atMost count: Int) -> ArraySlice<UInt8> { bytes[max(0, place.lowerBound - count)..<place.lowerBound] }
    func after(_ place: Range<Int>, atMost count: Int) -> ArraySlice<UInt8> {
        bytes[place.upperBound..<min(bytes.count, place.upperBound + count)]
    }
}

extension UInt8 {
    /// Every byte of a letter outside ASCII counts as one.
    var isLetterByte: Bool { self >= UInt8(ascii: "a") && self <= UInt8(ascii: "z") || self >= 0x80 }
    var isDigit: Bool { self >= UInt8(ascii: "0") && self <= UInt8(ascii: "9") }
    fileprivate var isDecimalMark: Bool { self == UInt8(ascii: ".") || self == UInt8(ascii: ",") }
}
