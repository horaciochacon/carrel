import Foundation

/// Finds which of the DOIs in a PDF is the paper's own. Its reference list, the data it uses
/// and other articles on the same page have DOIs too, so one that nothing speaks for is not
/// taken: the user is asked instead.
///
/// A supplement or a correction gives the DOI of the paper it belongs to, as the paper itself
/// would, so what kind of writing it is comes first.
enum OwnDOI {
    struct Found: Equatable {
        var doi: String?
        var kind = PaperKind.paper
        /// The DOI of the paper that a supplement belongs to.
        var supplementTo: String?
    }

    static func find(in reading: PDFReading) -> Found {
        let first = reading.opening
        let kind = PaperKind(opening: first)
        let properties = Set(reading.properties.flatMap { DOI.mentions(in: $0).map(\.doi) })
        if kind == .supplement {
            return Found(kind: kind, supplementTo: paper(ofSupplement: first, itself: properties))
        }
        if let stamp = reading.pages.first.flatMap({ arXivStamp(in: $0.text) }) { return Found(doi: stamp, kind: kind) }
        if kind == .preprint { return Found(doi: preprint(in: first), kind: kind) }
        return Found(doi: find(in: reading, kind: kind, properties: properties), kind: kind)
    }

    private static func find(in reading: PDFReading, kind: PaperKind, properties: Set<String>) -> String? {
        // The button on a paper that asks Crossref whether it has been corrected.
        var spoken = Set(reading.pages.flatMap(\.links).compactMap(crossmark))
        if kind == .paper {
            let pages = reading.pages.map { Page($0.text, known: properties.union($0.links.compactMap(linked))) }
            spoken.formUnion(repeated(in: pages))
            // A cover page may come first.
            if let first = pages.first(where: { !$0.isSilent }) {
                // One of the page's own DOIs that cannot be read whole may be another than the rest.
                if first.isUnclear, spoken.isEmpty, properties.isEmpty { return nil }
                spoken.formUnion(first.own)
            }
        }

        switch properties.count {
        case 0: return spoken.count == 1 ? spoken.first : nil
        case 1: return spoken.isEmpty || !spoken.isDisjoint(with: properties) ? properties.first : nil
        default:
            let both = properties.intersection(spoken)
            return both.count == 1 ? both.first : nil
        }
    }

    // MARK: Preprints and supplements

    /// The one beside the words "preprint doi". Any other may be that of the published paper.
    private static func preprint(in text: String) -> String? {
        let found = Set(DOI.mentions(in: text).filter { DOIWords.isPreprints($0, in: text) }.map(\.doi))
        return found.count == 1 ? found.first : nil
    }

    /// - Parameter itself: DOIs in the properties. They may be the file's own, when what looks like
    ///   a supplement is a paper after all, so only the words "supplement to" outweigh them.
    private static func paper(ofSupplement text: String, itself: Set<String>) -> String? {
        let mentions = DOI.mentions(in: text)
        if let named = mentions.first(where: { DOIWords.isAfterSupplementTo($0, in: text) }) { return named.doi }
        let labelled = Set(mentions.filter { DOIWords.isLabelled($0, in: text) }.map(\.doi))
        return labelled.count == 1 && itself.isDisjoint(with: labelled) ? labelled.first : nil
    }

    // MARK: arXiv and links

    /// The number that arXiv prints along the margin, with the subject and date after it. In a
    /// reference the number stands without these.
    private static func arXivStamp(in text: String) -> String? {
        let stamp =
            /arXiv:\s?([a-z\-]+(?:\.[A-Z]{2})?\/\d{7}|\d{4}\.\d{4,5})(?:v\d+)\s+(?:\[[A-Za-z\-.]+\]\s+)?\d{1,2}\s+[A-Z][a-z]{2}\s+\d{4}/
        let found = Set(text.matches(of: stamp).compactMap { DOI.arXiv(String($0.1)) })
        return found.count == 1 ? found.first : nil
    }

    private static func linked(_ address: String) -> String? {
        guard address.lowercased().contains("doi.org/") else { return nil }
        return DOI.typed(address)
    }

    private static func crossmark(_ address: String) -> String? {
        guard address.lowercased().contains("crossmark"), let query = URLComponents(string: address)?.queryItems else { return nil }
        return query.first { $0.name.lowercased() == "doi" }?.value.flatMap(DOI.typed)
    }

    /// DOIs at the edge of more than one page, as in a running footer.
    private static func repeated(in pages: [Page]) -> Set<String> {
        var seen: Set<String> = []
        var again: Set<String> = []
        for page in pages {
            again.formUnion(seen.intersection(page.atEdge))
            seen.formUnion(page.atEdge)
        }
        return again
    }

    // MARK: One page

    private struct Page {
        /// Those that the words around them say are the paper's.
        private(set) var own: Set<String> = []
        private(set) var atEdge: Set<String> = []
        private(set) var isSilent = true
        /// One that seems to be the paper's may go on in the next line, or not.
        private(set) var isUnclear = false

        /// - Parameter known: DOIs that are sure to be whole, to tell where one on the page ends.
        init(_ text: String, known: Set<String>) {
            let lines = text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
            let references = lines.firstIndex { DOIWords.references.isFound(in: $0) }
            let end = references.map { lines[$0].startIndex } ?? text.endIndex
            let mentions = DOI.mentions(in: text)
            isSilent = mentions.isEmpty
            // What the page says of other works has no part in this.
            let candidates = mentions.filter { !DOIWords.isOther($0, in: text) }
            let isAlone = Set(candidates.map(\.doi)).count == 1
            var rivals: Set<String> = []
            for mention in mentions {
                let place = lines.firstIndex { $0.endIndex > mention.range.lowerBound } ?? 0
                let isAtEdge = place < 6 || place >= lines.count - 4
                let isCandidate = candidates.contains(mention)
                let isListed = mention.range.lowerBound >= end
                let isOwn =
                    isCandidate
                    && DOIWords.isOwn(mention, in: text, isAtEdge: isAtEdge, isAlone: isAlone, isListed: isListed)
                guard let doi = OwnDOI.whole(mention, among: mentions, at: place, in: text, of: lines, known: known) else {
                    isUnclear = isUnclear || isOwn && !isListed
                    continue
                }
                if isAtEdge, isCandidate { atEdge.insert(doi) }
                if isOwn, !isListed { own.insert(doi) }
                if isListed ? isOwn : isCandidate { rivals.insert(doi) }
            }
            // Two of one publisher may be two articles on the page.
            let publishers = Dictionary(grouping: rivals.union(own)) { $0.prefix { $0 != "/" } }
            if own.contains(where: { publishers[$0.prefix { $0 != "/" }]?.count != 1 }) { isUnclear = true }
        }
    }

    /// The DOI, or nil when it is not clear whether it goes on in the next line.
    private static func whole(
        _ mention: DOI.Mention, among all: [DOI.Mention], at place: Int, in text: String, of lines: [Substring],
        known: Set<String>
    ) -> String? {
        let after = text[mention.range.lowerBound...].prefix(200).filter { !$0.isWhitespace }.lowercased()
        if let longer = known.filter({ $0.hasPrefix(mention.doi) && after.hasPrefix($0) }).max(by: { $0.count < $1.count }) {
            return longer
        }
        // Without a space after it, a DOI runs into the next word. The link is not misled.
        if let link = known.filter({ mention.doi.hasPrefix($0) }).max(by: { $0.count < $1.count }) { return link }
        guard let longer = mention.longer else { return mention.doi }
        if mention.isCut { return longer }
        // It stands there again with something else after it.
        if all.contains(where: { $0.doi == mention.doi && $0.longer != longer }) { return mention.doi }
        // Only a line that is full is broken.
        let beside = [place - 1, place + 1].filter(lines.indices.contains).map { lines[$0].count }
        if Double(beside.max() ?? 0) > Double(lines[place].count) * 1.15 + 3 { return mention.doi }
        return lines[place].last == "." && mention.range.upperBound == lines[place].endIndex ? longer : nil
    }
}
