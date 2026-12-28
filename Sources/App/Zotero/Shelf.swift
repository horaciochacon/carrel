import Kit
import Library
import Sources

/// Tells which papers of Zotero are in the library.
@MainActor struct Shelf {
    private struct Title: Hashable { let words: [UInt8], year: Int, author: [UInt8] }

    private var sources: [String: String] = [:]
    private var dois: [String: String] = [:]
    /// By the names that Zotero has for highlights.
    private var marks: [String: String] = [:]
    private var titles: [Title: [(key: String, hasDOI: Bool)]] = [:]

    init(_ catalogue: Catalogue) {
        for paper in catalogue.papers {
            if let source = paper.source { sources[source] = paper.id }
            let doi = paper.reference.doi.map(LibraryStore.bareDOI)
            if let doi { dois[doi] = paper.id }
            for mark in paper.highlights.compactMap(\.zotero) { marks[mark] = paper.id }
            guard let summary = catalogue.summary(paper.id), let title = Self.title(summary.title, summary.year, summary.authors.first)
            else { continue }
            titles[title, default: []].append((paper.id, doi != nil))
        }
    }

    /// Letters and digits alone, as a title is written in more than one way.
    private static func plain(_ text: String) -> [UInt8] {
        SearchText.fold(text).filter {
            $0 >= 0x80 || UInt8(ascii: "a")...UInt8(ascii: "z") ~= $0 || UInt8(ascii: "0")...UInt8(ascii: "9") ~= $0
        }
    }

    /// - Returns: nil if it says too little to tell one paper from another.
    private static func title(_ title: String, _ year: Int?, _ author: String?) -> Title? {
        let words = plain(title)
        guard !words.isEmpty, let year, let author else { return nil }
        return Title(words: words, year: year, author: plain(author))
    }

    /// By what Zotero calls it, then by the DOI, then by what was marked in it. By title, year and first
    /// author only if one of the two has no DOI, as a preprint can have all three of its paper.
    func key(of paper: ZoteroPaper) -> String? {
        if let key = sources[paper.source] ?? paper.doi.flatMap({ dois[$0] }) { return key }
        if !marks.isEmpty, let key = paper.marks.lazy.compactMap({ marks[$0] }).first { return key }
        guard !titles.isEmpty, let title = Self.title(paper.title, paper.year, paper.firstAuthor) else { return nil }
        let found = titles[title]?.filter { !($0.hasDOI && paper.doi != nil) } ?? []
        return found.count == 1 ? found[0].key : nil
    }
}
