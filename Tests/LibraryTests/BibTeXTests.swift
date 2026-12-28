import Foundation
import Testing

@testable import Library

private func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "bib", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

private func one(_ text: String) throws -> Reference {
    let all = try BibTeX.parse(text)
    try #require(all.count == 1)
    return all[0]
}

private func failure(_ text: String) -> BibError? {
    do throws(BibError) {
        _ = try BibTeX.parse(text)
        return nil
    } catch {
        return error
    }
}

@Test func readsAnEntry() throws {
    let r = try BibTeX.parse(
        "@article{xu2020future,\n author = {Xu, Chi and Kohler, Timothy A. and Lenton, Tim},\n title = {{Future of the human climate niche}},\n date = {2020-05-04},\n doi = {10.1073/pnas.1910114117},\n}"
    )[0]
    #expect(r.type == "article")
    #expect(r.key == "xu2020future" && r.title == "Future of the human climate niche" && r.year == 2020)
    #expect(r.authors == ["Xu", "Kohler", "Lenton"] && r.shortAuthors == "Xu et al.")
    #expect(r.doi == "10.1073/pnas.1910114117")
}

@Test func plainTextUndoesTeX() throws {
    let r = try BibTeX.parse(
        #"@report{a, author = {{World Health Organization}}, title = {{Coverage of 95\% \& caf{\'e}s}}, date = {2014}}"#)[0]
    #expect(r.title == "Coverage of 95% & cafés" && r.shortAuthors == "World Health Organization")
}

@Test(arguments: [
    (#"P{\"o}rtner"#, "Pörtner"),
    (#"Col\'{o}n-Gonz\'alez"#, "Colón-González"),
    (#"Fran\c{c}ois \v{S}imko"#, "François Šimko"),
    (#"{\O}stby and S{\o}rensen"#, "Østby and Sørensen"),
    (#"Stra\ss{}e na\"{\i}ve"#, "Straße naïve"),
    (#"pages 1--2 --- a \emph{new}~view"#, "pages 1–2 — a new view"),
    (##"CO$_2$ and \textit{Aedes} \{sic\} \_ \# \$"##, "CO_2 and Aedes {sic} _ # $"),
    ("``quoted''  over\r\n  two lines", "“quoted” over two lines"),
    ("95% left unescaped", "95% left unescaped"),
    ("'Low-income' areas, 1-2", "'Low-income' areas, 1-2"),
    (" a  b---c ''d ", "a b—c ”d"),
])
func texBecomesPlainText(tex: String, plain: String) {
    #expect(Reference(type: "misc", key: "k", fields: ["title": tex]).title == plain)
}

@Test(arguments: [
    ("Hossain Shubho, Md. and Islam, A.", ["Hossain Shubho", "Islam"], "Hossain Shubho & Islam"),
    ("Chi Xu", ["Xu"], "Xu"),
    ("Ludwig van Beethoven and Smith, Jr, John", ["van Beethoven", "Smith"], "van Beethoven & Smith"),
    ("{Barnes and Noble}", ["Barnes and Noble"], "Barnes and Noble"),
    ("Jones, B. and others", ["Jones"], "Jones et al."),
    ("Anderson, A.\n   AND Bland, B.", ["Anderson", "Bland"], "Anderson & Bland"),
    ("", [], ""),
])
func authorNames(field: String, families: [String], short: String) {
    let r = Reference(type: "misc", key: "k", fields: ["author": field])
    #expect(r.authors == families)
    #expect(r.shortAuthors == short)
}

@Test func editorsStandInForMissingAuthors() {
    let r = Reference(type: "book", key: "k", fields: ["editor": "Roberts, D. C."])
    #expect(r.authors == ["Roberts"])
}

@Test func yearAndDOI() {
    func reference(_ fields: [String: String]) -> Reference { Reference(type: "misc", key: "k", fields: fields) }
    #expect(reference(["year": "1998"]).year == 1998)
    #expect(reference(["date": "2014/2015"]).year == 2014)
    #expect(reference(["date": "n.d."]).year == nil && reference([:]).year == nil)
    #expect(reference(["doi": #"10.1000/a\_b--c"#]).doi == "10.1000/a_b--c")
    #expect(reference(["doi": " "]).doi == nil && reference([:]).doi == nil)
    #expect(reference([:]).title == "")
}

@Test func valuesAreKeptExactly() throws {
    let entries = try BibTeX.parse(fixture("edge"))
    #expect(
        entries.map(\.key) == [
            "a1plain", "a2braced", "a3pct", "a3pctesc", "a4url", "a4urlesc", "a5chap", "a6note", "a7alias", "a8series",
        ])
    let byKey = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0.fields) })
    #expect(byKey["a3pct"]?["title"] == "{Coverage of 95% of the world population: a test}")
    #expect(byKey["a3pctesc"]?["title"] == #"{Coverage of 95\% of the world population: a test}"#)
    #expect(byKey["a4url"]?["url"] == "https://example.org/data/My%20File%20v2.zip?x=1&y=2#frag")
    #expect(byKey["a5chap"]?["editor"] == #"P{\"o}rtner, H.-O. and Roberts, D. C."#)
    #expect(byKey["a6note"]?["annotation"] == #"Shows the 38% gap; "quoted" words & an ampersand_underscore"#)
}

@Test func formatIsAsExpected() throws {
    let entries = try BibTeX.parse(fixture("edge"))
    let expected = try fixture("edge.formatted")
    #expect(entries.map(BibTeX.format).joined(separator: "\n") == expected)
}

@Test func unknownFieldsFollowByName() {
    let r = Reference(type: "misc", key: "k", fields: ["zeta": "z", "title": "t", "alpha": "a"])
    #expect(BibTeX.format(r) == "@misc{k,\n  title = {t},\n  alpha = {a},\n  zeta  = {z},\n}\n")
}

@Test func formatThenParseIsStable() throws {
    let entries = try BibTeX.parse(fixture("edge"))
    #expect(!entries.isEmpty)
    for e in entries {
        #expect(try BibTeX.parse(BibTeX.format(e)) == [e])
    }
}

@Test func readsTheOtherSyntax() throws {
    let text = """
        % a comment with @article{no,
        @comment{ignored, {nested}}
        @string{erl = "Environmental Research Letters"}
        @preamble{ "x" }
        @Article(Key1,
          Title = "A {"}quoted{"} title", % trailing comment
          date = 2020,
          note = "one" # " two",
        )
        """
    let r = try one(text)
    #expect(r.type == "article" && r.key == "Key1")
    #expect(r.fields == ["title": #"A {"}quoted{"} title"#, "date": "2020", "note": "one two"])
    #expect(try BibTeX.parse(BibTeX.format(r)) == [r])
}

@Test func windowsLineEndingsRead() throws {
    let r = try one("% note\r\n@article{a,\r\n  title = {x},\r\n  date = {2020},\r\n}\r\n")
    #expect(r.fields == ["title": "x", "date": "2020"])
}

@Test func nothingToReadIsNotAnError() throws {
    #expect(try BibTeX.parse("").isEmpty)
    #expect(try BibTeX.parse("just notes\n").isEmpty)
}

@Test func missingCommaNamesTheLine() {
    #expect(throws: BibError.self) { try BibTeX.parse("@article{a,\n title = {x}\n date = {2020}\n}") }
    let error = failure("@article{a,\n title = {x}\n date = {2020}\n}")
    #expect(error?.line == 3)
    #expect(error?.message == "entry 'a': a comma is missing before date")
}

@Test func unclosedEntryNamesWhereItStarts() {
    let error = failure("\n@article{a,\n title = {x,\n}\n@article{b,\n title = {y},\n}\n")
    #expect(error?.line == 2)
    #expect(error?.message.contains("entry 'a' does not close") == true)
}

@Test(arguments: [
    "@article{a, title = {x}",
    "@article{a, title {x}}",
    "@article{, title = {x}}",
    "@article{a, title = }",
    "@article{a, title = \"x}",
    "@article{a, title = \"x}{y\"}",
    "@article{a, = {x}}",
    "@article a",
    "@ {a}",
    "@comment{never",
])
func brokenInputThrows(text: String) {
    #expect(failure(text) != nil)
}

@Test func repeatedFieldIsAnError() {
    let error = failure("@article{a,\n note = {first},\n Note = {second},\n}")
    #expect(error == BibError(line: 3, message: "entry 'a': field 'note' appears twice"))
}

@Test func stringMacrosAreExpanded() throws {
    let text = """
        @STRING{ERL = "Env Res Lett"}
        @string(long = {The } # erl)
        @article{a,
          shortjournal = erl,
          journaltitle = Long # ", " # {part } # 2,
        }
        """
    let r = try one(text)
    #expect(r.fields == ["shortjournal": "Env Res Lett", "journaltitle": "The Env Res Lett, part 2"])
    #expect(try BibTeX.parse(BibTeX.format(r)) == [r])
}

@Test func bareMonthsStayBare() throws {
    let r = try one("@string{when = mar}\n@misc{a, month = jan, addendum = when, note = {may}, date = 2020}")
    #expect(r.fields == ["month": "jan", "addendum": "mar", "note": "may", "date": "2020"])
    let written = BibTeX.format(r)
    #expect(written.contains("month    = jan,"))
    #expect(written.contains("addendum = mar,"))
    #expect(written.contains("note     = {may},"))
    #expect(try BibTeX.parse(written) == [r])
}

@Test func changedMonthValueIsBraced() throws {
    var r = try one("@misc{a, month = jan}")
    r.fields["month"] = "1"
    #expect(BibTeX.format(r) == "@misc{a,\n  month = {1},\n}\n")
}

@Test func aStringMayRedefineAMonth() throws {
    let r = try one("@string{jan = {January issue}}\n@misc{a, note = jan}")
    #expect(r.fields["note"] == "January issue" && r.bareMonths.isEmpty)
}

@Test(arguments: [
    ("@article{a,\n journaltitle = erl,\n}", 2, "undefined string 'erl'"),
    ("@article{a,\n title = {x} # nope,\n}", 2, "undefined string 'nope'"),
    ("@article{a, note = erl}\n@string{erl = {late}}", 1, "undefined string 'erl'"),
    ("@misc{a,\n\n month = jan # {~1},\n}", 3, "month 'jan' cannot be joined with '#'"),
])
func wordsThatCannotBeKeptAreErrors(text: String, line: Int, message: String) {
    let error = failure(text)
    #expect(error?.line == line)
    #expect(error?.message == message)
}

@Test func nonBreakingSpaceSeparatesTokens() throws {
    let s = "\u{A0}"
    let text = "@\(s)article\(s){\(s)k\(s),\(s)title\(s)=\(s){a\(s)b}\(s),\(s)year\(s)=\(s)2020\(s)#\(s){a}\(s)}"
    let r = try one(text)
    #expect(r.type == "article" && r.key == "k")
    #expect(r.fields == ["title": "a\(s)b", "year": "2020a"])
}

@Test(arguments: [
    (#"$\alpha$-diversity and $\Delta$T"#, "α-diversity and ΔT"),
    (#"\beta \gamma \omega \Omega \mu \varepsilon"#, "β γ ω Ω μ ε"),
    (#"$5 \times 10^3 \pm 2$"#, "5 × 10^3 ± 2"),
    (#"$x \leq 1 \geq y \le z \ge w$"#, "x ≤ 1 ≥ y ≤ z ≥ w"),
    (#"a \textbraceleft{}b\textbraceright{} c\textbackslash{}d"#, #"a {b} c\d"#),
])
func greekAndMathsShow(tex: String, plain: String) {
    #expect(Reference(type: "misc", key: "k", fields: ["title": tex]).title == plain)
}
