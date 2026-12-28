import Foundation

/// The details of an entry in Zotero's own words, and what they are in ours.
struct ZoteroRecord: Sendable {
    struct Creator: Sendable {
        let role, first, last: String
        /// Such as an organisation.
        let isOneName: Bool

        var name: Name {
            if isOneName { return .organisation(last) }
            var person = Name.Person(family: last, given: first)
            // "Martin Luther, Jr."
            if let comma = first.lastIndex(of: ",") {
                person.given = String(first[..<comma])
                person.suffix = first[comma...].dropFirst().trimmingCharacters(in: .whitespaces)
            }
            return .person(person)
        }
    }

    let key: String
    let type: String
    var fields: [String: String] = [:]
    var creators: [Creator] = []

    private static let types = [
        "journalArticle": "article-journal", "magazineArticle": "article-journal", "newspaperArticle": "article-journal",
        "book": "book", "bookSection": "chapter", "encyclopediaArticle": "chapter", "dictionaryEntry": "chapter",
        "report": "report", "dataset": "dataset", "preprint": "article", "conferencePaper": "paper-conference", "thesis": "thesis",
        "webpage": "webpage", "blogPost": "webpage", "forumPost": "webpage",
    ]
    /// Whoever made the thing, by the names that kinds other than papers have for them.
    private static let makers: Set<String> = [
        "author", "programmer", "presenter", "inventor", "artist", "director", "podcaster", "cartographer", "interviewee", "sponsor",
    ]

    private static let span = Pattern(#"</?span[^>]*>"#, ignoringCase: true)
    /// Where the DOI stands for a kind that has no field for it.
    private static let doiInExtra = Pattern(#"(?m)^\s*DOI:\s*(\S+)"#, ignoringCase: true)

    /// The first of the fields that has something in it.
    private func field(_ names: String...) -> String {
        names.lazy.compactMap { fields[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
    }

    // These are asked of everything in Zotero at once, so a pattern is only used where it may find something.

    var title: String {
        let title = field("title", "caseName", "nameOfAct", "subject")
        return title.contains("<") ? Self.span.replacing(in: title, with: "") : title
    }
    var authors: [Name] { creators.filter { Self.makers.contains($0.role) }.map(\.name) }
    var editors: [Name] { creators.filter { $0.role == "editor" }.map(\.name) }
    var container: String { field("publicationTitle", "bookTitle", "proceedingsTitle", "encyclopediaTitle", "dictionaryTitle") }
    /// Zotero puts the date in numbers before the words that the user gave, with 00 for what is not known.
    var date: [Int] {
        let parts = field("date").prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2] else { return [] }
        return Array(parts.map { Int($0) ?? 0 }.prefix { $0 > 0 })
    }
    /// As it was typed.
    var doi: String {
        let doi = field("DOI"), extra = field("extra")
        if !doi.isEmpty || extra.range(of: "doi:", options: .caseInsensitive) == nil { return doi }
        return Self.doiInExtra.groups(in: extra)?[1] ?? ""
    }

    /// All of it, for a paper that is added.
    var item: Item {
        var item = Item()
        item.type = Self.types[type] ?? ""
        (item.title, item.authors, item.editors, item.container, item.date) = (title, authors, editors, container, date)
        if item.type == "article-journal" {
            let short = field("journalAbbreviation").replacingOccurrences(of: ".", with: "")
            if short != item.container { item.shortContainer = short }
        }
        item.series = field("series", "seriesTitle")
        item.volume = field("volume")
        item.number = field("issue", "reportNumber", "seriesNumber")
        item.version = field("versionNumber")
        item.edition = field("edition")
        item.kind = field("thesisType", "reportType")
        item.publisher = field("publisher", "institution", "university", "repository")
        item.place = field("place")
        item.page = field("pages").replacing(/[–—]/, with: "-")
        item.isbn = field("ISBN").split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        item.doi = DOI.typed(doi) ?? ""
        if item.doi.isEmpty { item.url = field("url") }
        return item
    }
}
