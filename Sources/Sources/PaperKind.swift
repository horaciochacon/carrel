import Foundation

/// What kind of writing a PDF is, as far as that decides whose DOI is printed in it.
enum PaperKind: Equatable, Sendable {
    case paper
    case preprint
    case supplement
    /// A correction, a retraction, a comment on or a reply to another work, or a review of one.
    case aboutAnother

    /// - Parameter page: the first page with text on it.
    init(opening page: String) {
        let lines = Array(
            page.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(15))
        let opening = lines.prefix(8).joined(separator: "\n")
        // It may stand below a title and its authors.
        if Self.hasSupplementHeading(lines) || Self.supplementTo.isFound(in: lines.joined(separator: "\n")) {
            self = .supplement
        } else if Self.otherLabels.contains(where: { $0.isFound(in: opening) }) {
            self = .aboutAnother
        } else if Self.preprintLabel.isFound(in: opening) || DOIWords.preprint.isFound(in: page) {
            self = .preprint
        } else {
            self = .paper
        }
    }

    // MARK: Supplements

    private static func hasSupplementHeading(_ lines: [String]) -> Bool {
        lines.prefix(8).indices.contains { place in
            let line = lines[place]
            guard heading.isFound(in: line), !issue.isFound(in: line), !pointer.isFound(in: line) else { return false }
            let isAlone = alone.isFound(in: line)
            let below = lines.indices.contains(place + 1) ? lines[place + 1] : ""
            if place == 0 {
                // What is below is the title, unless the line is the first half of one.
                return (isCapital(line) || isAlone) && !(isAlone && joining.isFound(in: below))
            }
            // A title may break before these words, but not after a word that has to go on.
            guard isCapital(line), !unfinished.isFound(in: lines[place - 1]) else { return false }
            return !isAlone || !lowerCase.isFound(in: below) && !pointer.isFound(in: below)
        }
    }

    private static func isCapital(_ line: String) -> Bool {
        line.first(where: \.isLetter)?.isUppercase == true || online.isFound(in: line)
    }

    private static let label: String = {
        let part =
            "(?:materials?|information|data|appendix|appendices|methods?|text|files?|tables?|figures?|notes?|content|results?|legends?|guide)"
        let labels = [
            #"(?:(?:online|electronic|web)(?:[\s-]+only)?\s+)?(?:supplementary|supplemental|supporting)\s+(?:online\s+|digital\s+)?\#(part)"#,
            #"(?:(?:online|web)(?:[\s-]+only)?\s+)?(?:data\s+)?supplement"#,
            #"s\d{1,3}\s+(?:\#(part)|figs?|protocol)"#,
            #"(?:(?:online|web|technical)\s+)?appendix|e(?:appendix|methods|tables?|figures?|text)"#,
            #"web\s+extra(?:\s+material)?|annex|additional\s+file"#,
        ].joined(separator: "|")
        // "Materials and Methods", "Data File", and a letter or number of its own.
        return #"^\W*(?:\#(labels))(?:\s+(?:(?:and|&)\s+)?\#(part))*(?:\s+(?:[a-z]|i{2,3}|iv|vi{0,3})(?=\s*(?:$|[^\w\s])))?"#
    }()
    /// The same words inside a line are the text's own, and so are those that go on as a title
    /// does: "Appendix size".
    private static let heading = Pattern(
        label + #"(?:\s*(?:$|[:.,(|–—]|-\s)|\s+(?:for|to)\b|\s+[a-z]?\d+[a-z]?\b)"#, ignoringCase: true)
    private static let alone = Pattern(label + #"\s*$"#, ignoringCase: true)
    private static let online = Pattern(#"^\W*e(?:appendix|methods|tables?|figures?|text)\b"#, ignoringCase: true)
    /// The part of a journal that a paper is in: "Supplement 1, May 2019" or "Supplement—Heat".
    private static let issue = Pattern(
        #"^\W*supplement\s*(?:—|\d+\s*(?:[,;/]|\d)|(?:\d+\s*)?[,;(|/]?\s*(?:\p{L}+\s+)?(?:19|20)\d\d\b)"#, ignoringCase: true)
    /// An article says where its own supplement is.
    private static let pointer = Pattern(
        #"\b(?:available\s+(?:at|from|online|with|on|as|free)|(?:is|are)\s+available|online at|found (?:at|in|online)|accessed|accompan)"#,
        ignoringCase: true)
    private static let unfinished = Pattern(
        #"\b(?:with|and|or|of|the|a|an|for|from|to|by|using|in|on|as|is|their|its)$"#, ignoringCase: true)
    private static let joining = Pattern(#"^(?:of|from|in|and|with|on|by|or|is|are|as|for|to)\b"#)
    /// Not "mRNA" or an address.
    private static let lowerCase = Pattern(#"^(?!https?:|www\.|doi)\p{Ll}+(?!\p{L})"#)

    // MARK: Writings about another work

    private static let supplementTo = Pattern(
        #"(?m)^\W*supplement\s+to\s*:|formed\s+part\s+of\s+the\s+original\s+submission"#, ignoringCase: true)

    private static let otherLabels = [
        #"(?m)^\W*(?:(?:author|publisher)(?:['’]?s)?\s+)?corrections?\s*(?:$|:|to\b|for\s+\S+\s+et\s+al\b)"#,
        #"(?m)^\W*(?:corrigend(?:um|a)|errat(?:um|a)|addendum|retraction(?:\s+note)?)\s*(?:$|[:.]|(?:to|for|on)\b)"#,
        #"(?m)^\W*(?:editorial\s+)?expression\s+of\s+concern\b"#,
        #"(?m)^\W*(?:invited\s+)?comment(?:ary)?\s*(?:$|:|on\b)|^\W*this\s+article\s+comments\s+on\b"#,
        #"(?m)^\W*(?:in\s+)?reply\s*(?:$|:|to\b)|^\W*(?:the\s+)?authors?['’]?s?['’]?\s+(?:reply|response)\b"#,
        #"(?m)^\W*(?:response|replying)\s+to\s*:"#,
        #"(?m)^\W*book\s+reviews?\b|^\W*peer[\s-]+review\s+(?:file|reports?|history)\b|^\W*decision\s+letter\b"#,
        #"(?m)^\W*(?:reviewers?|referees?)['’]?s?['’]?\s+(?:comments|reports?)\b"#,
    ].map { Pattern($0, ignoringCase: true) }

    private static let preprintLabel = Pattern(
        #"(?m)^\W*(?:(?:bio|med)rxiv\b|preprint\b|electronic\s+copy\s+available\s+at\b)"#, ignoringCase: true)
}
