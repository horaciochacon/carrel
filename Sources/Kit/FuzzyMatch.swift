import Library

/// How well a few typed letters fit a name, for the palette.
public enum FuzzyMatch {
    private static let atWordStart = 8
    private static let atTextStart = 2
    /// As good as a word start, so that "sa" finds "Save" as well as "Switch to Appendix".
    private static let nextToLast = 8
    private static let letter = 1

    /// Each word of the query must have its letters in the text, in order. Letters that begin
    /// words or follow each other count for more and, between equals, a shorter text wins.
    /// Case and accents do not matter.
    /// - Returns: higher is better; nil when it does not fit.
    public static func score(_ query: String, in text: String) -> Int? { score(Query(query), in: Text(text)) }

    /// A text without case and accents, for whoever looks through the same ones on every letter.
    public struct Text: Sendable {
        fileprivate let bytes: [UInt8]
        public init(_ text: String) { bytes = SearchText.fold(text) }
    }

    public struct Query: Sendable {
        fileprivate let words: [[UInt8]]
        public init(_ query: String) { words = SearchText.fold(query).split(separator: UInt8(ascii: " ")).map(Array.init) }
    }

    public static func score(_ query: Query, in text: Text) -> Int? {
        let text = text.bytes
        var total = 0
        for word in query.words {
            guard holds(word, in: text), let best = best(word, in: text) else { return nil }
            total += best
        }
        return total * 1000 - min(text.count, 999)
    }

    /// Most texts do not fit, and this is a quick way to know.
    private static func holds(_ word: [UInt8], in text: [UInt8]) -> Bool {
        var place = 0
        for byte in text where place < word.count && byte == word[place] { place += 1 }
        return place == word.count
    }

    /// The best of all ways to place the letters. Taking the first place of each would miss a
    /// word start that comes later.
    private static func best(_ word: [UInt8], in text: [UInt8]) -> Int? {
        let none = Int.min / 2
        // The best score with the letter before this one at each place, and the same for this one.
        var before = [Int](repeating: none, count: text.count)
        var now = before
        for (number, letter) in word.enumerated() {
            var bestBefore = none
            for place in text.indices {
                now[place] = none
                if text[place] == letter {
                    var score = number == 0 ? 0 : bestBefore
                    if number > 0, place > 0, before[place - 1] > none { score = max(score, before[place - 1] + nextToLast) }
                    if score > none {
                        if place == 0 { score += atTextStart }
                        if place == 0 || !isWordByte(text[place - 1]) { score += atWordStart }
                        now[place] = score + Self.letter
                    }
                }
                bestBefore = max(bestBefore, before[place])
            }
            swap(&before, &now)
        }
        return before.max().flatMap { $0 > none ? $0 : nil }
    }

    /// Letters and digits, and every byte of a letter outside ASCII.
    private static func isWordByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"), 0x80...: true
        default: false
        }
    }
}
