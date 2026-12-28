import Foundation

/// DOIs and arXiv numbers in text. They are all given back as lower-case DOIs, without the
/// address or punctuation around them.
enum DOI {
    // MARK: Typed or pasted

    /// The DOI when the text is one, in any of the ways it is written, or an arXiv number, and
    /// nothing else.
    static func typed(_ text: String) -> String? {
        var rest = clean(text).trimmingCharacters(in: quotes.union(.whitespacesAndNewlines)).lowercased()
        for (open, close) in [("<", ">"), ("(", ")"), ("[", "]")] where rest.hasPrefix(open) && rest.hasSuffix(close) {
            rest = String(rest.dropFirst().dropLast())
        }
        var isAddress = false
        while let start = starts.first(where: rest.hasPrefix) {
            isAddress = isAddress || start.hasSuffix("/")
            rest = String(rest.dropFirst(start.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if isAddress {
            rest = String(rest.prefix { $0 != "?" && $0 != "#" })
            rest = rest.removingPercentEncoding ?? rest
        }
        if let doi = arXiv(rest) { return doi }
        guard rest.wholeMatch(of: /10\.\d{4,9}(\.\d+)*\/\S+/) != nil else { return nil }
        return tidied(rest)
    }

    private static let starts = [
        "https://", "http://", "www.", "dx.doi.org/", "doi.org/", "doi:", "doi ", "arxiv.org/abs/", "arxiv.org/pdf/",
        "arxiv.org/html/", "arxiv:", "arxiv ",
    ]
    private static let quotes = CharacterSet(charactersIn: "\"'“”‘’")

    private static let arXivPrefix = "10.48550/arxiv."

    /// The number in a DOI that arXiv gave.
    static func arXivID(_ doi: String) -> String? {
        doi.hasPrefix(arXivPrefix) && doi != arXivPrefix ? String(doi.dropFirst(arXivPrefix.count)) : nil
    }

    /// The DOI that arXiv gives to every paper. It has none for a single version, nor for the
    /// subject that used to stand in the number, as in `math.GT/0309136`.
    static func arXiv(_ number: String) -> String? {
        var number = number.lowercased()
        // The subject and the date, as arXiv prints them after the number.
        if let end = number.firstMatch(of: /\s+\[[a-z\-.]+\](?:\s+\d{1,2}\s+[a-z]{3}\s+\d{4})?$/) {
            number.removeSubrange(end.range)
        }
        if number.hasSuffix("/") { number.removeLast() }
        if number.hasSuffix(".pdf") { number.removeLast(4) }
        guard
            let match = number.wholeMatch(
                of: /(?:(\d\d(?:0[1-9]|1[0-2])\.\d{4,5})|([a-z\-]+)(?:\.[a-z\-]{2,})?\/(\d\d(?:0[1-9]|1[0-2])\d{3}))(?:v\d+)?/)
        else { return nil }
        if let number = match.1 { return arXivPrefix + number }
        guard let archive = match.2, archives.contains(String(archive)), let number = match.3 else { return nil }
        return arXivPrefix + "\(archive)/\(number)"
    }

    /// Those that numbers of the old kind, given out until 2007, begin with.
    private static let archives: Set<String> = [
        "acc-phys", "adap-org", "alg-geom", "ao-sci", "astro-ph", "atom-ph", "bayes-an", "chao-dyn", "chem-ph",
        "cmp-lg", "comp-gas", "cond-mat", "cs", "dg-ga", "funct-an", "gr-qc", "hep-ex", "hep-lat", "hep-ph", "hep-th",
        "math", "math-ph", "mtrl-th", "nlin", "nucl-ex", "nucl-th", "patt-sol", "physics", "plasm-ph", "q-alg",
        "q-bio", "quant-ph", "solv-int", "supr-con",
    ]

    // MARK: Among other words

    /// One place in a text where a DOI stands.
    struct Mention: Equatable {
        var doi: String
        /// What it would be if it went on after the space or line break that ends it.
        var longer: String?
        /// It ends in a sign that no DOI ends in, so it does go on.
        var isCut = false
        var range: Range<String.Index>
    }

    static func mentions(in text: String) -> [Mention] {
        text.matches(of: /10\.\n?\d{4,9}(?:\.\d+)*\/\s{0,2}[^\s"“”|\u{E000}-\u{F8FF}\u{FFFD}-\u{FFFF}]+/.ignoresCase()).compactMap {
            match in
            // Not the tail of another number, as in `110.1000/x`.
            if match.range.lowerBound > text.startIndex {
                let before = text[text.index(before: match.range.lowerBound)]
                if before.isNumber || before == "." { return nil }
            }
            let written = match.output.filter { !$0.isWhitespace }
            // Two addresses that nothing keeps apart. The first is then whole.
            var own = written
            var isWhole = match.range.upperBound == text.endIndex
            if let next = written.dropFirst(3).firstMatch(of: /[,;]?(?:https?:|doi:|10\.\d{4,9}\/)/.ignoresCase()) {
                own = String(written[..<next.range.lowerBound])
                isWhole = true
            }
            // "10.1000/j" is what a space inside a DOI leaves of it.
            guard let doi = tidied(own), doi.drop(while: { $0 != "/" }).count > 3 else { return nil }
            var mention = Mention(doi: doi, range: match.range)
            if !isWhole, let last = own.last {
                let rest = text[match.range.upperBound...]
                let next = rest.drop { $0.isWhitespace }.prefix { !$0.isWhitespace }
                mention.isCut = "-/_(".contains(last) && !next.isEmpty
                // After a full stop, a capital begins the next sentence.
                let couldGoOn =
                    last == "."
                    ? next.first.map { $0.isLowercase || $0.isNumber } == true
                    : rest.first?.isNewline == true && next.contains(where: \.isNumber)
                if mention.isCut || couldGoOn { mention.longer = tidied(own + next) }
            }
            return mention
        }
    }

    /// Without what follows a DOI in a sentence or an address, or names only a piece of the paper.
    static func tidied(_ text: some StringProtocol) -> String? {
        var doi = clean(String(text)).lowercased()
        for (open, close) in [("(", ")"), ("[", "]"), ("<", ">"), ("{", "}")] as [(Character, Character)] {
            // A bracket opened before the DOI closes after it.
            var depth = 0
            if let end = doi.firstIndex(where: { character in
                if character == open { depth += 1 }
                if character == close { depth -= 1 }
                return depth < 0
            }) {
                doi = String(doi[..<end])
            }
        }
        if let supplement = doi.range(of: "/-/") { doi = String(doi[..<supplement.lowerBound]) }
        var isDone = false
        while !isDone {
            isDone = true
            // Footnote marks, and signs that the font has no letter for, are not ASCII.
            if let last = doi.last, !last.isASCII || ".,;:'*([{<".contains(last) {
                doi.removeLast()
                isDone = false
            }
            for page in ["/full", "/abstract", "/pdf", "/epdf", "/meta", "/suppl_file"] where doi.hasSuffix(page) {
                doi.removeLast(page.count)
                isDone = false
            }
        }
        // PLOS and eLife number their figures, tables and supplements.
        if let piece = doi.firstMatch(of: /^(10\.1371\/journal\.[a-z]+\.\d{7})\.[a-z]\d{3}$/) { doi = String(piece.1) }
        if let piece = doi.firstMatch(of: /^(10\.7554\/elife\.\d{5,6})\.\d{3}$/) { doi = String(piece.1) }
        if let number = arXivID(doi) { return arXiv(number) ?? doi }
        return doi.wholeMatch(of: /10\.\d{4,9}(\.\d+)*\/\S+/) != nil ? doi : nil
    }

    /// Typographic hyphens as the plain one, and without the marks that nobody sees.
    private static func clean(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\u{2010}", "\u{2011}": result.append("-")
            case "\u{AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}": continue
            // Some fonts leave these where a space was drawn.
            case "\u{0}"..."\u{8}", "\u{E}"..."\u{1F}", "\u{7F}": continue
            default: result.append(scalar)
            }
        }
        return String(result)
    }
}
