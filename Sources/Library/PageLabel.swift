import Foundation

/// The page in the link that the app put behind a quote, as in `([Appendix, p. 3](carrel://…))`.
extension NoteFile {
    /// Says the new page of a highlight that has moved. A label the user has changed stays.
    /// - Parameters:
    ///   - old: the page that the label must say now, counted from 0 as is `new`.
    ///   - partLabel: as in `setThought`.
    /// - Returns: whether the note had such a label.
    mutating func setPage(_ new: Int, insteadOf old: Int, of h: Highlight, partLabel: String?) -> Bool {
        let lines = NoteLine.split(text)
        // An editor may have broken the line anywhere between two words.
        let gap = #"(?:[ \t]|\r?\n[ \t]*>)+"#
        func pattern(_ words: String) -> String {
            words.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: gap)
        }
        let label = pattern((partLabel.map { "\($0), " } ?? "") + "p.") + gap
        let place = NSRegularExpression.escapedPattern(for: "/\(KeyLinks.encoded(h.part))/\(KeyLinks.encoded(h.id))")
        guard let link = try? NSRegularExpression(pattern: #"\[\#(label)(\#(old + 1))\]\(carrel://[^/()\s]+\#(place)\)"#) else {
            return false
        }

        var isChanged = false
        var result = ""
        var done = 0
        for block in Body(lines).blocks where block.id == h.id {
            result += NoteLine.join(lines[done..<block.quote.lowerBound])
            var quote = NoteLine.join(lines[block.quote])
            // The passage before it may hold such words too.
            if let last = link.matches(in: quote, range: NSRange(quote.startIndex..., in: quote)).last,
                let digits = Range(last.range(at: 1), in: quote)
            {
                quote.replaceSubrange(digits, with: String(new + 1))
                isChanged = true
            }
            result += quote
            done = block.quote.upperBound
        }
        guard isChanged else { return false }
        self = NoteFile(text: result + NoteLine.join(lines[done...]))
        return true
    }
}
