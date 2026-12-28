/// The part of YAML that note properties use: plain and quoted text, and lists of them.
enum YAMLValue: Equatable {
    case empty
    case text(String)
    case list([String])
    /// Sound as far as can be told, but not something the app reads, such as a nested map.
    case other
    case broken

    // MARK: Writing

    static func quoted(_ text: String) -> String {
        var quoted = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\n": quoted += "\\n"
            case "\r": quoted += "\\r"
            case "\t": quoted += "\\t"
            case _ where needsEscape(scalar):
                let hex = String(scalar.value, radix: 16)
                quoted += "\\u" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex
            default: quoted.unicodeScalars.append(scalar)
            }
        }
        return quoted + "\""
    }

    /// Bare when no YAML reader could take it for anything but this text.
    static func plainOrQuoted(_ text: String) -> String {
        let words: Set = ["true", "false", "yes", "no", "on", "off", "null", "y", "n"]
        let scalars = Array(text.unicodeScalars)
        guard let first = scalars.first, first.properties.isAlphabetic, let last = scalars.last, last != " ", last != ":",
            !words.contains(text.lowercased()), !scalars.contains(where: { needsEscape($0) || $0 == "\t" }),
            !text.holds(": "), !text.holds(" #")
        else { return quoted(text) }
        return text
    }

    private static func needsEscape(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control || ["\u{2028}", "\u{2029}", "\u{FEFF}"].contains(scalar)
    }

    // MARK: Reading

    /// Reads what follows `key:`, or `- ` in a list.
    /// - Parameter text: the value's lines joined by spaces.
    /// - Returns: the value, and the comment after it with the space before it.
    static func read(_ text: Substring) -> (value: YAMLValue, comment: Substring) {
        var reader = Reader(rest: text.unicodeScalars)
        reader.skipSpace()
        let value: YAMLValue
        switch reader.rest.first {
        case nil, "#": value = .empty
        case "\"", "'": value = reader.quoted().map(YAMLValue.text) ?? .broken
        case "[": value = reader.flowList()
        case "{", "&", "*", "!", "|", ">": return (.other, "")
        default: value = reader.plain()
        }
        // An empty value leaves the comment and its space unread.
        if value == .empty { return (value, reader.rest.isEmpty ? "" : text) }
        let comment = Substring(reader.rest)
        reader.skipSpace()
        let sound = reader.rest.isEmpty || (reader.rest.first == "#" && comment.utf8.first?.isSpaceOrTab == true)
        return sound ? (value, reader.rest.isEmpty ? "" : comment) : (.broken, "")
    }

    private struct Reader {
        var rest: Substring.UnicodeScalarView

        mutating func skipSpace() { rest = rest.drop { $0 == " " || $0 == "\t" } }

        /// Up to a comment, or the end. The spaces before a comment stay with it.
        mutating func plain() -> YAMLValue {
            var end = rest.startIndex
            var position = rest.startIndex
            var previous: Unicode.Scalar = "-"
            while position < rest.endIndex {
                let scalar = rest[position]
                let next = rest.index(after: position)
                if scalar == "#", previous == " " || previous == "\t" { break }
                if scalar == ":", next == rest.endIndex || rest[next] == " " || rest[next] == "\t" { return .broken }
                if scalar != " " && scalar != "\t" { end = next }
                previous = scalar
                position = next
            }
            let text = String(rest[..<end])
            rest = rest[end...]
            if let first = text.unicodeScalars.first, "@`%,]}".unicodeScalars.contains(first) { return .broken }
            if ["-", "?"].contains(text) || text.utf8.starts(with: "- ".utf8) || text.utf8.starts(with: "? ".utf8) {
                return .broken
            }
            return ["~", "null", "Null", "NULL"].contains(text) ? .empty : .text(text)
        }

        mutating func quoted() -> String? {
            guard let mark = rest.popFirst() else { return nil }
            var text = String.UnicodeScalarView()
            while let scalar = rest.popFirst() {
                if scalar == mark {
                    // Two single quotes stand for one.
                    guard mark == "'", rest.first == "'" else { return String(text) }
                    rest.removeFirst()
                    text.append("'")
                } else if scalar == "\\", mark == "\"" {
                    guard let escaped = escape() else { return nil }
                    text.append(escaped)
                } else {
                    text.append(scalar)
                }
            }
            return nil
        }

        private mutating func escape() -> Unicode.Scalar? {
            guard let letter = rest.popFirst() else { return nil }
            let digits: [Unicode.Scalar: Int] = ["x": 2, "u": 4, "U": 8]
            if let count = digits[letter] {
                let hex = rest.prefix(count)
                guard hex.count == count, let value = UInt32(String(hex), radix: 16) else { return nil }
                rest = rest.dropFirst(count)
                return Unicode.Scalar(value)
            }
            let named: [Unicode.Scalar: Unicode.Scalar] = [
                "0": "\0", "a": "\u{7}", "b": "\u{8}", "t": "\t", "\t": "\t", "n": "\n", "v": "\u{B}", "f": "\u{C}",
                "r": "\r", "e": "\u{1B}", " ": " ", "\"": "\"", "/": "/", "\\": "\\", "N": "\u{85}", "_": "\u{A0}",
                "L": "\u{2028}", "P": "\u{2029}",
            ]
            return named[letter]
        }

        /// `[one, "two"]`.
        mutating func flowList() -> YAMLValue {
            rest.removeFirst()
            var items: [String] = []
            var isReadable = true
            while true {
                skipSpace()
                switch rest.first {
                case nil: return .broken
                case "]":
                    rest.removeFirst()
                    return isReadable ? .list(items) : .other
                case ",": rest.removeFirst()
                case "\"", "'":
                    guard let item = quoted() else { return .broken }
                    items.append(item)
                case "[":
                    let inner = flowList()
                    if inner == .broken { return .broken }
                    isReadable = false
                default:
                    var item = rest.prefix { $0 != "," && $0 != "]" }
                    rest = rest[item.endIndex...]
                    while item.last == " " || item.last == "\t" { item.removeLast() }
                    // A map, an anchor or a comment inside the list is the user's own affair.
                    let text = String(item)
                    if "{}&*!#@`%|>".unicodeScalars.contains(where: { $0 == item.first }) || text.holds(": ")
                        || text.holds(" #")
                    {
                        isReadable = false
                    }
                    items.append(text)
                }
            }
        }
    }
}
