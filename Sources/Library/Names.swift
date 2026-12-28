import Foundation

/// The family names in a BibLaTeX name list such as `author`.
struct Names {
    private(set) var families: [String] = []
    /// As they are read aloud: "Chi Xu".
    private(set) var full: [String] = []
    /// As the user would type them: "Xu, Chi", or a corporate name in braces.
    var listed: [String] { written.map(Self.listed) }
    private var written: [String] = []
    /// The list ends in "and others".
    private(set) var hasOthers = false

    /// "Xu", "Hossain Shubho & Islam" or "Xu et al.".
    var short: String {
        guard let first = families.first else { return "" }
        if families.count > 2 || hasOthers { return "\(first) et al." }
        return families.joined(separator: " & ")
    }

    init(_ field: String) {
        var name: [String] = []
        for word in Self.split(field, where: \.isWhitespace) + ["and"] {
            guard word.lowercased() == "and" else {
                name.append(word)
                continue
            }
            if name == ["others"] {
                hasOthers = true
            } else if !name.isEmpty {
                let joined = name.joined(separator: " ")
                families.append(TeX.plain(Self.family(of: joined)))
                full.append(TeX.plain(Self.full(of: joined)))
                written.append(joined)
            }
            name = []
        }
    }

    /// "Family, Given", "Family, Jr, Given", "Given von Family", or a braced corporate name.
    private static func family(of name: String) -> String {
        let parts = split(name, where: { $0 == "," })
        if name.contains(","), let family = parts.first { return family }
        let words = split(name, where: \.isWhitespace)
        // A braced name is one word, so it comes through whole. A lower-case particle
        // such as "van" starts the family name.
        let particle = words.dropLast().firstIndex { $0.first?.isLowercase == true }
        return words[(particle ?? max(words.count - 1, 0))...].joined(separator: " ")
    }

    private static func listed(_ name: String) -> String {
        if name.hasPrefix("{"), split(name, where: { $0.isWhitespace || $0 == "," }).count == 1 { return "{\(TeX.plain(name))}" }
        let parts = split(name, where: { $0 == "," })
        if parts.count > 1 { return parts.map(TeX.plain).joined(separator: ", ") }
        let family = family(of: name)
        return [family, String(name.dropLast(family.count))].map(TeX.plain).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Given name first, and "Jr" last.
    private static func full(of name: String) -> String {
        let parts = split(name, where: { $0 == "," })
        guard parts.count > 1, let family = parts.first, let given = parts.last else { return parts.first ?? name }
        return ([given, family] + parts.dropFirst().dropLast()).joined(separator: " ")
    }

    /// Splits outside braces, dropping empty pieces.
    private static func split(_ text: String, where separates: (Character) -> Bool) -> [String] {
        var pieces: [String] = []
        var piece = ""
        var depth = 0
        var escaped = false
        for character in text {
            if !escaped {
                if character == "{" { depth += 1 }
                if character == "}" { depth -= 1 }
            }
            escaped = !escaped && character == "\\"
            if depth == 0 && separates(character) {
                if !piece.isEmpty { pieces.append(piece) }
                piece = ""
            } else {
                piece.append(character)
            }
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
    }
}
