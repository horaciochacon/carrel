/// A value in the settings file.
public enum TOMLValue: Equatable, Sendable {
    case text(String), whole(Int), number(Double), flag(Bool), texts([String])
}

/// Something wrong with one line of the settings file. The number is what the user needs to go there.
public struct SettingsProblem: CustomStringConvertible, Sendable {
    public let line: Int
    let why: String
    public var description: String { "Settings, line \(line): \(why)" }
}

/// Reads the part of TOML that settings need: tables, comments, and a text, number, true and false or
/// a list of texts on one line. A line with something else is a problem, and those around it still count.
enum TOML {
    struct Entry: Equatable {
        /// `[keys.reader]` and `"J" = …` make `keys`, `reader`, `J`.
        var path: [String]
        var value: TOMLValue
        var line: Int
    }

    private struct Wrong: Error {
        let why: String
        init(_ why: String) { self.why = why }
    }

    static func read(_ text: String) -> (entries: [Entry], problems: [SettingsProblem]) {
        var entries: [Entry] = [], problems: [SettingsProblem] = []
        // nil below a table whose name cannot be read, as nobody knows where those lines belong.
        var table: [String]? = []
        // Some editors begin a file with a mark that nobody sees.
        let lines = text.trimmingPrefix("\u{FEFF}").split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (place, line) in lines.enumerated() {
            var rest = line[...]
            skipSpace(&rest)
            guard let first = rest.first, first != "#" else { continue }
            do throws(Wrong) {
                if first == "[" {
                    table = nil
                    table = try header(&rest)
                } else {
                    let name = try path(&rest)
                    guard take("=", from: &rest) else { throw Wrong("write a name, = and a value, as in \(example).") }
                    let value = try value(&rest)
                    try end(rest)
                    if let table { entries.append(Entry(path: table + name, value: value, line: place + 1)) }
                }
            } catch {
                problems.append(SettingsProblem(line: place + 1, why: error.why))
            }
        }
        return (entries, problems)
    }

    /// As it can stand on either side of the `=`.
    static func quoted(_ text: String) -> String {
        text.contains(where: { $0 == "\\" || $0 == "\"" }) && !text.contains("'")
            ? "'\(text)'" : "\"\(text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\""))\""
    }

    private static let example = "width = \"full\""

    private static func skipSpace(_ rest: inout Substring) { rest = rest.drop { $0 == " " || $0 == "\t" } }

    private static func take(_ character: Character, from rest: inout Substring) -> Bool {
        skipSpace(&rest)
        guard rest.first == character else { return false }
        rest.removeFirst()
        skipSpace(&rest)
        return true
    }

    private static func end(_ rest: Substring) throws(Wrong) {
        var rest = rest
        skipSpace(&rest)
        guard rest.isEmpty || rest.first == "#" else { throw Wrong("\(rest) is left over after the end. A comment begins with #.") }
    }

    private static func header(_ rest: inout Substring) throws(Wrong) -> [String] {
        rest.removeFirst()
        guard rest.first != "[" else { throw Wrong("[[ ]] has no meaning here. Use [ ].") }
        let name = try path(&rest)
        guard take("]", from: &rest) else { throw Wrong("the ] is missing.") }
        try end(rest)
        return name
    }

    private static func path(_ rest: inout Substring) throws(Wrong) -> [String] {
        var path: [String] = []
        repeat {
            skipSpace(&rest)
            if let mark = rest.first, mark == "\"" || mark == "'" {
                path.append(try string(&rest))
            } else {
                let name = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
                guard !name.isEmpty else {
                    throw Wrong("a name is missing, or has to be in quotes, as in \"<C-d>\" = \"half-page-down\".")
                }
                path.append(String(name))
                rest = rest[name.endIndex...]
            }
        } while take(".", from: &rest)
        return path
    }

    private static func value(_ rest: inout Substring) throws(Wrong) -> TOMLValue {
        guard let first = rest.first, first != "#" else { throw Wrong("there is nothing after the =.") }
        if first == "\"" || first == "'" { return .text(try string(&rest)) }
        if first == "[" { return .texts(try texts(&rest)) }
        guard first != "{" else { throw Wrong("{ } has no meaning here. Give one value.") }
        let word = rest.prefix { !$0.isWhitespace && $0 != "#" }
        rest = rest[word.endIndex...]
        if word == "true" { return .flag(true) }
        if word == "false" { return .flag(false) }
        // 1_000 is a number, and 1__000, _1 and 1_ are not.
        let digits = word.split(separator: "_", omittingEmptySubsequences: false)
        if digits.allSatisfy({ $0.first?.isNumber == true || $0 == digits[0] && !$0.isEmpty }) {
            let plain = digits.joined()
            if let whole = Int(plain) { return .whole(whole) }
            if let number = Double(plain), number.isFinite, plain.last?.isNumber == true { return .number(number) }
        }
        throw Wrong("\(word) is not a number, true or false. A text has to be in quotes, as in \(example).")
    }

    private static func texts(_ rest: inout Substring) throws(Wrong) -> [String] {
        rest.removeFirst()
        var texts: [String] = []
        while true {
            if take("]", from: &rest) { return texts }
            guard let mark = rest.first, mark != "#" else { throw Wrong("the ] is missing. A list stands on one line.") }
            guard mark == "\"" || mark == "'" else { throw Wrong("lists hold texts in quotes, as in [\"one\", \"two\"].") }
            texts.append(try string(&rest))
            if take("]", from: &rest) { return texts }
            guard take(",", from: &rest) else { throw Wrong("lists need a comma between two texts, and a ] at the end of the line.") }
        }
    }

    private static func string(_ rest: inout Substring) throws(Wrong) -> String {
        let mark = rest.removeFirst()
        if rest.hasPrefix(String([mark, mark])) { throw Wrong("a text has to be on one line, in one pair of quotes.") }
        var text = ""
        while let next = rest.popFirst() {
            if next == mark { return text }
            // Between single quotes everything stands for itself.
            guard next == "\\", mark == "\"" else {
                text.append(next)
                continue
            }
            switch rest.popFirst() {
            case "\"": text.append("\"")
            case "\\": text.append("\\")
            case "t": text.append("\t")
            case "n": text.append("\n")
            case "r": text.append("\r")
            case "b": text.append("\u{8}")
            case "f": text.append("\u{C}")
            case "e": text.append("\u{1B}")
            case "u": text.append(try letter(&rest, digits: 4))
            case "U": text.append(try letter(&rest, digits: 8))
            default: throw Wrong("after \\ comes another \\ to mean one, or use single quotes, as in '\\'.")
            }
        }
        throw Wrong("the closing \(mark) is missing.")
    }

    private static func letter(_ rest: inout Substring, digits: Int) throws(Wrong) -> Character {
        let code = rest.prefix(digits)
        guard code.count == digits, code.allSatisfy(\.isHexDigit), let number = UInt32(code, radix: 16), let letter = Unicode.Scalar(number)
        else { throw Wrong("\\\(digits == 4 ? "u" : "U") needs the \(digits) digits of a letter's code.") }
        rest = rest[code.endIndex...]
        return Character(letter)
    }
}
