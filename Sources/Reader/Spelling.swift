import AppKit

/// The Mac's own dictionary, for `PageText.quote`.
@MainActor enum Spelling {
    /// Whether this is an English word, American or British, or a name.
    ///
    /// English whatever the Mac's language is, as the papers are. In another language it knows
    /// neither half of a split word, and the two are joined. Nothing with a digit is a word here,
    /// though the Mac accepts "10to".
    static func isWord(_ word: String) -> Bool {
        guard !word.contains(where: \.isNumber) else { return false }
        let checker = NSSpellChecker.shared
        return [word, word.prefix(1).uppercased() + word.dropFirst()].contains { word in
            ["en_US", "en_GB"].contains { language in
                checker.checkSpelling(
                    of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil
                ).location == NSNotFound
            }
        }
    }
}
