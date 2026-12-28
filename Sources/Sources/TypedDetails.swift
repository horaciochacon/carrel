import Foundation
import Library

/// What the user types about a paper that no source knows, or knows wrongly, in plain words.
public struct TypedDetails: Equatable, Sendable {
    public var title: String
    /// "Xu, Chi; Kohler, Tim". A corporate name stands in braces.
    public var authors: String
    /// Four digits, or nothing.
    public var year: String

    public init(title: String = "", authors: String = "", year: String = "") {
        self.title = title
        self.authors = authors
        self.year = year
    }

    public init(_ reference: Reference) {
        self.init(title: reference.title, authors: reference.authorList, year: reference.year.map(String.init) ?? "")
    }

    /// The family names, or whole names of organisations, as they are taken from what was typed.
    /// - Parameter before: what came from a reference, whose names need no guessing.
    public func readNames(from before: TypedDetails? = nil) -> [String] { names(from: before).names.map(\.main) }

    private func names(from before: TypedDetails?) -> TypedNames {
        TypedNames(authors, isListed: !authors.isEmpty && (authors == before?.authors || isEdited(before?.authors ?? "")))
    }

    /// Whether the one name that is there is a name from a reference with something changed in it. "García
    /// Márquez, Gabriel J." would look like two people, but it comes from "García Márquez, Gabriel José".
    private func isEdited(_ list: String) -> Bool {
        guard authors.count(where: { $0 == "," }) == 1, !authors.contains(where: { $0 == ";" || $0.isNewline }) else { return false }
        let now = authors.trimmingCharacters(in: .whitespaces)
        return list.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.contains { name in
            guard name.contains(",") else { return false }
            let start = zip(name, now).prefix { $0 == $1 }.count
            let end = zip(name.dropFirst(start).reversed(), now.dropFirst(start).reversed()).prefix { $0 == $1 }.count
            // Whoever types other names keeps next to nothing of this one.
            return 2 * (start + end) >= name.count
        }
    }

    /// - Parameter used: citation keys already taken.
    public func reference(doi: String?, used: Set<String>) -> Reference { reference(doi: doi, used: used, from: nil) }

    private func reference(doi: String?, used: Set<String>, from before: TypedDetails?) -> Reference {
        var item = Item()
        item.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let read = names(from: before)
        item.authors = read.names
        item.date = Int(year.trimmingCharacters(in: .whitespaces)).map { [$0] } ?? []
        item.doi = doi ?? ""
        var reference = BibEntry.reference(item, used: used)
        if read.hasOthers, let author = reference.fields["author"] { reference.fields["author"] = author + " and others" }
        return reference
    }

    /// The reference with only what the user has changed in it, so that the rest keeps its TeX.
    /// - Parameter before: what they started from.
    public func changing(_ reference: Reference, from before: TypedDetails, used: Set<String>) -> Reference {
        let typed = self.reference(doi: nil, used: used, from: before)
        var new = reference
        if title != before.title { new.fields["title"] = typed.fields["title"] }
        if authors != before.authors {
            // An edited book has no author, and its editors were on show.
            let field = reference.fields["author"] == nil && reference.fields["editor"] != nil ? "editor" : "author"
            new.fields[field] = typed.fields["author"]
        }
        if year != before.year {
            new.fields["date"] = typed.fields["date"]
            new.fields["year"] = nil
            new.fields["month"] = nil
            new.bareMonths = []
        }
        // Capitals make no difference to the folder that the key names.
        let isTaken = used.contains { $0.lowercased() == reference.key.lowercased() }
        if self != before || isTaken { new.key = typed.key }
        return new
    }
}
