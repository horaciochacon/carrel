import Foundation
import Library

/// Makes a registry record into a reference.
enum Normalise {
    private static let types = [
        "journal-article": "article-journal", "book-chapter": "chapter", "book-section": "chapter",
        "book-part": "chapter", "edited-book": "book", "monograph": "book", "reference-book": "book",
        "book": "book", "posted-content": "article", "proceedings-article": "paper-conference",
        "report": "report", "report-component": "report", "dataset": "dataset", "dissertation": "thesis",
        "article-journal": "article-journal", "chapter": "chapter", "article": "article",
    ]

    private static let markupTags = Pattern(
        #"</?(?:mml:[a-z]+|jats:[a-z-]+|scp|span|math|mrow|mi|mn|mo|msub|msup|tex-math|inline-formula)[^>]*>"#,
        ignoringCase: true)
    private static let spaceRun = Pattern(#"\s+"#)
    private static let titleSpacing: [(Pattern, String)] = [
        (Pattern(#"\s*<(sub|sup)>\s*"#), "<$1>"),
        (Pattern(#"\s*</(sub|sup)>"#), "</$1>"),
        (Pattern(#"<(i|b)>\s+"#), "<$1>"),
        (Pattern(#"\s+</(i|b)>"#), "</$1>"),
        (Pattern(#"(\d)\s+\.(\d)"#), "$1.$2"),
    ]
    private static let placeAndPublisher = Pattern(#"^([A-Z][A-Za-z .]+,\s*[A-Z]{2}):\s*(.+)$"#)
    private static let countryCode = Pattern(#"^[A-Z]{2}\z"#)

    /// - Parameters:
    ///   - csl: the record as CSL JSON.
    ///   - used: citation keys the new one must not repeat.
    static func reference(csl: Data, used: Set<String>) throws(RegistryError) -> Reference {
        BibEntry.reference(try item(CSLRecord(json: csl)), used: used)
    }

    private static func item(_ record: CSLRecord) throws(RegistryError) -> Item {
        var item = Item()
        let registryType = try record.text("type")
        item.type = types[registryType] ?? registryType
        let doi = try record.text("DOI").trimmed
        if doi.lowercased().hasPrefix("10.2760/") { item.type = "report" }  // JRC publications

        item.title = try title(record)
        item.authors = try names(record.list("author"))
        item.editors = try names(record.list("editor"))
        if let container = record.first("container-title") {
            item.container = try unescapedLine(container)
        }
        if item.type == "article-journal", let short = record.first("container-title-short") {
            guard let short = short as? String else { throw .unreadable }
            let abbreviation = short.replacingOccurrences(of: ".", with: "").trimmed
            // The full name again is not an abbreviation.
            if abbreviation != item.container { item.shortContainer = abbreviation }
        }
        if let series = record.first("collection-title") {
            item.series = try CSLRecord.written(series).trimmed
        }

        // All three are read, so that a malformed one makes the record unreadable.
        let issued = try record.dateParts("issued")
        let printed = try record.dateParts("published-print")
        let online = try record.dateParts("published-online")
        item.date = [issued, printed, online].first { !$0.isEmpty } ?? []

        item.volume = try record.scalar("volume")?.trimmed ?? ""
        item.number = try record.scalar("issue")?.trimmed ?? ""
        item.version = try record.scalar("version")?.trimmed ?? ""
        item.publisher = try record.scalar("publisher")?.trimmed ?? ""
        let page = try record.text("page")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .trimmed
        let articleNumber = try record.text("article-number").trimmed
        item.page = page.isEmpty ? articleNumber : page
        if let isbn = record.first("ISBN") { item.isbn = try CSLRecord.written(isbn) }

        if let parts = placeAndPublisher.groups(in: item.publisher) {
            item.place = parts[1]
            item.publisher = parts[2]
        }
        var place = try record.text("publisher-place")
        if place.isEmpty { place = try record.text("publisher-location") }
        place = place.trimmed
        // A country code is not a place to print.
        if !place.isEmpty, countryCode.groups(in: place) == nil { item.place = place }

        if !doi.isEmpty {
            item.doi = doi.lowercased()
        } else {
            item.url = try record.scalar("URL") ?? ""
        }
        // Nothing is made of retractions and corrections, but a malformed list makes the record unreadable.
        _ = try record.list("updated-by")
        _ = try record.list("update-to")
        return item
    }

    private static func title(_ record: CSLRecord) throws(RegistryError) -> String {
        // An absent or empty title is allowed; a list holding null is not.
        if let list = record["title"] as? [Any], list.first is NSNull { throw .unreadable }
        let value = record.first("title") ?? ""
        guard let raw = value as? String else { throw .unreadable }
        var title = spaceRun.replacing(in: HTMLEntities.unescape(raw), with: " ")
        title = markupTags.replacing(in: title, with: "")
        for (pattern, template) in titleSpacing {
            title = pattern.replacing(in: title, with: template)
        }
        title =
            title
            .replacingOccurrences(of: "\u{2010}", with: "-")
            .replacingOccurrences(of: "\u{2011}", with: "-")
            .trimmed
        if title.hasSuffix("."), !title.hasSuffix("..") { title.removeLast() }
        return title
    }

    private static func unescapedLine(_ value: Any) throws(RegistryError) -> String {
        guard let text = value as? String else { throw .unreadable }
        return HTMLEntities.unescape(spaceRun.replacing(in: text, with: " ")).trimmed
    }

    private static func names(_ records: [CSLRecord]) throws(RegistryError) -> [Name] {
        var names: [Name] = []
        for record in records {
            if record["family"] != nil {
                var person = Name.Person(family: try record.text("family").trimmed)
                person.given = try record.text("given").trimmed
                person.particle = try record.scalar("non-dropping-particle") ?? ""
                person.suffix = try record.scalar("suffix") ?? ""
                names.append(.person(person))
            } else {
                var literal = try record.text("literal")
                if literal.isEmpty { literal = try record.text("name") }
                literal = literal.trimmed
                while literal.hasSuffix(".") { literal.removeLast() }
                while literal.hasSuffix(",") { literal.removeLast() }
                literal = literal.trimmed
                if !literal.isEmpty { names.append(.organisation(literal)) }
            }
        }
        return names
    }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
