import Foundation

/// Reads a list of authors as people type or paste it. Some ways can mean two things ("García Márquez,
/// Gabriel José" and "Chi Xu, Tim Kohler"), so whoever uses this shows what came of it.
struct TypedNames {
    private(set) var names: [Name] = []
    private(set) var hasOthers = false

    /// - Parameter isListed: the names are known to stand as "Family, Given", with semicolons between them.
    init(_ text: String, isListed: Bool = false) {
        var text = text
        let isListed = isListed || Self.split(text, at: Self.isBetweenNames).count > 1 || text.last(where: { !$0.isWhitespace }) == ";"
        if let end = text.firstMatch(of: /(^|[,;\s]\s*)((and|&)\s+)?(et\s+al\.?|others)[\s;]*$/.ignoresCase()) {
            hasOthers = true
            text.removeSubrange(end.range)
        }
        if isListed {
            names = Self.split(text, at: Self.isBetweenNames).map(Self.one)
        } else {
            let pieces = Self.splitAtAnd(text).map { Self.split($0) { $0 == "," } }
            // With "Xu, Chi" in the list, the others with a comma are written in that way too.
            let isFamilyFirst = pieces.contains {
                $0.count == 2 && $0.contains { !Self.isWhole($0) && !$0.contains(where: \.isWhitespace) }
            }
            names = pieces.flatMap { Self.people($0, isFamilyFirst: isFamilyFirst) }
        }
        hasOthers = hasOthers && !names.isEmpty
    }

    // MARK: Taking the list apart

    private static func isBetweenNames(_ character: Character) -> Bool { character == ";" || character.isNewline }

    /// Outside braces, without empty pieces. Braces that do not match are letters like others.
    private static func split(_ text: String, at separates: (Character) -> Bool) -> [String] {
        var pieces = [""]
        var depth = 0
        let isBalanced = isBalanced(text)
        for character in text {
            if isBalanced { depth += character == "{" ? 1 : character == "}" ? -1 : 0 }
            if depth == 0, separates(character) { pieces.append("") } else { pieces[pieces.count - 1].append(character) }
        }
        return pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func splitAtAnd(_ text: String) -> [String] {
        var pieces: [[String]] = [[]]
        for word in split(text, at: \.isWhitespace) {
            if ["and", "&"].contains(word.lowercased()) { pieces.append([]) } else { pieces[pieces.count - 1].append(word) }
        }
        return pieces.filter { !$0.isEmpty }.map { $0.joined(separator: " ") }
    }

    private static func isBalanced(_ text: String) -> Bool {
        var depth = 0
        for character in text {
            depth += character == "{" ? 1 : character == "}" ? -1 : 0
            if depth < 0 { return false }
        }
        return depth == 0
    }

    /// In braces from its first letter to its last.
    private static func isWhole(_ text: String) -> Bool {
        text.count > 2 && text.hasPrefix("{") && text.hasSuffix("}") && isBalanced(String(text.dropFirst().dropLast()))
    }

    // MARK: Between commas

    private static func people(_ parts: [String], isFamilyFirst: Bool) -> [Name] {
        guard parts.count > 1 else { return parts.map(one) }
        if parts.contains(where: isWhole) { return parts.map(one) }
        // "Xu, C., Kohler, T. A."
        let pairs = stride(from: 0, to: parts.count - 1, by: 2).map { (parts[$0], parts[$0 + 1]) }
        if parts.count.isMultiple(of: 2), pairs.allSatisfy({ !areInitials($0.0) && areInitials($0.1) }) {
            return pairs.map { .person(.init(family: $0.0, given: spelt($0.1))) }
        }
        let hasTwoWords = parts.allSatisfy { $0.contains(where: \.isWhitespace) }
        if parts.count == 2 {
            // A given name does not begin with a small letter, as "van der Berg" does.
            let isList = hasTwoWords && !isFamilyFirst && parts[0].first?.isLowercase == false
            return isList || parts.allSatisfy(endsInInitials) ? parts.map(one) : [familyFirst(parts)]
        }
        return parts.count == 3 && parts.contains(where: isSuffix) ? [familyFirst(parts)] : parts.map(one)
    }

    private static func one(_ text: String) -> Name {
        if isWhole(text) { return .organisation(String(text.dropFirst().dropLast())) }
        let parts = split(text) { $0 == "," }
        return parts.count > 1 ? familyFirst(parts) : givenFirst(parts.first ?? text)
    }

    // MARK: One person

    /// "King, Martin", "King, Jr., Martin" or "King, Martin, Jr."
    private static func familyFirst(_ parts: [String]) -> Name {
        var parts = parts
        var suffix = parts.dropFirst().firstIndex(where: isSuffix).map { parts.remove(at: $0) } ?? ""
        var family = parts.removeFirst().split(whereSeparator: \.isWhitespace).map(String.init)
        if suffix.isEmpty, family.count > 1, let last = family.last, isSuffix(last) { suffix = family.removeLast() }
        return .person(.init(family: family.joined(separator: " "), given: spelt(parts.joined(separator: " ")), suffix: suffix))
    }

    /// "Martin King Jr.", "Ana van der Berg" or "Xu C".
    private static func givenFirst(_ text: String) -> Name {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var suffix = ""
        if words.count > 2, let last = words.last, isSuffix(last) { suffix = words.removeLast() }
        let name = words.prefix { !isInitial($0) }
        if !name.isEmpty, name.count < words.count, words[name.count...].allSatisfy(isInitial) {
            return .person(
                .init(family: name.joined(separator: " "), given: spelt(words[name.count...].joined(separator: " ")), suffix: suffix))
        }
        // A small word such as "van" begins the family name.
        let from = words.dropLast().firstIndex { $0.first?.isLowercase == true } ?? max(words.count - 1, 0)
        return .person(.init(family: words[from...].joined(separator: " "), given: words[..<from].joined(separator: " "), suffix: suffix))
    }

    private static func isSuffix(_ word: String) -> Bool { word.wholeMatch(of: /([Jj][Rr]|[Ss][Rr])\.?|I{2,3}|IV/) != nil }

    /// "C", "TA", "J-P", "T.A." or "C.".
    private static func isInitial(_ word: String) -> Bool { word.wholeMatch(of: /\p{Lu}(-?\p{Lu}){0,2}|(-?\p{Lu}\.)+/) != nil }
    private static func areInitials(_ text: String) -> Bool {
        text.split(whereSeparator: \.isWhitespace).allSatisfy { isInitial(String($0)) }
    }
    private static func endsInInitials(_ text: String) -> Bool {
        let words = text.split(whereSeparator: \.isWhitespace)
        return words.count > 1 && !isInitial(String(words[0])) && words.last.map { isInitial(String($0)) } == true
    }

    /// Initials get their points, and names stay as they are.
    private static func spelt(_ given: String) -> String {
        given.split(whereSeparator: \.isWhitespace).map { word in
            guard isInitial(String(word)), !word.contains(".") else { return String(word) }
            return word.map { $0 == "-" ? "-" : "\($0). " }.joined().replacing(". -", with: ".-").trimmingCharacters(in: .whitespaces)
        }.joined(separator: " ")
    }
}

extension Name {
    /// The part that a citation shows.
    var main: String {
        switch self {
        case .person(let person): [person.particle, person.family].filter { !$0.isEmpty }.joined(separator: " ")
        case .organisation(let name): name
        }
    }
}
