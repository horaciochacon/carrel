import Library
import Sources

/// The details in the form, from what was found and what the user typed. What the user typed is never
/// written over.
struct PaperDetails: Equatable {
    var typed = TypedDetails()
    /// What an answer put in the fields, to tell it from what the user typed.
    private var filled = TypedDetails()
    private(set) var found: Reference?
    /// Where it was found.
    private(set) var source: String?
    /// Fields that came with another paper, and that the user has changed since.
    private var older: Set<Field> = []

    enum Field: CaseIterable {
        case title, authors, year

        var name: String {
            switch self {
            case .title: "title"
            case .authors: "authors"
            case .year: "year"
            }
        }
        var path: WritableKeyPath<TypedDetails, String> {
            switch self {
            case .title: \.title
            case .authors: \.authors
            case .year: \.year
            }
        }
    }

    /// What the user typed themselves, and did not take from an answer.
    var written: [String] {
        Field.allCases.map { (typed[keyPath: $0.path], filled[keyPath: $0.path]) }
            .filter { $0 != $1 && !$0.allSatisfy(\.isWhitespace) }.map(\.0)
    }

    var hasTitle: Bool { !typed.title.allSatisfy(\.isWhitespace) }
    /// How the names were read, beside which the user sees what they typed.
    var names: String { typed.readNames(from: filled).joined(separator: "; ") }

    mutating func write(_ text: String, in field: Field) {
        typed[keyPath: field.path] = text
        // The user has seen to it.
        older.remove(field)
    }

    /// Takes back what an answer filled in, and leaves what the user typed.
    mutating func clear() {
        for field in Field.allCases {
            let (now, was) = (typed[keyPath: field.path], filled[keyPath: field.path])
            if now == was {
                typed[keyPath: field.path] = ""
            } else if !was.isEmpty, !now.allSatisfy(\.isWhitespace) {
                older.insert(field)
            }
        }
        filled = TypedDetails()
        (found, source) = (nil, nil)
    }

    /// - Returns: what the user has to look at again, in words.
    mutating func fill(_ reference: Reference, from source: String) -> String? {
        let new = TypedDetails(reference)
        for field in Field.allCases where typed[keyPath: field.path].allSatisfy(\.isWhitespace) {
            typed[keyPath: field.path] = new[keyPath: field.path]
            older.remove(field)
        }
        filled = new
        found = reference
        self.source = source
        return stale(beside: new).map { "\($0) This DOI belongs to “\(new.title)”." }
    }

    /// - Parameter new: what was found about the paper that is in the form now, if anything was.
    /// - Returns: what the user edited for another paper, in words.
    func stale(beside new: TypedDetails = TypedDetails()) -> String? {
        let left = Field.allCases.filter { older.contains($0) && typed[keyPath: $0.path] != new[keyPath: $0.path] }
        guard !left.isEmpty else { return nil }
        let names = left.map(\.name).inWords
        let isOne = left.count == 1 && left != [.authors]
        return "The \(names) \(isOne ? "is" : "are") still as you edited \(isOne ? "it" : "them") for another paper."
    }

    func reference(doi: String?, used: Set<String>) -> Reference {
        found.map { typed.changing($0, from: filled, used: used) } ?? typed.reference(doi: doi, used: used)
    }
}
