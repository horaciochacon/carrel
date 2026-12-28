import Foundation

/// A BibLaTeX entry. `fields` holds the values as written, so saving an entry never rewrites
/// the user's TeX; the computed properties are plain text for showing and searching.
public struct Reference: Equatable, Sendable {
    public var type: String
    public var key: String
    public var fields: [String: String]
    /// Fields written as a month macro, as in `month = jan`. Braced, BibLaTeX would read the
    /// three letters as text, so they are written back bare.
    public var bareMonths: Set<String>

    public init(type: String, key: String, fields: [String: String], bareMonths: Set<String> = []) {
        self.type = type
        self.key = key
        self.fields = fields
        self.bareMonths = bareMonths
    }

    public var title: String { plain("title") }

    /// A field without its TeX, as it is read.
    public func plain(_ field: String) -> String { TeX.plain(fields[field] ?? "") }

    /// Edited books have no author, so their editors stand in, as in a citation.
    var names: Names { Names(fields["author"] ?? fields["editor"] ?? "") }

    /// Family names.
    public var authors: [String] { names.families }

    /// All of them in one line that can be edited: "Xu, Chi; {World Bank}".
    public var authorList: String {
        let names = names
        return (names.listed + (names.hasOthers ? ["et al."] : [])).joined(separator: "; ")
    }

    public var year: Int? {
        let date = fields["date"] ?? fields["year"] ?? ""
        let digits = date.prefix { $0.isASCII && $0.isNumber }
        return digits.count == 4 ? Int(digits) : nil
    }

    /// A DOI is not prose: only TeX escapes come off, so a `--` inside one survives.
    public var doi: String? {
        let doi = (fields["doi"] ?? "")
            .replacingOccurrences(of: "\\", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return doi.isEmpty ? nil : doi
    }

    /// "Xu", "Hossain Shubho & Islam" or "Xu et al.".
    public var shortAuthors: String { names.short }
}

/// One PDF of a paper, such as the main text or an appendix.
public struct PDFPart: Codable, Equatable, Sendable {
    public var id: String
    public var file: String
    public var label: String
    /// The Word file it was made from, kept beside it.
    public var original: String?
    /// How many bytes that had when it came, to know it again if the user changes it.
    public var originalSize: Int?

    /// The paper itself. It names `main.pdf`, and stands in links.
    public static let mainID = "main"
    public var isMain: Bool { id == Self.mainID }

    enum CodingKeys: String, CodingKey, CaseIterable { case id, file, label, original, originalSize }

    public init(id: String, file: String, label: String, original: String? = nil, originalSize: Int? = nil) {
        self.id = id
        self.file = file
        self.label = label
        self.original = original
        self.originalSize = originalSize
    }
}

/// A rectangle in PDF page coordinates.
public struct Rect: Codable, Equatable, Sendable {
    public var x, y, w, h: Double

    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }
}

public struct Highlight: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var part: String
    /// Counted from 0.
    public var page: Int
    public var rects: [Rect]
    /// Where the passage sits in the page text; nil for a drawn rectangle.
    public var start, length: Int?
    /// 1 to 6.
    public var colour: Int
    public var text: String
    public var created: Date
    /// True when the PDF was replaced and the passage is not in the new one, so that its place
    /// means nothing; otherwise nil, and then not in the file either.
    public var notFound: Bool?
    /// What Zotero calls it, for one that came from there, so that it comes only once.
    public var zotero: String?

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, part, page, rects, start, length, colour, text, created, notFound, zotero
    }

    public init(
        id: String, part: String, page: Int, rects: [Rect], start: Int?, length: Int?,
        colour: Int, text: String, created: Date, notFound: Bool? = nil, zotero: String? = nil
    ) {
        self.id = id
        self.part = part
        self.page = page
        self.rects = rects
        self.start = start
        self.length = length
        self.colour = colour
        self.text = text
        self.created = created
        self.notFound = notFound
        self.zotero = zotero
    }

    /// Its upper edge on the page, whose coordinates count from below.
    public var top: Double? { rects.map { $0.y + $0.h }.max() }

    /// For the reading order in one PDF. Drawn rectangles, which have no place in the text, follow a
    /// page's passages from the top.
    public var place: (Int, Int, Double) { (page, start ?? .max, start == nil ? -(top ?? 0) : 0) }

    /// Short enough to be read in a note, and never two alike in a paper.
    public static func newID(besides taken: Set<String>) -> String {
        let letters = Array("abcdefghijkmnpqrstuvwxyz"), signs = letters + Array("23456789")
        while true {
            var id = ""
            for place in 0..<4 { id.append((place == 0 ? letters : signs).randomElement() ?? "h") }
            if !taken.contains(id) { return id }
        }
    }
}

/// Where a paper's note is. Unless it is there, nothing is written to it, and no second one begins.
public enum NotePlace: Equatable, Sendable {
    /// Under its name, or there has never been one.
    case there
    /// Gone a moment ago. Another program may be about to put it back.
    case away
    /// Gone for good. The paper still shows what the note said last.
    case missing
    /// These files in the paper's folder hold its words. If there is only one, the paper shows them.
    case elsewhere([String])
}

/// A field in a note's YAML that the user, or a tag, has put there.
public enum NoteProperty: Equatable, Sendable {
    case text(String), list([String])

    public var values: [String] {
        switch self {
        case .text(let text): [text]
        case .list(let texts): texts
        }
    }
}

/// What the user changes about the tags of one classification, which is a field in the note's YAML.
public struct TagChange: Equatable, Sendable {
    public let name: String
    public let was: [String]
    public let now: [String]
    /// A paper has no more than one of them.
    public let isSingle: Bool

    public init(name: String, was: [String], now: [String], isSingle: Bool = false) {
        (self.name, self.was, self.now, self.isSingle) = (name, was, now, isSingle)
    }
}

public struct Paper: Equatable, Sendable, Identifiable {
    public var reference: Reference
    public var parts: [PDFPart]
    public var highlights: [Highlight]
    /// Keyed by highlight id.
    public var thoughts: [String: String]
    public var groups: [String]
    /// The user's own fields in the note, by name. Tags are among them.
    public var properties: [String: NoteProperty]
    public var note: NotePlace
    public var added: Date
    /// What could not be read, in words the user can act on.
    public var problems: [String]
    /// The DOI that the open archives were asked about, once they have answered.
    public var searched: String?
    /// Where it came from, such as "doi", "pdf", "typed" or "zotero:" and the name it has there.
    public var source: String?

    public var id: String { reference.key }

    public init(
        reference: Reference, parts: [PDFPart] = [], highlights: [Highlight] = [],
        thoughts: [String: String] = [:], groups: [String] = [], properties: [String: NoteProperty] = [:], note: NotePlace = .there,
        added: Date,
        problems: [String] = [], searched: String? = nil, source: String? = nil
    ) {
        self.reference = reference
        self.parts = parts
        self.highlights = highlights
        self.thoughts = thoughts
        self.groups = groups
        self.properties = properties
        self.note = note
        self.added = added
        self.problems = problems
        self.searched = searched
        self.source = source
    }

    public func part(_ id: String?) -> PDFPart? { parts.first { $0.id == id } }

    /// Highlight ids in reading order, one PDF after the other.
    var readingOrder: [String] {
        func place(_ highlight: Highlight) -> (Int, Int, Int, Double) {
            let part = parts.firstIndex { $0.id == highlight.part } ?? parts.count, (page, start, top) = highlight.place
            return (part, page, start, top)
        }
        return highlights.map { ($0.id, place($0)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// The order of the library: the newest first, and by key those that came together.
    static func isNewer(_ one: Paper, than other: Paper) -> Bool { (other.added, one.id) < (one.added, other.id) }
}
