import Foundation
import Library

enum Name {
    struct Person {
        var family: String
        var given = ""
        var particle = ""
        var suffix = ""
    }

    case person(Person)
    case organisation(String)
}

/// A normalised record, before it is written as BibLaTeX. Empty means absent.
struct Item {
    var type = ""
    var title = ""
    var authors: [Name] = []
    var editors: [Name] = []
    var container = ""
    var shortContainer = ""
    var series = ""
    var date: [Int] = []
    var volume = ""
    var number = ""
    var version = ""
    var edition = ""
    /// Such as "PhD thesis", where the type alone does not say it.
    var kind = ""
    var publisher = ""
    var place = ""
    var page = ""
    var isbn = ""
    var doi = ""
    var url = ""
}

/// Writes a normalised record as a BibLaTeX entry.
enum BibEntry {
    private static let types = [
        "article-journal": "article", "chapter": "incollection", "book": "book", "report": "report",
        "dataset": "dataset", "article": "online", "webpage": "online", "paper-conference": "inproceedings",
        "thesis": "thesis",
    ]
    /// Braced twice, so BibLaTeX keeps their capitals.
    private static let protected = ["title", "booktitle", "maintitle", "series", "subtitle", "publisher", "institution"]
    /// Where a TeX command would be read as part of the address or number.
    private static let verbatim: Set<String> = ["url", "doi", "eprint", "isbn"]
    private static let escapes = [
        ("\\", #"\textbackslash{}"#), ("&", #"\&"#), ("#", ##"\#"##), ("_", #"\_"#), ("$", #"\$"#),
    ]
    private static let commands = [("i", #"\emph{"#), ("sub", #"\textsubscript{"#), ("sup", #"\textsuperscript{"#)]

    private static let barePercent = Pattern(#"(?<!\\)%"#)
    private static let styleTag = Pattern(#"<(/?)(i|sub|sup)>"#)
    private static let boldTag = Pattern(#"</?b>"#)
    private static let hyphens = Pattern("-+")

    static func reference(_ item: Item, used: Set<String>) -> Reference {
        let type = types[item.type] ?? "misc"
        var fields: [String: String] = [:]
        func set(_ name: String, _ value: String) {
            guard !value.isEmpty else { return }
            fields[name] = balanced(value, in: name)
        }

        if !item.authors.isEmpty { fields["author"] = names(item.authors) }
        if !item.editors.isEmpty { fields["editor"] = names(item.editors) }
        fields["title"] = balanced(markup(item.title), in: "title")
        let date = type == "dataset" ? Array(item.date.prefix(1)) : item.date
        set("date", date.enumerated().map { $0 == 0 ? "\($1)" : String(format: "%02d", $1) }.joined(separator: "-"))
        set(type == "article" ? "journaltitle" : "booktitle", markup(item.container))
        set("shortjournal", escaped(item.shortContainer))
        set("series", markup(item.series))
        set("volume", escaped(item.volume))
        set("number", escaped(item.number))
        set("version", escaped(item.version))
        set("edition", escaped(item.edition))
        set("type", escaped(item.kind))
        set("pages", escaped(hyphens.replacing(in: item.page, with: "--")))
        set(type == "report" || type == "thesis" ? "institution" : "publisher", escaped(item.publisher))
        set("location", escaped(item.place))
        set("isbn", item.isbn)
        set("doi", item.doi)
        if let number = DOI.arXivID(item.doi) {
            set("eprinttype", "arxiv")
            set("eprint", number)
            set("journaltitle", "arXiv")
            fields["publisher"] = nil
        }
        set("url", item.url)
        for name in protected {
            if let value = fields[name] { fields[name] = "{\(value)}" }
        }
        return Reference(type: type, key: key(item, used: used), fields: fields)
    }

    private static func key(_ item: Item, used: Set<String>) -> String {
        let first = (item.authors.isEmpty ? item.editors : item.authors).first
        let (family, isOrganisation) =
            switch first {
            case .person(let person): (person.family, false)
            case .organisation(let name): (name, true)
            case nil: ("", false)
            }
        return CitationKey.make(
            family: family, isOrganisation: isOrganisation, year: item.date.first, title: item.title, used: used)
    }

    private static func names(_ names: [Name]) -> String {
        // Each part is made safe on its own, so a brace in one cannot pair with the braces added here.
        func safe(_ part: String) -> String { balanced(part, in: "author") }
        return names.map { name in
            switch name {
            case .organisation(let literal):
                return "{\(safe(escaped(literal)))}"
            case .person(let person):
                let family = safe([person.particle, person.family].filter { !$0.isEmpty }.joined(separator: " "))
                if person.given.isEmpty { return "{\(family)}" }
                return [family, safe(person.suffix), safe(person.given)].filter { !$0.isEmpty }.joined(separator: ", ")
            }
        }.joined(separator: " and ")
    }

    private static func escaped(_ text: String) -> String {
        var text = text
        for (character, escape) in escapes {
            text = text.replacingOccurrences(of: character, with: escape, options: .literal)
        }
        return barePercent.replacing(in: text, with: #"\\%"#)
    }

    /// Escapes, then turns the few tags a title may keep into TeX commands.
    private static func markup(_ text: String) -> String {
        var text = escaped(text)
        // A tag without its partner would leave a command open, so then no tag becomes a command.
        if !isNested(text) { text = styleTag.replacing(in: text, with: "") }
        for (tag, command) in commands {
            text = text.replacingOccurrences(of: "<\(tag)>", with: command)
                .replacingOccurrences(of: "</\(tag)>", with: "}")
        }
        return boldTag.replacing(in: text, with: "")
    }

    private static func isNested(_ text: String) -> Bool {
        var open: [Substring] = []
        for match in text.matches(of: /<(\/?)(i|sub|sup)>/) {
            if match.1.isEmpty {
                open.append(match.2)
            } else if open.popLast() != match.2 {
                return false
            }
        }
        return open.isEmpty
    }

    /// Registry text may hold a brace with no partner, which would make the whole bibliography
    /// unreadable. BibTeX counts even escaped braces, so such a brace is spelt as a command,
    /// or percent-encoded in an address. A value that is already sound is left as it is.
    private static func balanced(_ value: String, in field: String) -> String {
        var characters = Array(value.unicodeScalars)
        // A backslash before a brace, or at the very end, would escape a delimiter.
        var i = characters.count - 1
        var beforeDelimiter = true
        while i >= 0 {
            if characters[i] == "\\" && beforeDelimiter {
                characters.remove(at: i)
            } else {
                beforeDelimiter = characters[i] == "{" || characters[i] == "}"
            }
            i -= 1
        }

        var open: [Int] = []
        var unmatched: Set<Int> = []
        for (index, character) in characters.enumerated() {
            if character == "{" {
                open.append(index)
            } else if character == "}", open.popLast() == nil {
                unmatched.insert(index)
            }
        }
        unmatched.formUnion(open)

        let isVerbatim = verbatim.contains(field)
        var result = String.UnicodeScalarView()
        for (index, character) in characters.enumerated() {
            guard unmatched.contains(index) else {
                result.append(character)
                continue
            }
            let spelt =
                character == "{"
                ? (isVerbatim ? "%7B" : #"\textbraceleft{}"#) : (isVerbatim ? "%7D" : #"\textbraceright{}"#)
            result.append(contentsOf: spelt.unicodeScalars)
        }
        return String(result)
    }
}
