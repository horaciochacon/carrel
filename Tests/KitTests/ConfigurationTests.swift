import Foundation
import Testing

@testable import Kit

private let width = Setting("reader.width", oneOf: ["full": 1, "comfortable": 2], about: "How wide.")
private let limit = Setting("downloads.most-mb", 200, in: 0...1000, about: "How much.")
private let automatic = Setting("downloads.automatic", true, about: "Whether.")
private let settings = [AnySetting(width), AnySetting(limit), AnySetting(automatic)]

private func read(_ text: String) -> Configuration { Configuration(text, settings: settings) }

@Test func whatIsLeftOutStaysAsUsual() {
    for text in ["", "# nothing\n\n[reader]\n", "[reader]\n# width = \"comfortable\""] {
        let own = read(text)
        #expect(own[width] == 1 && own[limit] == 200 && own[automatic] && own.problems.isEmpty)
    }
}

@Test func settingsAreRead() {
    let own = read("downloads.automatic = false\n[ reader ] # mine\nwidth='Comfortable'# yes\n[\"downloads\"]\nmost-mb = 1_000")
    #expect(own[width] == 2 && own[limit] == 1000 && !own[automatic])
    #expect(own.problems.isEmpty, "\(own.problems)")
}

/// The line with the slip is named, and the others still count.
@Test(arguments: [
    ("width = \"wide\"", "\"full\" or \"comfortable\""), ("width = full", "quotes"), ("width = 3", "comfortable"),
    ("width = \"full", "closing"),
    ("width", "="), ("width =", "nothing"), ("widht = \"full\"", "width"), ("width = \"full\" x", "x is left"), ("width = [1]", "lists"),
    ("<C-d> = 1", "quotes"), ("width = \"\\q\"", "\\"), ("width = \"\"\"", "one line"), ("width = \"\\ud800\"", "code"),
    ("width. = 1", "name"),
])
func everySlipNamesItsLine(_ line: String, _ word: String) {
    let own = read("[reader]\n\(line)\n[downloads]\nmost-mb = 7")
    #expect(own.problems.map(\.line) == [2])
    #expect(own.problems.first?.description.hasPrefix("Settings, line 2: ") == true)
    #expect(own.problems.first?.description.contains(word) == true, "\(own.problems)")
    #expect(own[width] == 1 && own[limit] == 7)
}

@Test func numbersKeepToTheirRange() {
    for text in ["-1", "1001", "2.5", "1__0", "_1", "1_", "99999999999999999999999", "true", "nan", "+", "-"] {
        let own = read("downloads.most-mb = \(text)")
        #expect(own[limit] == 200 && own.problems.count == 1, "\(text)")
    }
    #expect(read("downloads.most-mb = +5")[limit] == 5)
}

@Test func aTableThatCannotBeReadIsNotTheOneBefore() {
    let own = read("[downloads]\n[reader\nmost-mb = 7\n[raeder]\nwidth = 1\nheight = 2")
    #expect(own[limit] == 200)
    // An unknown table is named once.
    #expect(own.problems.map(\.line) == [2, 5])
    #expect(own.problems.last?.description.contains("[reader], [downloads], [keys]") == true)
}

@Test func theLastOfTwoIsUsed() {
    let own = read("[reader]\nwidth = \"full\"\nwidth = \"comfortable\"")
    #expect(own[width] == 2 && own.problems.map(\.line) == [3])
}

@Test func textsAreReadAsTheyAreWritten() {
    for text in ["\\", "\"", "a'b\"c", "é", "\\n", "'"] {
        #expect(
            TOML.read("\(TOML.quoted(text)) = \(TOML.quoted(text))").entries == [TOML.Entry(path: [text], value: .text(text), line: 1)],
            "\(text)")
    }
    #expect(TOML.read(#"a = "\u00e9\t\\\"""#).entries.first?.value == .text("é\t\\\""))
    #expect(TOML.read("a = -1.5e3").entries.first?.value == .number(-1500))
}

@Test func tagsChangeTheUsualOnesAndAddOthers() {
    #expect(read("").tags == TagKind.standard)
    let own = read(
        """
        [tags.use]
        values = ["methods", 'framing',]  # mine
        [tags.region]
        values = ["Peru"]
        colour = "Blue"
        one = true
        [tags.status]
        hide = true
        """)
    #expect(own.problems.isEmpty, "\(own.problems)")
    #expect(own.tags.map(\.name) == ["use", "topic", "region"])
    #expect(own.tags[0].values == ["methods", "framing"] && own.tags[0].title == "Use in my paper" && own.tags[0].colour == .violet)
    #expect(own.tags[2] == TagKind(name: "region", title: "Region", values: ["Peru"], colour: .blue, isSingle: true))
}

@Test(arguments: [
    ("[tags]\nuse = \"x\"", "table"), ("[tags.title]\none = true", "already"), ("[tags.Use]\none = true", "small letters"),
    ("[tags.use]\nvalues = \"x\"", "list"), ("[tags.use]\nvalues = [\"a\" \"b\"]", "comma"), ("[tags.use]\nvalues = [\"a\",", "]"),
    ("[tags.use]\nvalues = [\" \"]", "words"), ("[tags.use]\ncolour = \"mauve\"", "violet"), ("[tags.use]\nsize = 1", "values, colour"),
    ("[tags.use]\none = 1", "true or false"),
])
func slipsInTagsAreNamed(_ text: String, _ word: String) {
    let own = read(text)
    #expect(own.problems.map(\.line) == [2] && own.problems[0].description.contains(word), "\(own.problems)")
    #expect(own.tags == TagKind.standard)
}
