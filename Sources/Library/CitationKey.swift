import Foundation

/// Citation keys: who, year and first telling word of the title, all lower-case ASCII.
public enum CitationKey {
    private static let skipped: Set<String> = ["a", "an", "the", "on", "of", "in", "for", "and", "to", "from", "with"]

    /// - Parameter used: keys already taken; more title words are added until the key is free.
    public static func make(family: String, isOrganisation: Bool, year: Int?, title: String, used: Set<String>) -> String {
        var name = family
        if isOrganisation {
            // "United Nations UNFPA" is known by its acronym; other organisations by their first word.
            let acronym = name.range(of: #"\b[A-Z]{2,}\b"#, options: .regularExpression).map { String(name[$0]) }
            name = acronym ?? name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        }
        let letters = asciiFold(name).lowercased().filter { $0.isLetter || $0.isNumber }
        let base = letters.isEmpty ? "anon" : letters

        let plain = title.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let words = asciiFold(plain)
            .split { !($0.isLetter || $0.isNumber) }
            .filter { $0.count > 1 && $0.first?.isLetter == true }
            .map { $0.lowercased() }
        let telling = words.filter { !skipped.contains($0) }

        var key = base + (year.map(String.init) ?? "nd") + (telling.first ?? "untitled")
        var extra = telling.dropFirst().makeIterator()
        // A key names a folder, and the disk does not tell "Xu" from "xu".
        let taken = Set(used.map { $0.lowercased() })
        while taken.contains(key) { key += extra.next() ?? "x" }
        return key
    }

    /// Letters that have no decomposition are spelt out first; what is still not ASCII is dropped.
    static func asciiFold(_ text: String) -> String {
        var spelt = text
        for (letter, ascii) in [("ß", "ss"), ("ø", "o"), ("Ø", "O"), ("ł", "l"), ("đ", "d")] {
            spelt = spelt.replacingOccurrences(of: letter, with: ascii, options: .literal)
        }
        let scalars = spelt.decomposedStringWithCompatibilityMapping.unicodeScalars.filter(\.isASCII)
        return String(String.UnicodeScalarView(scalars))
    }

    // MARK: Keys as folder names

    /// Whether a paper may be given this key. It has to work as a file name on any disk, in a
    /// link and after an `@`.
    static func isValid(_ key: String) -> Bool {
        func isPlain(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"):
                true
            default: false
            }
        }
        guard let first = key.utf8.first, let last = key.utf8.last, isPlain(first), isPlain(last) else { return false }
        return key.utf8.count <= 200 && key.lowercased() != "library.bib"
            && key.utf8.allSatisfy { isPlain($0) || "-_.+".utf8.contains($0) }
    }

    /// Whether a folder of this name could be a paper's. Keys the user made may hold more than
    /// `isValid` allows, but the `key 2` of a sync tool can never be one.
    static func canNameFolder(_ name: String) -> Bool {
        guard let first = name.utf8.first, first != UInt8(ascii: ".") else { return false }
        return !name.unicodeScalars.contains { $0.properties.isWhitespace || "/=,{}()\"".unicodeScalars.contains($0) }
    }
}
