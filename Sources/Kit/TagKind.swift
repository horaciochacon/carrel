import Library

/// One way to classify papers, such as by topic. Its tags are a field of the same name in a paper's note.
public struct TagKind: Equatable, Sendable, Identifiable {
    public enum Colour: String, CaseIterable, Sendable { case violet, teal, orange, blue, pink, green, grey }

    /// As in `use:methods`.
    public let name: String
    public var title: String
    /// Always offered. Others come from the papers that have them.
    public var values: [String] = []
    public var colour = Colour.grey
    /// A paper has no more than one of them.
    public var isSingle = false

    public var id: String { name }

    public init(name: String, title: String? = nil, values: [String] = [], colour: Colour = .grey, isSingle: Bool = false) {
        self.name = name
        self.title = title ?? name.capitalizedFirst
        (self.values, self.colour, self.isSingle) = (values, colour, isSingle)
    }

    /// Until the user sets them otherwise.
    public static let standard = [
        TagKind(name: "use", title: "Use in my paper", values: ["introduction", "methods", "results", "discussion"], colour: .violet),
        TagKind(name: "topic", title: "Topic", values: ["population", "climate", "mortality", "forecasting"], colour: .teal),
        TagKind(name: "status", title: "Status", values: ["to read", "reading", "read", "key paper"], colour: .orange, isSingle: true),
    ]
}

/// What the tables `[tags.NAME]` say. They change the usual ones, and add others.
struct TagSettings {
    private(set) var kinds = TagKind.standard
    private var hidden: Set<String> = []
    var shown: [TagKind] { kinds.filter { !hidden.contains($0.name) } }

    struct Wrong: Error { let why: String }

    mutating func set(_ path: [String], to value: TOMLValue) throws(Wrong) {
        guard path.count == 3 else {
            throw Wrong(why: "tags stand in a table for their classification, as in [tags.topic], with values = [\"one\", \"two\"].")
        }
        let name = path[1]
        guard name.first?.isLetter == true, name.allSatisfy({ $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-" || $0 == "_") })
        else {
            throw Wrong(why: "\(name) cannot name a classification. Use small letters, numbers, - and _.")
        }
        guard !NoteFile.ownFields.contains(name) else { throw Wrong(why: "\(name) is already a field that Carrel writes in every note.") }
        var kind = kinds.first { $0.name == name } ?? TagKind(name: name)
        switch (path[2], value) {
        case ("title", .text(let title)) where !title.isEmpty: kind.title = title
        case ("values", .texts(let values)):
            guard values.allSatisfy(TagKind.isUsable) else { throw Wrong(why: "a tag has words in it, and no line break or \".") }
            kind.values = values.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        case ("colour", .text(let text)):
            guard let colour = TagKind.Colour(rawValue: text.lowercased()) else { throw Wrong(why: "a colour can be \(TagKind.colours).") }
            kind.colour = colour
        case ("one", .flag(let flag)): kind.isSingle = flag
        case ("hide", .flag(let flag)): if flag { hidden.insert(name) } else { hidden.remove(name) }
        case ("title", _): throw Wrong(why: "title is a text in quotes.")
        case ("values", _): throw Wrong(why: "values is a list, as in [\"one\", \"two\"].")
        case ("one", _), ("hide", _): throw Wrong(why: "\(path[2]) can be true or false.")
        case ("colour", _): throw Wrong(why: "a colour can be \(TagKind.colours).")
        default: throw Wrong(why: "there is no \(path[2]) for tags. [tags.\(name)] can have title, values, colour, one, hide.")
        }
        if let place = kinds.firstIndex(where: { $0.name == name }) { kinds[place] = kind } else { kinds.append(kind) }
    }

    static var template: [String] {
        var lines = [
            "", "# Tags, in one table for each way to classify papers. Change these, or add tables of your own.",
            "# What a table leaves out stays as usual. Tags that you make in the app need not stand here.",
            "# Each has a colour: \(TagKind.colours).",
            "# If one is true, a paper has no more than one of them. If hide is true, the table is not used.",
        ]
        for kind in TagKind.standard {
            lines += [
                "", "[tags.\(kind.name)]", "# title = \(TOML.quoted(kind.title))",
                "# values = [\(kind.values.map(TOML.quoted).joined(separator: ", "))]", "# colour = \"\(kind.colour.rawValue)\"",
                "# one = \(kind.isSingle)", "# hide = false",
            ]
        }
        return lines
    }
}

extension TagKind {
    static var colours: String { Colour.allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", ") }

    /// It has to fit on a line of the note, and between the quotes of a search.
    public static func isUsable(_ value: String) -> Bool {
        value.contains { !$0.isWhitespace } && value.first?.isWhitespace == false && value.last?.isWhitespace == false
            && !value.contains { $0 == "\"" || $0.isNewline || $0 == "\t" }
    }
}
