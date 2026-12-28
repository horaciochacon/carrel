/// Decides what stands between the two halves of a word split at a line end.
struct Joints {
    let page: DocumentWords
    let document: DocumentWords
    let isWord: ((String) -> Bool)?

    /// - Parameter goesOn: whether another hyphen follows, as after the "to" of "up-to-date".
    func joint(_ hyphen: Character, before: String, after: String, goesOn: Bool) -> String {
        // This one only ever marks where a word may be split.
        if hyphen == "\u{AD}" { return "" }
        let kept = String(hyphen)

        let isHanging = ["and", "or", "to"].contains(after) && !goesOn
        let isCapitals = before == before.uppercased() && before.contains(where: \.isUppercase)
        // "B- and T-cell", even where "band" is a word, and "10- to 14-year".
        if isHanging, isCapitals || before.last?.isNumber == true { return kept + " " }

        // The document's own way of writing it settles the matter.
        let joined = count(before + after), hyphenated = count("\(before)-\(after)")
        if joined + hyphenated > 0 { return hyphenated >= joined ? kept : "" }

        let isJoinedWord = { isInDictionary(before + after) }
        // "Low- and middle-income", then "up-to-date".
        if isHanging { return isJoinedWord() ? "" : kept + " " }
        if ["and", "or", "to"].contains(after) { return kept }
        guard let last = before.last, let next = after.first, last.isLetter, next.isLetter else { return kept }
        // "HIV-infected", "SARS-CoV-2" and "HIV-AIDS", but not a word of a heading in capitals.
        if isCapitals { return after == after.uppercased() && isJoinedWord() ? "" : kept }
        // A capital starts a name, as in "Sub-Saharan".
        if next.isUppercase { return kept }
        return isCompound(before.lowercased(), after.lowercased()) ? kept : ""
    }

    private func isCompound(_ first: String, _ second: String) -> Bool {
        guard isWord != nil else { return count(first) > 0 && count(second) > 0 }
        return !isInDictionary(first + second) && [first, second].allSatisfy { count($0) > 0 || isInDictionary($0) }
    }

    /// Asks without the number of a note or citation, which stands right after its word in the text.
    private func isInDictionary(_ word: String) -> Bool {
        guard let end = word.lastIndex(where: { !$0.isNumber }) else { return false }
        return isWord?(word[...end].lowercased()) == true
    }

    private func count(_ word: String) -> Int { page.count(word) + document.count(word) }
}
