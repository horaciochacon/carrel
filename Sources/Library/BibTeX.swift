import Foundation

package struct BibError: Error, Equatable {
    package let line: Int
    package let message: String
}

/// Reads and writes BibLaTeX. Every entry has its fields in the same order, as a person would list them.
public enum BibTeX {
    private static let fieldOrder =
        ("author editor title booktitle maintitle series journaltitle shortjournal date volume number pages "
        + "edition version type institution publisher location doi eprint eprinttype url urldate ids").split(separator: " ").map(
            String.init)

    private static let rank = Dictionary(uniqueKeysWithValues: fieldOrder.enumerated().map { ($1, $0) })

    private static let months = Set("jan feb mar apr may jun jul aug sep oct nov dec".split(separator: " ").map(String.init))

    /// Every BibTeX style defines these, so they need no `@string`.
    static func isMonth(_ word: String) -> Bool { months.contains(word.lowercased()) }

    package static func parse(_ text: String) throws(BibError) -> [Reference] {
        var scanner = BibScanner(text)
        return try scanner.references()
    }

    public static func format(_ r: Reference) -> String {
        let names = r.fields.keys.sorted {
            (rank[$0] ?? fieldOrder.count, $0) < (rank[$1] ?? fieldOrder.count, $1)
        }
        let width = names.map(\.count).max() ?? 0
        let lines = names.map { name in
            let padding = String(repeating: " ", count: width - name.count)
            let value = r.fields[name] ?? ""
            // A value changed since it was read may no longer be a month.
            let bare = r.bareMonths.contains(name) && isMonth(value)
            return "  \(name)\(padding) = \(bare ? value : "{\(value)}"),"
        }
        return (["@\(r.type){\(r.key),"] + lines + ["}"]).joined(separator: "\n") + "\n"
    }
}
