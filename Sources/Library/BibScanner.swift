import Foundation

/// A walk over the bytes of a BibLaTeX file. Every delimiter is ASCII, and bytes, unlike
/// Characters, do not merge a Windows line ending into one.
struct BibScanner {
    /// A value as it will be kept, with whether it is a month macro to be written bare.
    private struct Value {
        var text: String
        var isBareMonth = false
    }

    private let bytes: [UInt8]
    private var position = 0
    /// `@string` definitions so far, by lower-case name.
    private var strings: [String: Value] = [:]
    /// Where the key of each entry found stands, in bytes.
    private(set) var keyRanges: [Range<Int>] = []

    private static let space: Set<UInt8> = Set(" \t\n\r\u{0B}\u{0C}".utf8)
    private static let closers: [UInt8: UInt8] = [.openBrace: .closeBrace, .openParen: .closeParen]
    /// What ends a field name or an unquoted value.
    private static let nameEnds = space.union("=,{}()\"#".utf8)
    /// A key may hold `#`.
    private static let keyEnds = space.union("=,{}()\"".utf8)

    init(_ text: String) {
        bytes = Array(text.utf8)
    }

    mutating func references() throws(BibError) -> [Reference] {
        var found: [Reference] = []
        // Anything between entries is a comment, as BibTeX has it.
        while position < bytes.count {
            switch bytes[position] {
            case .percent:
                skipLine()
            case .at:
                if let reference = try block() { found.append(reference) }
            default:
                position += 1
            }
        }
        return found
    }

    /// Reads what follows an `@`; nil for a comment, string or preamble.
    private mutating func block() throws(BibError) -> Reference? {
        let at = position
        position += 1
        skipBlank()
        let typeStart = position
        while let byte = peek, byte.isASCIILetter { position += 1 }
        let type = string(typeStart..<position).lowercased()
        if type.isEmpty { throw error("'@' is not followed by an entry type", at: at) }
        skipBlank()
        guard let opener = peek, let closer = Self.closers[opener] else {
            if type == "comment" {
                skipLine()
                return nil
            }
            throw error("@\(type) is not followed by '{'", at: at)
        }
        if type == "comment" || type == "preamble" {
            try skipBlock(opener, closer)
            return nil
        }
        if type == "string" {
            try define(closer: closer, at: at)
            return nil
        }
        position += 1
        skipSpaceAndComments()
        let keyStart = position
        let key = word(until: Self.keyEnds)
        let keyRange = keyStart..<position
        if key.isEmpty { throw error("entry has no key", at: at) }
        do {
            var reference = Reference(type: type, key: key, fields: [:])
            for (name, value) in try fields(of: key, closer: closer, at: at) {
                reference.fields[name] = value.text
                if value.isBareMonth { reference.bareMonths.insert(name) }
            }
            keyRanges.append(keyRange)
            return reference
        } catch let failure {
            throw pointingAtEntry(failure, key: key, at: at)
        }
    }

    /// Reads the `name = value` of an `@string`, from its opening brace.
    private mutating func define(closer: UInt8, at: Int) throws(BibError) {
        position += 1
        skipSpaceAndComments()
        let name = word(until: Self.nameEnds).lowercased()
        skipSpaceAndComments()
        if name.isEmpty || peek != .equals { throw error("@string needs a name and '='", at: at) }
        position += 1
        strings[name] = try value()
        skipSpaceAndComments()
        if peek != closer { throw error("@string '\(name)' never closes", at: at) }
        position += 1
    }

    /// A missing brace makes the scan fail far from its cause, so name the entry that ran on.
    private func pointingAtEntry(_ failure: BibError, key: String, at: Int) -> BibError {
        let ranOn = nextEntry(after: at).map { failure.line >= line(at: $0) } ?? false
        guard ranOn || failure.message.contains("never closes") || failure.message.contains("end of file") else {
            return failure
        }
        return error(
            "entry '\(key)' does not close where expected (the scan failed at line \(failure.line)); "
                + "a closing brace is probably missing in this entry",
            at: at)
    }

    private mutating func fields(of key: String, closer: UInt8, at: Int) throws(BibError) -> [String: Value] {
        var fields: [String: Value] = [:]
        while true {
            skipSpaceAndComments()
            guard let separator = peek else { throw error("entry '\(key)' never closes", at: at) }
            if separator == closer { break }
            if separator != .comma {
                let start = position
                let next = word(until: Self.nameEnds)
                throw error(
                    "entry '\(key)': a comma is missing before \(next.isEmpty ? character(start) : next)", at: start)
            }
            position += 1
            skipSpaceAndComments()
            guard let first = peek else { throw error("entry '\(key)' never closes", at: at) }
            if first == closer { break }
            let nameStart = position
            let name = word(until: Self.nameEnds).lowercased()
            if name.isEmpty {
                throw error("entry '\(key)': unexpected '\(character(position))' where a field name was expected")
            }
            // Keeping either value would delete the other when the entry is written back.
            if fields[name] != nil { throw error("entry '\(key)': field '\(name)' appears twice", at: nameStart) }
            skipSpaceAndComments()
            if peek != .equals { throw error("entry '\(key)': field '\(name)' has no '='") }
            position += 1
            fields[name] = try value()
        }
        position += 1
        return fields
    }

    /// One value, with any `#` concatenation joined and `@string` names expanded.
    private mutating func value() throws(BibError) -> Value {
        var parts: [Value] = []
        var month: (word: String, at: Int)?
        while true {
            skipSpaceAndComments()
            guard let first = peek else { throw error("value expected, found end of file") }
            switch first {
            case .openBrace:
                parts.append(Value(text: try braced()))
            case .quote:
                parts.append(Value(text: try quoted()))
            default:
                let start = position
                let bare = word(until: Self.nameEnds)
                if bare.isEmpty {
                    throw error("unexpected '\(character(position))' where a value was expected")
                }
                let part = try meaning(of: bare, at: start)
                if part.isBareMonth { month = (part.text, start) }
                parts.append(part)
            }
            skipSpaceAndComments()
            if peek != .hash { break }
            position += 1
        }
        if parts.count == 1 { return parts[0] }
        // Joined to text, a month macro would turn into its three letters.
        if let month { throw error("month '\(month.word)' cannot be joined with '#'", at: month.at) }
        return Value(text: parts.map(\.text).joined())
    }

    /// What an unquoted word stands for. An unknown one is an error: braced on the way out,
    /// it would no longer be a reference to anything.
    private func meaning(of word: String, at start: Int) throws(BibError) -> Value {
        if let defined = strings[word.lowercased()] { return defined }
        if word.utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }) { return Value(text: word) }
        if BibTeX.isMonth(word) { return Value(text: word, isBareMonth: true) }
        throw error("undefined string '\(word)'", at: start)
    }

    private mutating func braced() throws(BibError) -> String {
        let start = position
        try skipBlock(.openBrace, .closeBrace, failure: "unbalanced braces: value never closes")
        return string(start + 1..<position - 1)
    }

    private mutating func quoted() throws(BibError) -> String {
        let start = position
        var depth = 0
        var i = position + 1
        while i < bytes.count {
            switch bytes[i] {
            case .backslash:
                i += 1
            case .openBrace:
                depth += 1
            case .closeBrace:
                depth -= 1
                // Written back between braces, such a value could not be read again.
                if depth < 0 { throw error("unbalanced braces in a quoted value", at: i) }
            case .quote where depth == 0:
                position = i + 1
                return string(start + 1..<i)
            default:
                break
            }
            i += 1
        }
        throw error("unterminated quoted value", at: start)
    }

    private mutating func skipBlock(
        _ opener: UInt8, _ closer: UInt8, failure: String = "unbalanced braces: block never closes"
    ) throws(BibError) {
        let start = position
        var depth = 0
        var i = position
        while i < bytes.count {
            switch bytes[i] {
            case .backslash:
                i += 1
            case opener:
                depth += 1
            case closer:
                depth -= 1
                if depth == 0 {
                    position = i + 1
                    return
                }
            default:
                break
            }
            i += 1
        }
        throw error(failure, at: start)
    }

    private var peek: UInt8? { position < bytes.count ? bytes[position] : nil }

    /// How many bytes of space start here; 0 if none. Registry text and pasted entries hold
    /// non-breaking spaces (U+00A0, two bytes) where an ordinary one was meant.
    private func spaceLength() -> Int {
        guard let byte = peek else { return 0 }
        if Self.space.contains(byte) { return 1 }
        return bytes[position...].starts(with: [0xC2, 0xA0]) ? 2 : 0
    }

    private mutating func skipBlank() {
        while case let length = spaceLength(), length > 0 { position += length }
    }

    private mutating func skipLine() {
        while let byte = peek, byte != .newline { position += 1 }
    }

    private mutating func skipSpaceAndComments() {
        skipBlank()
        while peek == .percent {
            skipLine()
            skipBlank()
        }
    }

    private mutating func word(until ends: Set<UInt8>) -> String {
        let start = position
        while let byte = peek, !ends.contains(byte), spaceLength() == 0 { position += 1 }
        return string(start..<position)
    }

    private func string(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }

    /// The whole character that starts at `index`, for messages.
    private func character(_ index: Int) -> String {
        String(string(index..<min(index + 4, bytes.count)).prefix(1))
    }

    /// The next `@` that begins a line.
    private func nextEntry(after start: Int) -> Int? {
        var lineStart = false
        for i in (start + 1)..<bytes.count {
            if bytes[i] == .newline {
                lineStart = true
            } else if lineStart && bytes[i] == .at {
                return i
            } else if bytes[i] != .space && bytes[i] != .tab {
                lineStart = false
            }
        }
        return nil
    }

    private func line(at index: Int) -> Int {
        1 + bytes[..<index].count { $0 == .newline }
    }

    private func error(_ message: String, at index: Int? = nil) -> BibError {
        BibError(line: line(at: index ?? position), message: message)
    }
}

extension UInt8 {
    fileprivate static let tab = UInt8(ascii: "\t")
    fileprivate static let newline = UInt8(ascii: "\n")
    fileprivate static let space = UInt8(ascii: " ")
    fileprivate static let quote = UInt8(ascii: "\"")
    fileprivate static let hash = UInt8(ascii: "#")
    fileprivate static let percent = UInt8(ascii: "%")
    fileprivate static let openParen = UInt8(ascii: "(")
    fileprivate static let closeParen = UInt8(ascii: ")")
    fileprivate static let comma = UInt8(ascii: ",")
    fileprivate static let equals = UInt8(ascii: "=")
    fileprivate static let at = UInt8(ascii: "@")
    fileprivate static let backslash = UInt8(ascii: "\\")
    fileprivate static let openBrace = UInt8(ascii: "{")
    fileprivate static let closeBrace = UInt8(ascii: "}")

    fileprivate var isASCIILetter: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self | 0x20)
    }
}
