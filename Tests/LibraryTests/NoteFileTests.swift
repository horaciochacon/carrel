import Foundation
import Testing

@testable import Library

private let sample = """
    ---
    citekey: "@xu2020future"
    title: "Future of the human climate niche"
    status: done
    ---

    Free words, with a [[link]] and an Obsidian block. ^mine

    ## Highlights

    > first passage ([p. 1](carrel://xu2020future/main/h1)) ^h1

    First thought

    > second passage ([p. 2](carrel://xu2020future/main/h2)) ^h2

    Second thought

    """

private func highlight(_ id: String, page: Int = 1, part: String = "main", text: String = "a passage") -> Highlight {
    Highlight(
        id: id, part: part, page: page, rects: [], start: nil, length: nil, colour: 1, text: text,
        created: Date(timeIntervalSince1970: 0))
}

/// The highlights of the blocks in `sample`, with the text their quotes hold.
private let first = highlight("h1", page: 0, text: "first passage")
private let second = highlight("h2", text: "second passage")
private let h1 = highlight("h1")
private let h2 = highlight("h2")
private let h3 = highlight("h3")

private func reference(_ fields: [String: String] = [:]) -> Reference {
    var all = [
        "author": "Xu, Chi and Kohler, Timothy A.", "title": "{Future of the human climate niche}",
        "date": "2020-05-04", "doi": "10.1073/pnas.1910114117",
    ]
    all.merge(fields) { $1 }
    return Reference(type: "article", key: "xu2020future", fields: all)
}

private func bytes(_ text: String?) -> [UInt8]? { text.map { Array($0.utf8) } }

extension NoteFile {
    fileprivate mutating func set(
        _ thought: String?, _ h: Highlight, _ order: [String] = ["h1", "h2", "h3"], partLabel: String? = nil
    ) {
        setThought(thought, for: h, partLabel: partLabel, key: "xu2020future", order: order)
    }
}

// MARK: Thoughts

@Test func oneThoughtChangesOneBlock() {
    var n = NoteFile(text: sample)
    let before = n.text
    n.set("New words", h2)
    #expect(n.text == before.replacingOccurrences(of: "Second thought", with: "New words"))
}

@Test func thoughtsAreRead() {
    #expect(NoteFile(text: sample).thoughts == ["h1": "First thought", "h2": "Second thought"])
    #expect(NoteFile(text: "").thoughts.isEmpty)
}

@Test func newBlockHasTheSpecsFormat() {
    var n = NoteFile(text: "Free words\n")
    let h = highlight("h7k2", page: 1, text: "not many models\nhave been\r\n developed")
    n.setThought("Use this.", for: h, partLabel: nil, key: "alisaulawa2024assessing", order: ["h7k2"])
    #expect(
        n.text == """
            Free words

            ## Highlights

            > not many models have been developed ([p. 2](carrel://alisaulawa2024assessing/main/h7k2)) ^h7k2

            Use this.

            """)
    var appendix = NoteFile(text: "")
    appendix.setThought(
        "x", for: highlight("a1", part: "appendix", text: ""), partLabel: "Appendix", key: "k", order: [])
    #expect(appendix.text.contains("> ([Appendix, p. 2](carrel://k/appendix/a1)) ^a1\n"))
    #expect(appendix.thoughts == ["a1": "x"])
}

@Test func newBlockLandsInReadingOrder() throws {
    var n = NoteFile(text: sample.replacingOccurrences(of: "h2", with: "h3"))
    n.set("Between", h2)
    let places = try ["^h1", "^h2", "^h3"].map { try #require(n.text.range(of: $0)).lowerBound }
    #expect(places == places.sorted())
    #expect(n.thoughts == ["h1": "First thought", "h2": "Between", "h3": "Second thought"])
    var first = NoteFile(text: sample)
    first.set("Zero", highlight("h0"), ["gone", "h0", "missing", "h1", "h2"])
    #expect(first.text.contains("## Highlights\n\n> a passage ([p. 2](carrel://xu2020future/main/h0)) ^h0\n\nZero\n\n> first"))
}

@Test func newBlockStaysOutOfTheUsersSections() {
    var n = NoteFile(text: "## Highlights\n\nMy introduction.\n\n## My ideas\n\nMine.\n")
    n.set("Thought", h1)
    #expect(
        n.text == """
            ## Highlights

            My introduction.

            > a passage ([p. 2](carrel://xu2020future/main/h1)) ^h1

            Thought

            ## My ideas

            Mine.

            """)
}

@Test func aSectionOfTheUsersOwnIsNotTheHighlights() {
    let own = "# Highlights\n\nOf my year.\n"
    var n = NoteFile(text: own)
    n.set("Thought", h1)
    #expect(n.text.hasPrefix(own + "\n## Highlights\n\n> a passage"))
}

@Test func removingAThoughtRemovesItsBlock() {
    for nothing in [nil, "", " \n\n"] {
        var n = NoteFile(text: sample)
        n.set(nothing, second)
        #expect(!n.text.contains("^h2") && !n.text.contains("Second thought"))
        #expect(sample.hasPrefix(n.text) && n.thoughts == ["h1": "First thought"])
        n.set(nothing, first)
        #expect(n.text.contains("## Highlights") && n.text.contains("Free words"))
        let empty = n
        n.set(nothing, first)
        #expect(n == empty)
    }
}

@Test func windowsLineEndingsAreKept() {
    let windows = sample.replacingOccurrences(of: "\n", with: "\r\n")
    var n = NoteFile(text: windows)
    #expect(n.thoughts == NoteFile(text: sample).thoughts)
    n.set("New\nwords", h2)
    #expect(bytes(n.text) == bytes(windows.replacingOccurrences(of: "Second thought", with: "New\r\nwords")))
    #expect(n.thoughts["h2"] == "New\nwords")
    n.set("Third", h3)
    n.setFields(from: reference(), groups: ["Aim 2"])
    #expect(!n.text.replacingOccurrences(of: "\r\n", with: "").unicodeScalars.contains("\n"))
}

@Test func deletedBlockMeansDeletedThought() {
    let n = NoteFile(
        text: sample.replacingOccurrences(
            of: "> first passage ([p. 1](carrel://xu2020future/main/h1)) ^h1\n\nFirst thought\n\n", with: ""))
    #expect(n.thoughts["h1"] == nil && n.thoughts["h2"] == "Second thought")
}

@Test func textAfterAMovedHeadingIsNotAThought() {
    var n = NoteFile(
        text: sample.replacingOccurrences(
            of: "First thought\n", with: "First thought\n\n## My ideas\n\nMine alone\n"))
    #expect(n.thoughts["h1"] == "First thought")
    n.set(nil, first)
    #expect(n.text.contains("## Highlights\n\n## My ideas\n\nMine alone\n\n> second"))
}

@Test func blocksAreFoundAnywhere() {
    let n = NoteFile(text: "> q ([p. 1](carrel://k/main/a)) ^a  \nstraight after\n# Head\n> plain quote ^b\n\nnot a thought\n")
    #expect(n.thoughts == ["a": "straight after"])
}

@Test func anEditedQuoteLineIsKept() {
    let edited = sample.replacingOccurrences(of: "> second passage", with: "> my **shorter** quote")
    var n = NoteFile(text: edited)
    n.set("New", h2)
    #expect(n.text == edited.replacingOccurrences(of: "Second thought", with: "New"))
}

@Test func aQuoteLineWithoutThoughtTakesOne() {
    let bare = "> q ([p. 1](carrel://k/main/h1)) ^h1"
    #expect(NoteFile(text: bare).thoughts.isEmpty)
    var n = NoteFile(text: bare)
    n.set("Now", h1)
    #expect(n.text == bare + "\n\nNow\n")
    n = NoteFile(text: bare + "\n# Next")
    n.set("Now", h1)
    #expect(n.text == bare + "\n\nNow\n\n# Next")
}

@Test func aBlockPastedTwiceLosesNothing() {
    var n = NoteFile(text: sample + "\n" + "> copy ([p. 2](carrel://xu2020future/main/h2)) ^h2\n\nOther words\n")
    #expect(n.thoughts["h2"] == "Second thought")
    n.set("New", h2)
    #expect(n.text.contains("Other words") && n.thoughts["h2"] == "New")
}

@Test func savingTheSameThoughtChangesNothing() {
    let byHand = sample.replacingOccurrences(of: "Second thought", with: "\\# mine\n```\nleft open")
    var n = NoteFile(text: byHand)
    n.set(n.thoughts["h2"], h2)
    #expect(n.text == byHand)
}

@Test func codeWithCommentsIsOneThought() {
    let code = "Try:\n\n```python\n# a comment\nx = 1\n```\n\nand after"
    #expect(NoteFile(text: sample.replacingOccurrences(of: "First thought", with: code)).thoughts["h1"] == code)
    var n = NoteFile(text: sample)
    n.set(code, h1)
    #expect(n.text == sample.replacingOccurrences(of: "First thought", with: code))
}

@Test(arguments: [
    "One\n\nTwo\n\n\nThree  ", "- a\n  - b\n1. c", "> a quote\n> more", "# Heading\ntext", "###### six\n#\n#tag",
    "> x ([p. 1](carrel://k/main/h1)) ^h1", "```\n> x ([p. 1](carrel://k/main/h1)) ^h1\n# c\n```",
    "```\nnever closed\n# x", "~~~\n```\n~~~\n```", "\\# mine", "\\\\# mine\n\\\\\\> x carrel://k/m/h1 ^h1",
    "\\", "a \\ b\\\\", "    indented", "   # three spaces", "\\```\n# x\n```", "## Highlights", "---\ntitle: x\n---",
    "e\u{301}\u{2028}x\u{85}y \u{1F642}", "\u{301}# odd",
])
func anyThoughtReadsBack(thought: String) {
    for start in ["", sample, sample.replacingOccurrences(of: "\n", with: "\r\n")] {
        var n = NoteFile(text: start)
        n.set("\n  \n" + thought + "\n\n", h1)
        n.set("After", h3)
        #expect(bytes(n.thoughts["h1"]) == bytes(thought))
        #expect(n.thoughts["h3"] == "After")
        #expect(n.thoughts["h2"] == (start.isEmpty ? nil : "Second thought"))
    }
}

@Test func aRuleInAThoughtDoesNotCloseOpenYAML() {
    var n = NoteFile(text: "---\ntitle: never closed\n")
    n.set("above\n\n---\n\nbelow", h1)
    #expect(n.thoughts["h1"] == "above\n\n---\n\nbelow" && n.yamlProblem != nil)
}

// MARK: Quotes over several lines

private let long = highlight("h3", page: 2, text: "a long passage that was measured in many cities")
private let onOneLine =
    "> a long passage that was measured in many cities ([p. 3](carrel://xu2020future/main/h3)) ^h3"

/// The ways an editor breaks that line.
private let rewrapped = [
    "> a long passage that was\n> measured in many cities ([p. 3](carrel://xu2020future/main/h3)) ^h3",
    "> a long passage that was measured in many cities\n> ([p. 3](carrel://xu2020future/main/h3))\n> ^h3",
    "> a long passage that was\n> measured in many cities ([p.\n> 3](carrel://xu2020future/main/h3))\n> ^h3",
]

@Test(arguments: rewrapped)
func aRewrappedQuoteIsStillOneBlock(quote: String) {
    let text = "## Highlights\n\n> q ([p. 1](carrel://xu2020future/main/h1)) ^h1\n\nFirst\n\n\(quote)\n\nThird\n"
    var n = NoteFile(text: text)
    #expect(n.thoughts == ["h1": "First", "h3": "Third"])

    n.set("Second", h2)
    #expect(n.thoughts == ["h1": "First", "h2": "Second", "h3": "Third"])
    #expect(n.text.contains("^h2\n\nSecond\n\n\(quote)\n\nThird\n"))

    n = NoteFile(text: text)
    n.set("New", long)
    #expect(n.text == text.replacingOccurrences(of: "Third", with: "New"))

    n = NoteFile(text: text)
    n.set(nil, highlight("h1", text: "q"))
    #expect(n.text == "## Highlights\n\n\(quote)\n\nThird\n")

    n = NoteFile(text: text)
    n.set(nil, long)
    #expect(n.text == "## Highlights\n\n> q ([p. 1](carrel://xu2020future/main/h1)) ^h1\n\nFirst\n\n")

    n = NoteFile(text: "")
    n.set("before\n\(quote)\nafter", h1)
    #expect(n.thoughts == ["h1": "before\n\(quote)\nafter"])
}

@Test func adjacentQuotesAreTheirOwnBlocks() {
    for quote in rewrapped {
        let first = "> one ([p. 1](carrel://k/main/h1))\n> ^h1"
        let text = first + "\n" + quote + "\n\nThird\n"
        var n = NoteFile(text: text)
        #expect(n.thoughts == ["h3": "Third"])
        n.set("First", h1)
        #expect(n.text == first + "\n\nFirst\n\n" + quote + "\n\nThird\n")
        n = NoteFile(text: text)
        n.set(nil, long)
        #expect(n.text == first + "\n")
    }
}

@Test func aUsersQuoteAgainstOursIsNeverDeleted() {
    for quote in [onOneLine] + rewrapped {
        let head = "> q ([p. 1](carrel://k/main/h1)) ^h1\n\nFirst\n"
        let text = head + "> words I quoted myself\n" + quote + "\n\nThird\n"
        for (h, thought) in [(h1, nil), (h1, "New"), (long, nil), (long, "New")] as [(Highlight, String?)] {
            var n = NoteFile(text: text)
            n.set(thought, h)
            #expect(n.text.contains("> words I quoted myself\n"))
            #expect(n.text.contains("Third") == (h.id == "h1"))
        }
        var n = NoteFile(text: text)
        n.set(nil, long)
        #expect(!n.text.contains("many cities") && !n.text.contains("carrel://xu2020future") && !n.text.contains("^h3"))
    }
}

/// Quotes the user has worked on, and what is left of each when its thought goes.
@Test(arguments: [
    // The link's brackets were edited.
    ("> USERQUOTE\n> PASSAGE [p. 3](LINK) ^h3", "> USERQUOTE"),
    ("> USERQUOTE\n> PASSAGE (see [p. 3](LINK)) ^h3", "> USERQUOTE\n> (see)"),
    ("> USERQUOTE\n> PASSAGE LINK ^h3", "> USERQUOTE"),
    ("> USERQUOTE\n> PASSAGE <LINK> ^h3", "> USERQUOTE"),
    // Words between the link and the id.
    ("> PASSAGE ([p. 3](LINK))\n> USERLINE\n> ^h3", "> USERLINE"),
    ("> PASSAGE ([p. 3](LINK)) MINE too  ^h3  ", "> MINE too"),
    // Words on the link's line.
    (
        "> a long passage that was\n> measured MINE in many cities ([p. 3](LINK)) ^h3",
        "> a long passage that was\n> measured MINE in many cities"
    ),
    (
        "> my own\n> words end. a long passage\n> that was measured in many cities ([p.\n> 3](LINK))\n> ^h3",
        "> my own\n> words end."
    ),
    ("> PASSAGE MINE ([p. 3](LINK)) ^h3", "> MINE"),
    ("> PASSAGE ([p. 3 MINE](LINK)) ^h3", "> (p. 3 MINE)"),
    ("> PASSAGE ([p. 3](LINK \"MINE\")) ^h3", "> (\"MINE\")"),
    ("> PASSAGE ([MINE my best evidence, p. 3](LINK)) ^h3", "> (MINE my best evidence, p. 3)"),
    ("> PASSAGE ([see Fig 2, p. 3](LINK)) ^h3", "> (see Fig 2, p. 3)"),
    ("> PASSAGE ([Appendix MINE, p. 3](LINK)) ^h3", "> (Appendix MINE, p. 3)"),
    // The app's own label, whole and rewrapped. The label of a part since renamed stays.
    ("> PASSAGE ([Appendix, p. 3](LINK)) ^h3", ""),
    ("> PASSAGE ([Appendix,\n> p.\n> 3](LINK)) ^h3", ""),
    ("> PASSAGE ([Supplement, p. 3](LINK)) ^h3", "> (Supplement, p. 3)"),
    // An edited passage stays whole.
    ("> a **shorter** passage\n> in cities ([p. 3](LINK)) ^h3", "> a **shorter** passage\n> in cities"),
    ("> xPASSAGE ([p. 3](LINK)) ^h3", "> xPASSAGE"),
    ("> a long passage that was 🙂 measured in many cities ([p. 3](LINK)) ^h3", "> 🙂"),
    // Marks around it do not count as words.
    ("> **PASSAGE** ([Appendix, p. 3](LINK)) ^h3", ""),
    ("> a long _passage_ that was\n> measured\n> in many cities ([p.\n> 3](LINK))\n> ^h3", ""),
    // The copy nearest the link is ours.
    ("> PASSAGE\n> as I said, PASSAGE ([p. 3](LINK)) ^h3", "> PASSAGE\n> as I said,"),
    // Empty quote lines stay with the user's words, and go without them.
    ("> MINE  \n>\n> PASSAGE ([p. 3](LINK)) ^h3", "> MINE  \n>"),
    (">\n> PASSAGE ([p. 3](LINK)) ^h3", ""),
    // Another highlight's link is the user's.
    ("> [p. 1](carrel://k/main/h1) PASSAGE ([p. 3](LINK)) ^h3", "> [p. 1](carrel://k/main/h1)"),
])
func removingAThoughtKeepsTheUsersWords(quote: String, left: String) {
    func filled(_ text: String) -> String {
        text.replacingOccurrences(of: "PASSAGE", with: long.text)
            .replacingOccurrences(of: "LINK", with: "carrel://k/main/h3")
    }
    let head = "Free\n\n> q ([p. 1](carrel://k/main/h1)) ^h1\n\nFirst  \n\n"
    for tail in ["\n\nThird\n\n# Next\n", "\n\nThird", ""] {
        for ending in ["\n", "\r\n"] {
            var n = NoteFile(text: (head + filled(quote) + tail).replacingOccurrences(of: "\n", with: ending))
            n.set(nil, long, partLabel: "Appendix")
            let next = tail.hasSuffix("Next\n") ? "# Next\n" : ""
            let rest = left.isEmpty ? next : filled(left) + "\n" + (next.isEmpty ? "" : "\n" + next)
            // Without a final newline the last line left keeps the ending it had.
            let expected = (head + rest).replacingOccurrences(of: "\n", with: ending)
            let hadNoEnding = tail.isEmpty && !left.isEmpty && n.text + ending == expected
            #expect(bytes(n.text) == bytes(expected) || hadNoEnding)
        }
    }
}

@Test func aQuoteWithoutAKnownPassageStays() {
    for text in ["", " \n"] {
        var n = NoteFile(text: "> some words\n> here ([p. 3](carrel://k/main/h3)) ^h3\n\nThird\n")
        n.set(nil, highlight("h3", text: text))
        #expect(n.text == "> some words\n> here\n")
        n = NoteFile(text: "> ([p. 3](carrel://k/main/h3)) ^h3\n\nThird\n")
        n.set(nil, highlight("h3", text: text))
        #expect(n.text.isEmpty)
    }
}

@Test func punctuationOfThePassageGoesWithIt() {
    for text in ["“A long, passage” (95% CI).", "≥ → *", "(see [1])\nand 2.5%", "e\u{301}te\u{301}"] {
        var n = NoteFile(text: "Free\n")
        let start = n.text
        n.set("x", highlight("h3", text: text))
        n.set(nil, highlight("h3", text: text))
        #expect(n.text == start + "\n## Highlights\n\n")
    }
}

@Test func aThoughtEndingInAQuoteStaysApartFromTheNextBlock() {
    var n = NoteFile(text: "> q ([p. 1](carrel://k/main/h1)) ^h1\n\nFirst\n\(onOneLine)\n\nThird\n")
    n.set("> mine", h1)
    #expect(n.thoughts == ["h1": "> mine", "h3": "Third"])
}

// MARK: Code

@Test func aFencedCopyOfABlockIsCode() {
    for mark in ["```", "~~~", "````markdown"] {
        let copy = "\(mark)\n> first passage ([p. 1](carrel://xu2020future/main/h1)) ^h1\n\nSample\n\(mark.prefix { $0 != "m" })"
        let text = sample.replacingOccurrences(of: "Free words", with: copy + "\nMy free words.\nFree words")
        var n = NoteFile(text: text)
        #expect(n.thoughts == ["h1": "First thought", "h2": "Second thought"])
        n.set("New", h1)
        #expect(n.text == text.replacingOccurrences(of: "First thought", with: "New"))
    }
    let whole = "```markdown\n## Highlights\n\n> q ([p. 1](carrel://k/main/h1)) ^h1\n\nSample\n```\n\nMine.\n"
    var n = NoteFile(text: whole)
    #expect(n.thoughts.isEmpty)
    n.set("Real", h1)
    #expect(n.text.hasPrefix(whole + "\n## Highlights\n") && n.thoughts == ["h1": "Real"])
}

@Test func aFenceLeftOpenHidesNoThought() {
    let open = sample.replacingOccurrences(of: "Free words", with: "```\nFree words")
    var n = NoteFile(text: open)
    #expect(n.thoughts == ["h1": "First thought", "h2": "Second thought"])
    for code in ["```\n# x\n```", "```r\n# x\n```", "```"] {
        n.set(code, h2)
        #expect(n.thoughts == ["h1": "First thought", "h2": code])
        n.set("after", h3)
        #expect(n.thoughts == ["h1": "First thought", "h2": code, "h3": "after"])
        n.set(nil, h3)
        #expect(NoteFile(text: open.replacingOccurrences(of: "Second thought", with: code)).thoughts["h1"] == "First thought")
    }
}

// MARK: YAML

@Test func newNoteHoldsYAMLAndNothingElse() {
    let n = NoteFile.new(for: reference(), groups: ["Aim 2", "Pandemics: early", "2024"])
    #expect(
        n.text == """
            ---
            citekey: "@xu2020future"
            title: "Future of the human climate niche"
            authors: Chi Xu, Timothy A. Kohler
            year: 2020
            doi: "10.1073/pnas.1910114117"
            groups:
              - Aim 2
              - "Pandemics: early"
              - "2024"
            ---


            """)
    #expect(n.groups == ["Aim 2", "Pandemics: early", "2024"] && n.yamlProblem == nil && n.thoughts.isEmpty)
    #expect(
        NoteFile.new(for: Reference(type: "misc", key: "k", fields: [:]), groups: []).text
            == "---\ncitekey: \"@k\"\ngroups: []\n---\n\n")
}

@Test(arguments: [
    ("Xu, Chi", "Chi Xu"), ("Smith, Jr, John", "John Smith Jr"), ("Ludwig van Beethoven", "Ludwig van Beethoven"),
    ("{World Health Organization} and others", "World Health Organization, et al."),
    ("{Yes}", "\"Yes\""), ("{3M: \"Labs\"}", #""3M: \"Labs\"""#),
])
func authorsAreOnePlainString(field: String, yaml: String) {
    let text = NoteFile.new(for: reference(["author": field]), groups: []).text
    #expect(text.contains("\nauthors: \(yaml)\n"))
}

@Test func userFieldsSurvive() {
    var n = NoteFile(text: sample)
    n.setFields(from: reference(["title": "A \"new\" title"]), groups: ["Aim 2"])
    #expect(n.text.contains("\nstatus: done\n") && n.text.contains(#"title: "A \"new\" title""#))
    #expect(n.groups == ["Aim 2"])
    #expect(n.text.hasSuffix(sample[sample.range(of: "\nFree words")!.lowerBound...]))  // the sample has it
    let once = n
    n.setFields(from: reference(["title": "A \"new\" title"]), groups: ["Aim 2"])
    #expect(n == once)
}

@Test func fieldsAlreadyRightKeepTheUsersStyle() {
    let text = """
        ---
        aliases: [one, "two: 2"]
        citekey: '@xu2020future' # mine
        title: Future of the
          human climate niche
        authors:
          - Chi Xu
          - Timothy A. Kohler
        year: "2020"
        doi: 10.1073/pnas.1910114117
        groups: [Aim 2, 'It''s']
        notes: |
          title: not this one

          # nor this
        ---
        """
    var n = NoteFile(text: text)
    #expect(n.groups == ["Aim 2", "It's"] && n.yamlProblem == nil)
    n.setFields(from: reference(), groups: n.groups)
    #expect(n.text == text)
    n.setFields(from: reference(["date": "2021"]), groups: ["It's"])
    #expect(
        n.text
            == text.replacingOccurrences(of: "\"2020\"", with: "2021")
            .replacingOccurrences(of: "groups: [Aim 2, 'It''s']", with: "groups:\n  - It's"))
}

@Test func groupLinesAndCommentsStay() {
    var n = NoteFile(text: "---\ngroups: # where it sits\n- 'Aim 2' # main\n# soon\n- Old\nx: 1\n---\nBody")
    #expect(n.groups == ["Aim 2", "Old"])
    n.setFields(from: Reference(type: "misc", key: "k", fields: [:]), groups: ["New", "Aim 2"])
    #expect(n.text == "---\ncitekey: \"@k\"\ngroups: # where it sits\n- New\n- 'Aim 2' # main\n# soon\nx: 1\n---\nBody")
}

@Test func aFieldThePaperLostIsRemoved() {
    var n = NoteFile.new(for: reference(), groups: [])
    var r = reference()
    r.fields["doi"] = nil
    n.setFields(from: r, groups: [])
    #expect(!n.text.contains("doi") && n.text.contains("year: 2020"))
}

@Test func aNoteWithoutYAMLGetsItAbove() {
    for body in ["", "Just words\n", "\u{FEFF}Just words"] {
        var n = NoteFile(text: body)
        n.setFields(from: reference(), groups: ["Aim 2"])
        #expect(n.groups == ["Aim 2"] && n.text.hasSuffix(body.replacingOccurrences(of: "\u{FEFF}", with: "")))
        #expect(n.text.unicodeScalars.first == (body.hasPrefix("\u{FEFF}") ? "\u{FEFF}" : "-"))
    }
}

@Test(arguments: [
    "---\ntitle: never closed\n\nWords", "---\ncitekey: @xu2020future\n---\n", "---\ntitle: One: two\n---\n",
    "---\nstatus: done\nstatus: todo\n---\n", "---\ntitle: \"open\n---\n", "---\njust words\n---\n",
    "---\n<<<<<<< HEAD\nyear: 2020\n=======\n---\n", "---\naliases: [a, b\n---\n", "---\n- a\n---\n",
    "---\ngroups:\n  aim: 2\n---\n", "---\ntitle: \"a\" b\n---\n", "\n---\ntitle: late\n---\n",
])
func brokenYAMLIsLeftAloneAndReported(text: String) {
    var n = NoteFile(text: text)
    #expect(n.yamlProblem != nil)
    n.setFields(from: reference(), groups: ["Aim 2"])
    #expect(n.text == text)
    n.set("Still works", h1)
    #expect(n.thoughts["h1"] == "Still works" && n.text.hasPrefix(text))
}

@Test func anyGroupNameReadsBack() {
    let odd = [
        "a: b", "- a", "#x", "a #b", "true", "null", "1e5", "\"q\"", "it's", "[x]", "é, ü", " pad ", "tab\there", "back\\slash",
        "two\nlines", "", "@me", "x:", "~", "\u{85}\u{2028}\u{7}", "🙂", "a, b",
    ]
    var n = NoteFile.new(for: reference(), groups: odd)
    #expect(n.groups == odd && n.yamlProblem == nil)
    n.setFields(from: reference(), groups: odd.reversed())
    #expect(n.groups == odd.reversed() && n.yamlProblem == nil)
}

// MARK: Renaming

@Test func renameTouchesOnlyWholeKeys() {
    var n = NoteFile(text: "[[xu2020future]] and @xu2020future, not [[xu2020futurehuman]] or @xu2020futurehuman.")
    let count = n.renameLinks(from: "xu2020future", to: "xu2020human")
    #expect(count == 2)
    #expect(n.text == "[[xu2020human]] and @xu2020human, not [[xu2020futurehuman]] or @xu2020futurehuman.")
}

@Test(arguments: [
    ("[[old|text]] ![[old#Notes]] [[old\\|cell]]", "[[new|text]] ![[new#Notes]] [[new\\|cell]]", 3),
    ("[@old, p. 2; -@old] @old. (@old)", "[@new, p. 2; -@new] @new. (@new)", 4),
    ("([p. 2](carrel://old/main/h1)) ^old", "([p. 2](carrel://new/main/h1)) ^old", 1),
    ("---\r\ncitekey: \"@old\"\r\n---\r\n", "---\r\ncitekey: \"@new\"\r\n---\r\n", 1),
    ("---\ncitekey: old # x\ntitle: old\n---\ncitekey: old", "---\ncitekey: new # x\ntitle: old\n---\ncitekey: old", 1),
    ("me@old me.x@old m_@old https://x.org/@old", "me@old me.x@old m_@old https://x.org/@old", 0),
    (
        "old [[older]] [[an old]] @old_b @old-b @old.b @Old carrel://older/",
        "old [[older]] [[an old]] @old_b @old-b @old.b @Old carrel://older/", 0
    ),
    (
        "[[Papers/old/old|x]] [[Papers/old]] [[old.md]] [[old/old.md#a]]",
        "[[Papers/new/new|x]] [[Papers/new]] [[new.md]] [[new/new.md#a]]", 4
    ),
    ("![[old/main.pdf]] ![[old/main.pdf#page=2]]", "![[new/main.pdf]] ![[new/main.pdf#page=2]]", 2),
    (
        "[x](old.md) [x](../old/old.md) [x](old/main.pdf#p) ![x](<my files/old/a.png> \"old\")",
        "[x](new.md) [x](../new/new.md) [x](new/main.pdf#p) ![x](<my files/new/a.png> \"old\")", 4
    ),
    ("@{old} [@{old}, p. 2] [[old|two\nlines]]", "@{new} [@{new}, p. 2] [[new|two\nlines]]", 3),
    (
        "[[b|old @old]] [@old](b.md) [old](old.md) [see @{old}](https://x.org)",
        "[[b|old @old]] [@old](b.md) [old](new.md) [see @{old}](https://x.org)", 1
    ),
    (
        "[x](https://x.org/old/old.md) https://x.org/old.md [x](//x.org/old) [x](www.x.org/old) [x](mailto:me@old) https://x.org/?a=carrel://old/b https://x.org/@{old}",
        "[x](https://x.org/old/old.md) https://x.org/old.md [x](//x.org/old) [x](www.x.org/old) [x](mailto:me@old) https://x.org/?a=carrel://old/b https://x.org/@{old}",
        0
    ),
    (
        "[[older/a]] [[a/older.md]] [[old.pdf]] [x](an-old.md) [x](old.txt) @{older} me@{old} [[a#old]] [x](a.md#old)",
        "[[older/a]] [[a/older.md]] [[old.pdf]] [x](an-old.md) [x](old.txt) @{older} me@{old} [[a#old]] [x](a.md#old)", 0
    ),
    ("[x](carrel://old/old/h1) <carrel://old/main/h1>", "[x](carrel://new/old/h1) <carrel://new/main/h1>", 2),
    ("é @old\u{301} [[@old]]", "é @old\u{301} [[@new]]", 1),
])
func renameKnowsEachKindOfLink(before: String, after: String, count: Int) {
    var n = NoteFile(text: before)
    #expect(n.renameLinks(from: "old", to: "new") == count)
    #expect(bytes(n.text) == bytes(after))
}

// MARK: Headings underlined with ===

private let underlined = """
    ## Highlights

    > q ([p. 1](carrel://xu2020future/main/h1)) ^h1

    My thought

    My own section
    of two lines
    ===

    Words of mine

    """

@Test func aHeadingUnderlinedWithEqualSignsEndsAThought() {
    var n = NoteFile(text: underlined)
    #expect(n.thoughts == ["h1": "My thought"])
    n.set("Changed", h1)
    #expect(n.text == underlined.replacingOccurrences(of: "My thought", with: "Changed"))
    n.set(nil, highlight("h1", page: 0, text: "q"))
    #expect(n.text == "## Highlights\n\nMy own section\nof two lines\n===\n\nWords of mine\n")
}

@Test(arguments: [
    "a\n\n===\n\nb", "```\na\n===\n```\nb", "- a\n===\n\nb", "> a\n===\n\nb", "a\n    ===\n\nb", "a\n=== b\n\nc",
    "    a\n===\n\nb", "---\n===\n\nb",
])
func equalSignsThatUnderlineNothingStayInTheThought(thought: String) {
    // As the user would have typed it in the note, without the app's backslashes.
    #expect(NoteFile(text: underlined.replacingOccurrences(of: "My thought", with: thought)).thoughts["h1"] == thought)
}

@Test(arguments: [
    "a\n===", "a\n===\n\nb", "===\na\n===", "a\n\\===\nb", "a\n\n\\===", "```\na\n===\n```\nb\n===", "\u{A0}\n===\nb", "a\n  =  \nb",
])
func aThoughtWithEqualSignsComesBackWhole(thought: String) {
    var n = NoteFile(text: underlined)
    n.set(thought, h1)
    #expect(bytes(n.thoughts["h1"]) == bytes(thought))
    #expect(n.text.hasSuffix("\n\nMy own section\nof two lines\n===\n\nWords of mine\n"))
    n.set(nil, highlight("h1", page: 0, text: "q"))
    #expect(n.text == "## Highlights\n\nMy own section\nof two lines\n===\n\nWords of mine\n")
}

@Test func removingABlockMakesNoHeadingOfTheThoughtAbove() {
    let two = "> q ([p. 1](carrel://k/main/h1)) ^h1\nAbove\n> r ([p. 1](carrel://k/main/h2)) ^h2\nMine\n===\n"
    var n = NoteFile(text: two)
    n.set(nil, highlight("h2", page: 0, text: "r"))
    #expect(n.thoughts == ["h1": "Above"])
    #expect(n.text == "> q ([p. 1](carrel://k/main/h1)) ^h1\nAbove\n\nMine\n===\n")
}

// MARK: Headings underlined with ---

@Test(arguments: ["---", "-", "   --", "---  \t", "----------"], ["\n", "\r\n"])
func aHeadingUnderlinedWithDashesEndsAThought(line: String, ending: String) {
    func file(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: ending) }
    let section = "My own section\nof two lines\n\(line)\n\nWords  of mine\n\n\n- one\n---\nlast"
    let quote = "> q ([p. 1](carrel://xu2020future/main/h1)) ^h1\n\n"
    var n = NoteFile(text: file("## Highlights\n\n\(quote)My thought\n\n\(section)"))
    #expect(n.thoughts == ["h1": "My thought"])
    n.set("Changed", h1)
    #expect(bytes(n.text) == bytes(file("## Highlights\n\n\(quote)Changed\n\n\(section)")))
    n.set(nil, highlight("h1", page: 0, text: "q"))
    #expect(bytes(n.text) == bytes(file("## Highlights\n\n\(section)")))
}

@Test(arguments: [
    "a\n\n---\n\nb", "---\n\nb", "- a\n-", "- a\n- \n- b", "- a\n---\n\nb", "- a\nmore\n---\n\nb", "1. a\n2. b\n---\n\nb", "3. a\n---\n\nb",
    "- a\n    - b\n---\n\nb", "> a\n---\n\nb", "| a | b |\n|---|---|\n| 1 | 2 |\n\nb", "| a |\n|---|\n| 1 |\n---\n\nb",
    "```\na\n---\n```\nb",
    "    a\n---\n\nb", "a\n    ---\n\nb", "a\n- - -\nb", "a\n--- b\n\nc",
])
func dashesThatUnderlineNothingStayInTheThought(thought: String) {
    #expect(NoteFile(text: underlined.replacingOccurrences(of: "My thought", with: thought)).thoughts["h1"] == thought)
}

@Test(arguments: [
    "We saw this in\n2020. It was hot\n---", "Mine\n    - not a list\n---", "Mine\n    ---\nmore\n---", "Mine\n\\# more\n---",
])
func linesThatOnlyLookLikeAnotherBlockBelongToTheHeading(heading: String) {
    let n = NoteFile(text: underlined.replacingOccurrences(of: "My thought", with: "My thought\n\n" + heading))
    #expect(n.thoughts["h1"] == "My thought")
}

@Test func whatFollowsAnEmptyListItemIsAHeading() {
    let n = NoteFile(text: underlined.replacingOccurrences(of: "My thought", with: "- a\n-\nMine\n---"))
    #expect(n.thoughts["h1"] == "- a\n-")
}

@Test(arguments: [
    "a\n---", "a\nb\n---\n\nc", "a\n-\nb", "a\n\\---\nb", "---\na\n---", "```\na\n---\n```\nb\n---", "\\# a\n---\nb", "# a\nb\n---",
    "- a\n***\nb\n---", "2020. a\n---", "- a\n-\nb\n---", "\u{A0}\n---\nb",
])
func aThoughtWithDashesComesBackWhole(thought: String) {
    var n = NoteFile(text: underlined)
    n.set(thought, h1)
    #expect(bytes(n.thoughts["h1"]) == bytes(thought))
    n.set(nil, highlight("h1", page: 0, text: "q"))
    #expect(n.text == "## Highlights\n\nMy own section\nof two lines\n===\n\nWords of mine\n")
}

/// A backslash there would take the rule or the list away in other programs.
@Test(arguments: ["a\n\n---\n\nb", "- a\n-", "- a\nmore\n---", "| a |\n|---|\n| 1 |\n---"])
func dashesThatUnderlineNothingAreWrittenAsTyped(thought: String) {
    var n = NoteFile(text: underlined)
    n.set(thought, h1)
    #expect(n.text == underlined.replacingOccurrences(of: "My thought", with: thought))
}

// MARK: Generated notes

/// SplitMix64, so a failing seed can be run again.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func lines(_ most: Int) -> [String] {
        let pool = [
            "", "", "", "  ", "word", "two words  ", "# head", "## Highlights", "   ### x", "    # code", "#tag", "\\# h",
            "\\\\## h", "```", "```swift", "````", "~~~", "   ```", "\\```", "> quote", "> ^x", "> q carrel://k/m/z9",
            "- item", "\\", "\\\\", "---", "title: x", "é e\u{301}", "\u{301}", "🙂 \u{2028} x", "[[old]] @old", "\t# tab",
            "\\> q ([p. 1](carrel://k/main/h1)) ^h1", "> ^h1", "> 1](carrel://k/main/h1))", "\\> ^h1", "text ^h2", "===", "  =", "--", "-",
            "\\---", "- a", "2. b", "|--|", "\\===", "    ===", "%% note %%", "#", "    ```",
        ]
        return (0..<Int.random(in: 0...most, using: &self)).map { _ in pool.randomElement(using: &self) ?? "" }
    }

    mutating func thought() -> String {
        var all = lines(8)
        if Bool.random(using: &self) { all.append("> q ([p. 1](carrel://k/main/h1)) ^h1") }
        all.shuffle(using: &self)
        return all.joined(separator: "\n")
    }

    /// A block's quote as the app writes it, and as editors rewrap it.
    func quotes(_ id: String) -> [String] {
        [
            "> q ([p. 1](carrel://k/main/\(id))) ^\(id)", "> q\n> r ([p. 1](carrel://k/main/\(id))) ^\(id)",
            "> q r\n> ([p.\n> 1](carrel://k/main/\(id)))\n> ^\(id)",
        ]
    }

    /// Hand-made in every way: blocks in any order, rewrapped quotes, missing blank lines, headings, open fences.
    mutating func note() -> String {
        var all = Bool.random(using: &self) ? ["---", "status: done", "---"] : []
        all += loose(6)
        for id in ["h1", "h3", "h4", "h5"].shuffled(using: &self) where Bool.random(using: &self) {
            all += (quotes(id).randomElement(using: &self) ?? "").components(separatedBy: "\n") + loose(6)
        }
        let ending = Bool.random(using: &self) ? "\n" : "\r\n"
        return all.joined(separator: ending) + (Bool.random(using: &self) ? ending : "")
    }

    /// Lines around the blocks. One that is only an id would make a block of its own by chance.
    private mutating func loose(_ most: Int) -> [String] { lines(most).filter { !$0.hasPrefix("> ^") } }
}

/// What reading must give back: the lines without blank ones at either end.
private func trimmed(_ thought: String) -> String? {
    var lines = thought.split(separator: "\n", omittingEmptySubsequences: false)[...]
    func blank(_ line: Substring) -> Bool { line.utf8.allSatisfy { $0 == 32 || $0 == 9 } }
    while let line = lines.first, blank(line) { lines.removeFirst() }
    while let line = lines.last, blank(line) { lines.removeLast() }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
}

/// The lines with words on them, without their endings.
private func written(_ text: String) -> [[UInt8]] {
    text.utf8.split { $0 == 10 || $0 == 13 }.map(Array.init).filter { !$0.allSatisfy { $0 == 32 || $0 == 9 } }
}

/// The bytes that differ, as ranges in both, once the shared start and end are taken away.
private func change(from old: String, to new: String) -> (removed: String, added: String) {
    let a = Array(old.utf8), b = Array(new.utf8)
    var start = 0, end = 0
    while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
    while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
    return (String(decoding: a[start..<(a.count - end)], as: UTF8.self), String(decoding: b[start..<(b.count - end)], as: UTF8.self))
}

@Test func generatedNotesKeepEveryOtherLine() {
    let order = ["h1", "h2", "h3", "h4", "h5"]
    for seed in UInt64(0)..<1_500 {
        var random = Seeded(state: seed)
        let start = random.note()
        var n = NoteFile(text: start)
        #expect(bytes(n.text) == bytes(start), "seed \(seed)")
        let others = n.thoughts

        // h2 is never in the note, so adding it must only insert.
        let first = random.thought(), second = random.thought()
        n.set(first, h2, order)
        #expect(change(from: start, to: n.text).removed.isEmpty, "seed \(seed)")
        #expect(bytes(n.thoughts["h2"]) == bytes(trimmed(first)), "seed \(seed)")
        #expect(n.thoughts.filter { $0.key != "h2" } == others, "seed \(seed)")

        n.set(second, h2, order)
        #expect(bytes(n.thoughts["h2"]) == bytes(trimmed(second)), "seed \(seed)")
        #expect(n.thoughts.filter { $0.key != "h2" } == others, "seed \(seed)")
        n.set(nil, h2, order)
        // The heading that came with a first thought stays, at the end.
        let left = written(n.text)
        let heading = others.isEmpty && left.count > written(start).count ? [Array("## Highlights".utf8)] : []
        #expect(left == written(start) + heading, "seed \(seed)")
        #expect(n.thoughts == others, "seed \(seed)")

        // A block the user has edited by hand: the lines that go are its own and no one else's.
        guard let id = others.keys.sorted().randomElement(using: &random), let old = others[id] else { continue }
        n = NoteFile(text: start)
        n.set("Fresh", highlight(id), order)
        #expect(n.thoughts[id] == "Fresh" && n.thoughts.filter { $0.key != id } == others.filter { $0.key != id }, "seed \(seed)")
        let kept = written(start).count - written(old).count
        #expect(written(n.text).count == kept + 1, "seed \(seed)")
        let edit = change(from: start, to: n.text)
        #expect(!("\n" + edit.removed).contains("\n> q ([p"), "seed \(seed)")
        #expect(written(edit.removed).count <= written(old).count, "seed \(seed)")
        n = NoteFile(text: start)
        let quote = random.quotes(id).first { form in
            ("\n" + start.replacingOccurrences(of: "\r\n", with: "\n")).contains("\n" + form)
        }
        n.set(nil, highlight(id, text: quote?.hasPrefix("> q (") == true ? "q" : "q r"), order)
        let quoteLines = quote?.split(separator: "\n").count ?? 0
        #expect(n.thoughts[id] == nil && written(n.text).count == kept - quoteLines, "seed \(seed)")
        // At most a blank line is added, to keep two quotes apart.
        #expect(written(change(from: start, to: n.text).added).isEmpty, "seed \(seed)")
    }
}

@Test func generatedRemovalsKeepEveryMarkedWord() {
    let passage = ["a", "long", "passage,", "a", "95%", "long", "study."]
    let brackets = [("([", "p.", ")"), ("[", "p.", ""), ("(see [", "p.", ")"), ("( [", "p.", " )"), ("([", "Appendix, p.", ")")]
    for seed in UInt64(0)..<3_000 {
        var random = Seeded(state: seed)
        var count = 0
        /// Now and then a word of the user's own.
        func mark(_ random: inout Seeded) -> [String] {
            guard Int.random(in: 0..<8, using: &random) == 0 else { return [] }
            count += 1
            return ["MARK\(count)x"]
        }
        let above = mark(&random)
        var words = [passage[0]]
        for word in passage.dropFirst() { words += mark(&random) + [word] }
        let isEdited = words.count > passage.count
        let around = brackets.randomElement(using: &random) ?? brackets[0]
        // `MARK1x, p.` or `Appendix MARK1x, p.`, and `p. MARK1x 3`.
        let front = mark(&random).map { around.1 == "p." ? "\($0), p." : "Appendix \($0), p." }
        let inside = mark(&random)
        let page = [front.first ?? around.1] + inside + ["3](carrel://k/main/h3)" + around.2]
        let isLabelEdited = !front.isEmpty || !inside.isEmpty
        let before = mark(&random), after = mark(&random)
        var tokens = above + words + before + [around.0 + page[0]] + page.dropFirst() + after + ["^h3"]
        if Bool.random(using: &random) { tokens = tokens.flatMap { $0.components(separatedBy: " ") } }
        var quote = "> "
        for (place, token) in tokens.enumerated() {
            if place > 0 { quote += Int.random(in: 0..<4, using: &random) == 0 ? "\n> " : " " }
            quote += token
        }
        let head = "> q ([p. 1](carrel://k/main/h1)) ^h1" + (Bool.random(using: &random) ? "\n\nFirst\n\n" : "\n")
        let tail = "\n\nThird\n" + (Bool.random(using: &random) ? "\n" : "") + "> q ([p. 4](carrel://k/main/h4)) ^h4\n\nFourth"
        let ending = Bool.random(using: &random) ? "\n" : "\r\n"
        var n = NoteFile(text: (head + quote + tail).replacingOccurrences(of: "\n", with: ending))
        n.set(nil, highlight("h3", text: passage.joined(separator: " ")), ["h1", "h3", "h4"], partLabel: "Appendix")
        let text = n.text.replacingOccurrences(of: "\r\n", with: "\n")

        #expect(!text.contains("^h3") && !text.contains("main/h3") && !text.contains("Third"), "seed \(seed)")
        #expect(text.hasPrefix(head.hasSuffix("\n\n") ? head : String(head.dropLast())), "seed \(seed)")
        #expect(text.hasSuffix("\n> q ([p. 4](carrel://k/main/h4)) ^h4\n\nFourth") && n.thoughts["h4"] == "Fourth", "seed \(seed)")
        #expect((1..<(count + 1)).allSatisfy { text.contains("MARK\($0)x") }, "seed \(seed)")
        guard !isLabelEdited else { continue }
        let middle = text.dropFirst(head.count).components(separatedBy: "> q ([p. 4]")[0]
        let left = middle.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let see = around.0.contains("see") ? ["see"] : []
        let kept = isEdited ? words.map { $0.filter { $0.isLetter || $0.isNumber } } : []
        #expect(left == above + kept + before + see + after, "seed \(seed)")
    }
}

@Test func generatedYAMLEditsTouchOnlyOwnFields() {
    for seed in UInt64(0)..<500 {
        var random = Seeded(state: seed)
        let mine = ["status: done", "tags:", "  - a", "  - b", "# note to self", "", "abstract: |", "  title: x", "", "  - y"]
        let own = ["title: Old", "year: 1999", "groups: [x]", "doi: '10.1/x'", "citekey: \"@k\""].shuffled(using: &random)
        let chosen = own.prefix(Int.random(in: 0...5, using: &random))
        let body = random.lines(6).joined(separator: "\n")
        var n = NoteFile(text: (["---"] + chosen + mine + ["---", ""]).joined(separator: "\n") + body)
        let groups = Array(["Aim 2", "x", "a: b"].shuffled(using: &random).prefix(Int.random(in: 0...3, using: &random)))
        n.setFields(from: reference(), groups: groups)
        #expect(n.yamlProblem == nil && n.groups == groups, "seed \(seed)")
        #expect(n.text.contains("\n" + mine.joined(separator: "\n") + "\n"), "seed \(seed)")
        #expect(n.text.hasSuffix("---\n" + body), "seed \(seed)")
        for line in ["title: \"Future of the human climate niche\"", "year: 2020", "citekey: \"@xu2020future\""] {
            #expect(n.text.components(separatedBy: "\n" + line + "\n").count == 2, "seed \(seed)")
        }
    }
}
