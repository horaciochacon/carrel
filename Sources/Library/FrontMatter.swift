/// The YAML at the top of a note, edited line by line so that the user's own fields, comments
/// and style stay as they are.
struct FrontMatter {
    private(set) var lines: [NoteLine]
    /// Why the YAML cannot be edited safely.
    private(set) var problem: String?
    private var fields: [Field] = []
    /// The lines between the two `---`; nil when there is no YAML.
    private var inside: Range<Int>?

    private struct Field {
        let key: String
        let lines: Range<Int>
        let value: YAMLValue
        /// The comment on the key's own line, with the space before it.
        let comment: Substring
        /// For a list with one item to a line, where the items are.
        let items: [Int]
    }

    /// The app's own fields, in the order they are written.
    static let own = ["citekey", "title", "authors", "year", "doi", "groups"]

    init(_ lines: [NoteLine]) {
        self.lines = lines
        guard let first = lines.firstIndex(where: { !$0.isBlank && $0.content != "\u{FEFF}" }),
            Self.isFence(lines[first], atStart: first == 0)
        else { return }
        guard first == 0 else {
            problem = "The YAML must start on the note's first line."
            return
        }
        guard let end = Self.closing(lines) else {
            problem = "The YAML at the top has no closing --- line."
            return
        }
        inside = 1..<end
        read(1..<end)
    }

    /// The first line after the YAML; 0 when there is none, or none that ends.
    static func bodyStart(_ lines: [NoteLine]) -> Int {
        guard let first = lines.first, isFence(first, atStart: true), let end = closing(lines) else { return 0 }
        return end + 1
    }

    /// The `---` that ends the YAML. A highlight's block never sits in YAML, so a `---` below one
    /// is a rule in a thought, and the YAML above it was left open.
    private static func closing(_ lines: [NoteLine]) -> Int? {
        guard let end = lines.indices.dropFirst().first(where: { isFence(lines[$0]) }) else { return nil }
        return BlockQuote.all(in: lines[1..<end].map { MarkedLine($0.content) }).isEmpty ? end : nil
    }

    static func make(for r: Reference, groups: [String], ending: Substring) -> [NoteLine] {
        let fence = NoteLine(content: "---", ending: ending)
        var yaml = FrontMatter([fence, fence])
        yaml.set(from: r, groups: groups, ending: ending)
        if groups.isEmpty { yaml.write("groups", as: ["groups: []"], ending: ending) }
        return yaml.lines
    }

    /// Without the `@` it is written with.
    var citekey: String? {
        guard case .text(let key) = fields.first(where: { $0.key == "citekey" })?.value else { return nil }
        return key.hasPrefix("@") ? String(key.dropFirst()) : key
    }

    var groups: [String] {
        switch fields.first(where: { $0.key == "groups" })?.value {
        case .list(let groups): groups
        case .text(let group): [group]
        default: []
        }
    }

    /// The user's own fields that have a text or a list of texts.
    var properties: [String: NoteProperty] {
        var properties: [String: NoteProperty] = [:]
        for field in fields where !Self.own.contains(field.key) {
            switch field.value {
            case .text(let text): properties[field.key] = .text(text)
            case .list(let texts) where !texts.isEmpty: properties[field.key] = .list(texts)
            default: break
            }
        }
        return properties
    }

    /// Whether a field can take tags without losing what is in it.
    func holdsOnlyTexts(_ key: String) -> Bool {
        let value = fields.first { $0.key == key }?.value
        return value != .other && value != .broken
    }

    mutating func set(_ property: NoteProperty, for key: String, ending: Substring) {
        guard problem == nil, inside != nil, holdsOnlyTexts(key) else { return }
        switch property {
        case .text(let text):
            let field = fields.first { $0.key == key }
            if let field, case .list(let old) = field.value, !field.items.isEmpty {
                // It stays a list, for the comments between its lines.
                let new = text.isEmpty ? [] : [text]
                if new != old { set(new, for: key, ending: ending) }
            } else if text.isEmpty, let field, field.value != .empty, !field.comment.isEmpty {
                write(key, as: ["\(key):\(field.comment)"], ending: ending)
            } else {
                set(key, to: text, written: YAMLValue.plainOrQuoted, ending: ending)
            }
        case .list(let texts): if texts != properties[key]?.values ?? [] { set(texts, for: key, ending: ending) }
        }
    }

    mutating func set(from r: Reference, groups: [String], ending: Substring) {
        guard problem == nil else { return }
        guard inside != nil else {
            let hasMark = lines.first?.content.unicodeScalars.first == "\u{FEFF}"
            // The byte order mark is only allowed at the very start of a file.
            if hasMark { lines[0].content.unicodeScalars.removeFirst() }
            var yaml = Self.make(for: r, groups: groups, ending: ending)
            if hasMark { yaml[0].content = "\u{FEFF}---" }
            if lines.first?.isBlank == false { yaml.append(NoteLine(content: "", ending: ending)) }
            self = FrontMatter(yaml + lines)
            return
        }
        let names = r.names
        let authors = (names.full + (names.hasOthers ? ["et al."] : [])).joined(separator: ", ")
        set("citekey", to: "@" + r.key, written: YAMLValue.quoted, ending: ending)
        set("title", to: r.title, written: YAMLValue.quoted, ending: ending)
        set("authors", to: authors, written: YAMLValue.plainOrQuoted, ending: ending)
        set("year", to: r.year.map(String.init) ?? "", written: { $0 }, ending: ending)
        set("doi", to: r.doi ?? "", written: YAMLValue.quoted, ending: ending)
        if groups != self.groups { set(groups, for: "groups", ending: ending) }
    }

    // MARK: Reading

    private static func isFence(_ line: NoteLine, atStart: Bool = false) -> Bool {
        var bytes = line.content.utf8[...]
        if atStart, bytes.starts(with: "\u{FEFF}".utf8) { bytes = bytes.dropFirst(3) }
        return bytes.starts(with: "---".utf8) && bytes.dropFirst(3).allSatisfy(\.isSpaceOrTab)
    }

    private mutating func read(_ range: Range<Int>) {
        var line = range.lowerBound
        while line < range.upperBound {
            if lines[line].isBlank || isComment(line) {
                line += 1
                continue
            }
            guard let (key, value) = Self.keyAndValue(lines[line].content) else {
                report(line)
                line += 1
                continue
            }
            // Indented lines and list items belong to the key above; so do gaps between them.
            var end = line + 1
            for next in end..<max(end, range.upperBound) {
                if lines[next].isBlank || isComment(next) { continue }
                guard let first = lines[next].content.utf8.first, first.isSpaceOrTab || isItem(next) else { break }
                end = next + 1
            }
            let field = self.field(key, value: value, lines: line..<end)
            let isDouble = fields.contains { $0.key == key }
            if field.value == .broken || isDouble || (key == "groups" && field.value == .other) { report(line) }
            fields.append(field)
            line = end
        }
    }

    private mutating func report(_ line: Int) {
        problem = problem ?? "Line \(line + 1) of the note's YAML cannot be read."
    }

    private func isComment(_ line: Int) -> Bool {
        lines[line].content.utf8.first { !$0.isSpaceOrTab } == UInt8(ascii: "#")
    }

    private func isItem(_ line: Int) -> Bool { Self.item(lines[line].content) != nil }

    /// What follows `- `.
    private static func item(_ line: Substring) -> Substring? {
        let bytes = line.utf8.drop(while: \.isSpaceOrTab)
        guard bytes.first == UInt8(ascii: "-") else { return nil }
        let rest = bytes.dropFirst()
        return rest.first?.isSpaceOrTab ?? true ? line[rest.startIndex...] : nil
    }

    /// Splits at the first colon that ends a key.
    private static func keyAndValue(_ line: Substring) -> (key: String, value: Substring)? {
        guard let first = line.utf8.first, !first.isSpaceOrTab, !"-?[]{},&*!|>@%`#:".utf8.contains(first) else { return nil }
        var colon = line.utf8.startIndex
        while let found = line.utf8[colon...].firstIndex(of: UInt8(ascii: ":")) {
            let after = line.utf8.index(after: found)
            if after == line.endIndex || line.utf8[after].isSpaceOrTab {
                let key = line[..<found]
                if case .text(let name) = YAMLValue.read(key).value { return (name, line[after...]) }
                return nil
            }
            colon = after
        }
        return nil
    }

    private func field(_ key: String, value: Substring, lines range: Range<Int>) -> Field {
        let more = range.dropFirst()
        let first = YAMLValue.read(value)
        if first.value == .empty {
            let content = more.filter { !lines[$0].isBlank && !isComment($0) }
            guard !content.isEmpty else {
                return Field(key: key, lines: range, value: .empty, comment: first.comment, items: [])
            }
            var names: [String] = []
            for line in content {
                // A name over several lines, or a list in a list, is not one item to a line.
                guard let item = Self.item(lines[line].content), indent(line) == indent(content[0]),
                    case .text(let name) = YAMLValue.read(item).value
                else { return Field(key: key, lines: range, value: .other, comment: first.comment, items: []) }
                names.append(name)
            }
            return Field(key: key, lines: range, value: .list(names), comment: first.comment, items: content)
        }
        if first.value == .other || more.isEmpty {
            return Field(key: key, lines: range, value: first.value, comment: first.comment, items: [])
        }
        // Text or a list in brackets that goes on over the next lines.
        let joined = ([value] + more.map { lines[$0].content.drop { $0 == " " || $0 == "\t" } }).joined(separator: " ")
        let whole = YAMLValue.read(joined[...])
        return Field(key: key, lines: range, value: whole.value, comment: whole.comment, items: [])
    }

    private func indent(_ line: Int) -> Substring { lines[line].content.prefix { $0 == " " || $0 == "\t" } }

    // MARK: Writing

    /// Leaves a field that already says this as the user wrote it.
    private mutating func set(_ key: String, to text: String, written: (String) -> String, ending: Substring) {
        let field = fields.first { $0.key == key }
        switch field?.value {
        case nil, .empty: if text.isEmpty { return }
        case .text(let old): if old == text { return }
        case .list(let old): if old.joined(separator: ", ") == text { return }
        case .other, .broken: break
        }
        let line = "\(key): \(written(text))\(field?.comment ?? "")"
        write(key, as: text.isEmpty ? [] : [line[...]], ending: ending)
    }

    private mutating func set(_ texts: [String], for key: String, ending: Substring) {
        let field = fields.first { $0.key == key }
        let comment = field?.comment ?? ""
        guard !texts.isEmpty else {
            write(key, as: ["\(key): []\(comment)"], ending: ending)
            return
        }
        // Lines of texts that stay are used again, with the comments above them.
        var old: [(name: String, lines: [Substring])] = []
        var above: [Substring] = []
        if let field, case .list(let names) = field.value, !field.items.isEmpty {
            var names = names.makeIterator()
            for line in field.lines.dropFirst() {
                above.append(lines[line].content)
                if field.items.contains(line), let name = names.next() {
                    old.append((name, above))
                    above = []
                }
            }
        }
        let indent = field?.items.first.map { self.indent($0) } ?? "  "
        var new: [Substring] = ["\(key):\(comment)"]
        for text in texts {
            if let same = old.firstIndex(where: { $0.name == text }) {
                new += old.remove(at: same).lines
            } else {
                new.append("\(indent)- \(YAMLValue.plainOrQuoted(text))")
            }
        }
        write(key, as: new + old.flatMap { $0.lines.dropLast() } + above, ending: ending)
    }

    /// Puts lines in the place of a field, or after the app's field that comes before it.
    private mutating func write(_ key: String, as new: [Substring], ending: Substring) {
        guard let inside else { return }
        let range: Range<Int>
        if let field = fields.first(where: { $0.key == key }) {
            range = field.lines
        } else {
            let earlier = Self.own.prefix { $0 != key }
            let place = fields.last { earlier.contains($0.key) }?.lines.upperBound ?? inside.lowerBound
            range = place..<place
        }
        lines.replaceSubrange(range, with: new.map { NoteLine(content: $0, ending: ending) })
        self = FrontMatter(lines)
    }
}
