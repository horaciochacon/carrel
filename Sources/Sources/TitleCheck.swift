import Foundation
import Library

/// Whether a paper has the title that the registry gives for its DOI.
enum TitleCheck {
    /// - Returns: false when the title is not there, or too little of it to be sure. Without a
    ///   title, or with hardly any text to look in, there is nothing to say.
    static func isPlausible(_ title: String, in pages: [String]) -> Bool {
        let text = letters(in: pages.joined(separator: " "))
        let whole = words(in: title)
        guard !whole.isEmpty, text.count >= 12 else { return true }
        // Words so few are in many papers, but at the top of only a few.
        guard isLong(whole) else { return pages.contains { isAtTheTop(whole, of: String($0.prefix(1000))) } }
        if isIn(text, title) { return true }
        // A subtitle, or the title in another language, may be left out or set apart.
        let parts = breaks.replacing(in: title, with: "\n").split(separator: "\n").map(String.init)
        return parts.enumerated().contains { place, part in
            let words = words(in: part)
            // The title itself may be "National burden of stroke". A subtitle says less.
            return isLong(words) && telling(words).count >= (place == 0 ? 1 : 2) && isIn(text, part)
        }
    }

    private static let breaks = Pattern(#"[:?\[\]]|\.(?=\s|$)|\s[-–—/=]\s|—"#)

    private static func isAtTheTop(_ title: [String], of page: String) -> Bool {
        let title = " " + title.joined(separator: " ") + " "
        // A hyphen at the end of a line may be the word's own.
        return [page, page.replacing(/[-\u{AD}\u{2010}]\s*\n\s*/, with: "")].contains {
            (" " + words(in: $0).joined(separator: " ") + " ").contains(title)
        }
    }

    /// Whether it is enough to tell one paper from another.
    private static func isLong(_ words: [String]) -> Bool {
        let count = words.map(\.count).reduce(0, +)
        return count >= 20 || words.count >= 3 && count >= 10
    }

    /// Without the words of "a systematic analysis for the Global Burden of Disease Study 2019",
    /// which many papers share.
    private static func telling(_ words: [String]) -> [String] {
        words.filter { !common.contains($0) && !$0.allSatisfy(\.isNumber) }
    }

    private static let common = Set(
        """
        a an the of and or in on for from to with by at as is are its their between among using based
        systematic scoping narrative literature review reviews meta analysis analyses metaanalysis randomised randomized
        controlled clinical trial trials cohort case control cross sectional longitudinal prospective retrospective
        observational population national nationwide multicentre multicenter modelling modeling study studies survey
        report results findings evidence update protocol overview introduction perspective global burden disease
        forecasting comparative risk assessment comprehensive demographic regional regions countries territories
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Up to one letter in five may differ. That is not enough, since the titles on two diseases
    /// may differ in one word alone: those that tell a title from others have to be there. Titles
    /// in the registry and on the paper do differ a little, so two letters of a long word may be
    /// others, and in a title with many such words one in eight may be missing.
    private static func isIn(_ text: [UInt8], _ title: String) -> Bool {
        let letters = letters(in: title)
        if Data(text).range(of: Data(letters)) != nil { return true }
        let words = telling(words(in: title)).map { Array($0.utf8) }
        let allowed = letters.count / 5
        return !words.isEmpty
            && places(of: letters, in: text, errors: allowed).contains { end in
                let place = Array(text[max(0, end - letters.count - allowed)..<end])
                let missing = words.count { ends(of: $0, in: place, errors: min(2, $0.count / 4)).isEmpty }
                return missing <= words.count / 8
            }
    }

    /// A page may be a list of a hundred papers with nearly this title. If it is not among the best
    /// few, it is not there.
    private static let mostPlaces = 8

    /// The ends of the places most like the title, the best first. Ends next to each other are one
    /// place, with its closest end and its last, which may take in a letter more of the last word.
    private static func places(of title: [UInt8], in text: [UInt8], errors allowed: Int) -> [Int] {
        var places: [(best: (end: Int, errors: Int), last: Int)] = []
        for now in ends(of: title, in: text, errors: allowed) {
            if let place = places.last, now.end - place.last <= max(allowed, 1) {
                places[places.count - 1] = (now.errors < place.best.errors ? now : place.best, now.end)
            } else {
                places.append((now, now.end))
            }
        }
        return places.sorted { $0.best.errors < $1.best.errors }.prefix(mostPlaces).flatMap { [$0.best.end, $0.last] }
    }

    /// Lower case without accents, and without anything between the letters, since a title is
    /// broken into lines and its words into halves.
    private static func letters(in text: String) -> [UInt8] {
        Array(String(String.UnicodeScalarView(plain(text).unicodeScalars.filter(CharacterSet.alphanumerics.contains))).utf8)
    }

    /// Without the number of a footnote after a word.
    private static func words(in text: String) -> [String] {
        plain(text).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.map { word in
            let end = word.lastIndex { !$0.isNumber }
            return end.map { String(word[...$0]) } ?? word
        }
    }

    /// Greek letters are spelt out, as many a title does.
    private static func plain(_ text: String) -> String {
        String(decoding: SearchText.fold(text), as: UTF8.self)
            .reduce(into: "") { $0 += greek[$1] ?? String($1) }
    }

    private static let greek: [Character: String] = [
        "α": "alpha", "β": "beta", "γ": "gamma", "δ": "delta", "ε": "epsilon", "ζ": "zeta", "η": "eta", "θ": "theta",
        "ι": "iota", "κ": "kappa", "λ": "lambda", "μ": "mu", "ν": "nu", "ξ": "xi", "ο": "omicron", "π": "pi",
        "ρ": "rho", "σ": "sigma", "τ": "tau", "υ": "upsilon", "φ": "phi", "χ": "chi", "ψ": "psi", "ω": "omega",
    ]

    /// Where in `text` something ends that becomes `title` when no more than so many letters are
    /// changed, left out or put in.
    private static func ends(of title: [UInt8], in text: [UInt8], errors allowed: Int) -> [(end: Int, errors: Int)] {
        // Row by row over the title, where beginning anywhere in the text costs nothing.
        var column = Array(0...title.count)
        var ends: [(end: Int, errors: Int)] = []
        for (end, letter) in text.enumerated() {
            var diagonal = column[0]
            for place in 1...title.count {
                let above = column[place]
                column[place] = min(above + 1, column[place - 1] + 1, diagonal + (title[place - 1] == letter ? 0 : 1))
                diagonal = above
            }
            if column[title.count] <= allowed { ends.append((end + 1, column[title.count])) }
        }
        return ends
    }
}
