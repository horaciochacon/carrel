import Foundation

/// The user's note on a paper. Every change is made to the lines it concerns and to no others:
/// the note is never read into a structure and printed back.
public struct NoteFile: Equatable, Sendable {
    public private(set) var text: String

    public init(text: String) {
        self.text = text
        self.text.makeContiguousUTF8()
    }

    /// YAML and an empty free section. The Highlights heading comes with the first thought.
    public static func new(for r: Reference, groups: [String]) -> NoteFile {
        NoteFile(text: NoteLine.join(FrontMatter.make(for: r, groups: groups, ending: "\n")) + "\n")
    }

    // MARK: YAML

    /// Empty when the YAML has none or they cannot be read; `yamlProblem` tells the two apart.
    public var groups: [String] { FrontMatter(NoteLine.split(text)).groups }

    /// The user's own fields that have a text or a list of texts.
    public var properties: [String: NoteProperty] { FrontMatter(NoteLine.split(text)).properties }

    /// The names that the app writes itself.
    public static var ownFields: [String] { FrontMatter.own }

    /// All that a paper takes from its note.
    struct Reading {
        let groups: [String]
        let properties: [String: NoteProperty]
        let citekey: String?
        /// As `yamlProblem`.
        let problem: String?
        let thoughts: [String: String]
    }

    /// From going through the text once, since every paper is read before the app is of use.
    var reading: Reading {
        let lines = NoteLine.split(text), yaml = FrontMatter(lines)
        return Reading(
            groups: yaml.groups, properties: yaml.properties, citekey: yaml.citekey, problem: yaml.problem,
            thoughts: Self.thoughts(in: Body(lines)))
    }

    func holdsOnlyTexts(_ name: String) -> Bool { FrontMatter(NoteLine.split(text)).holdsOnlyTexts(name) }

    /// Needs the YAML that `setFields` makes.
    mutating func set(_ property: NoteProperty, for name: String) {
        let lines = NoteLine.split(text)
        var yaml = FrontMatter(lines)
        yaml.set(property, for: name, ending: NoteLine.ending(of: lines))
        text = NoteLine.join(yaml.lines)
    }

    var citekey: String? { FrontMatter(NoteLine.split(text)).citekey }

    var hasYAML: Bool { FrontMatter.bodyStart(NoteLine.split(text)) > 0 }

    /// Why the YAML cannot be edited safely, in words for the user. While this is not nil,
    /// `setFields` changes nothing.
    public var yamlProblem: String? { FrontMatter(NoteLine.split(text)).problem }

    /// Brings the app's own fields in step. Adds YAML to a note that has none.
    public mutating func setFields(from r: Reference, groups: [String]) {
        let lines = NoteLine.split(text)
        var yaml = FrontMatter(lines)
        yaml.set(from: r, groups: groups, ending: NoteLine.ending(of: lines))
        text = NoteLine.join(yaml.lines)
    }

    // MARK: Thoughts

    /// Keyed by highlight id. A block with nothing under it is not a thought.
    public var thoughts: [String: String] { Self.thoughts(in: Body(NoteLine.split(text))) }

    private static func thoughts(in body: Body) -> [String: String] {
        var thoughts: [String: String] = [:]
        for block in body.blocks where !block.thought.isEmpty && thoughts[block.id] == nil {
            thoughts[block.id] = body.thought(of: block)
        }
        return thoughts
    }

    /// Writes, replaces or, when `t` is nil or blank, removes the thought on a highlight.
    /// The quote line of an existing block stays as it is, since the user may have edited it.
    /// - Parameter order: highlight ids in reading order, which places a new block.
    public mutating func setThought(
        _ t: String?, for h: Highlight, partLabel: String?, key: String, order: [String]
    ) {
        let typed = Self.withoutBlankEnds(NoteLine.split(t ?? "")).map(\.content)
        let body = Body(NoteLine.split(text))
        let quote = Self.quoteLine(for: h, partLabel: partLabel, key: key)
        func edited(_ thought: [Substring]) -> String {
            body.setting(thought, replacing: typed, on: h, partLabel: partLabel, quote: quote, order: order)
        }
        let result = edited(ThoughtText.escape(typed))
        if ThoughtText.hasFence(typed) {
            // A fence the user left open elsewhere could pair with one in this thought.
            var expected = thoughts
            expected[h.id] = typed.joined(separator: "\n")
            if NoteFile(text: result).thoughts != expected {
                text = edited(ThoughtText.escape(typed, fencesToo: true))
                return
            }
        }
        text = result
    }

    /// A thought as the note gives it back: without blank lines around it, lines ending in `\n`,
    /// and nil when there are no words.
    static func trimmed(_ thought: String?) -> String? {
        let lines = withoutBlankEnds(NoteLine.split(thought ?? ""))
        return lines.isEmpty ? nil : lines.map(\.content).joined(separator: "\n")
    }

    // MARK: Renaming a key

    /// Changes every link to `old`, and the note's own citekey, and says how many changed.
    public mutating func renameLinks(from old: String, to new: String) -> Int {
        guard !old.isEmpty, old != new else { return 0 }
        let (renamed, count) = KeyLinks.rename(old, to: new, in: text)
        text = renamed
        return count
    }

    // MARK: Lines

    private static func quoteLine(for h: Highlight, partLabel: String?, key: String) -> Substring {
        let page = (partLabel.map { "\(oneLine($0)), " } ?? "") + "p. \(h.page + 1)"
        let link = "([\(page)](carrel://\(KeyLinks.encoded(key))/\(KeyLinks.encoded(h.part))/\(KeyLinks.encoded(h.id))))"
        let passage = oneLine(h.text)
        return "> \(passage.isEmpty ? "" : passage + " ")\(link) ^\(h.id)"
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func withoutBlankEnds(_ lines: [NoteLine]) -> ArraySlice<NoteLine> {
        guard let first = lines.firstIndex(where: { !$0.isBlank }), let last = lines.lastIndex(where: { !$0.isBlank })
        else { return [] }
        return lines[first...last]
    }
}
