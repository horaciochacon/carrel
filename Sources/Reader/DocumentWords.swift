import Library

/// How often a document writes each word, and each pair of words with a hyphen between them. It
/// tells whether a hyphen at the end of a line belongs to the word.
struct DocumentWords: Sendable {
    /// Folded as for searching. "Low-income" counts as "low", "income" and "low-income".
    var counts: [String: Int] = [:]

    init() {}

    /// The words of one page. The halves of a word split at a line end are not words.
    init(_ text: String) {
        /// The last whole word, and whether only a hyphen has come since.
        var before: (word: String, hyphen: Bool)?
        var word = ""
        var isHalf = false
        func close(_ words: inout DocumentWords) {
            guard !word.isEmpty else { return }
            let folded = Self.fold(word)
            if isHalf {
                before = nil
            } else {
                words.counts[folded, default: 0] += 1
                if let before, before.hyphen { words.counts["\(before.word)-\(folded)", default: 0] += 1 }
                before = (folded, false)
            }
            word = ""
            isHalf = false
        }
        /// A hyphen right after a word, and whether a line has ended since.
        var hyphen: (hasBreak: Bool, hasBlank: Bool)?
        for character in text {
            switch PageText.Kind(character) {
            case .word:
                if let split = hyphen {
                    if split.hasBreak {
                        if let half = before?.word { forget(half) }
                        before = nil
                        isHalf = true
                    } else if split.hasBlank {
                        before = nil
                    }
                    hyphen = nil
                }
                word.append(character)
            case .blank:
                close(&self)
                if hyphen == nil { before = nil }
                hyphen?.hasBlank = true
                if character.isNewline { hyphen?.hasBreak = true }
            case .mark:
                let endsWord = !word.isEmpty
                close(&self)
                if endsWord, PageText.hyphens.contains(character) {
                    hyphen = (false, false)
                    before?.hyphen = true
                } else {
                    hyphen = nil
                    before = nil
                }
            }
        }
        close(&self)
        // Its other half is on the next page.
        if hyphen != nil, let half = before?.word { forget(half) }
    }

    private mutating func forget(_ word: String) {
        if let count = counts[word] { counts[word] = count > 1 ? count - 1 : nil }
    }

    mutating func add(_ other: DocumentWords) { counts.merge(other.counts, uniquingKeysWith: +) }

    func count(_ word: String) -> Int { counts[Self.fold(word)] ?? 0 }

    private static func fold(_ word: String) -> String { String(decoding: SearchText.fold(word), as: UTF8.self) }
}
