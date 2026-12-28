import Foundation
import Library
import Testing

@testable import Sources

private func reference(_ json: String, used: Set<String> = []) throws -> Reference {
    try Normalise.reference(csl: Data(json.utf8), used: used)
}

/// A file that failed to load would otherwise just be a test that never runs.
@Test func everyFixtureLoads() throws {
    let files = try #require(Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Fixtures"))
    #expect(Fixture.all.count == files.count && files.count > 20)
}

@Test(arguments: Fixture.all) func recordsBecomeTheExpectedEntry(_ f: Fixture) throws {
    #expect(try Normalise.reference(csl: f.csl, used: []) == f.expected)
}

@Test(arguments: Fixture.all) func entriesReadBackAsWritten(_ f: Fixture) throws {
    let made = try Normalise.reference(csl: f.csl, used: [])
    #expect(try BibTeX.parse(BibTeX.format(made)) == [made])
}

@Test func keyRules() {
    #expect(
        CitationKey.make(family: "Colón-González", isOrganisation: false, year: 2021, title: "Projecting the risk", used: [])
            == "colongonzalez2021projecting")
    #expect(
        CitationKey.make(
            family: "Xu", isOrganisation: false, year: 2020, title: "Future of the human climate niche", used: ["xu2020future"])
            == "xu2020futurehuman")
}

@Test(arguments: [
    ("United Nations UNFPA", true, "unfpa2000study"),
    ("World Health Organization", true, "world2000study"),
    ("World Health Organization", false, "worldhealthorganization2000study"),
    ("", false, "anon2000study"),
    ("李", false, "anon2000study"),
])
func keyNames(family: String, isOrganisation: Bool, key: String) {
    #expect(CitationKey.make(family: family, isOrganisation: isOrganisation, year: 2000, title: "A <i>study</i>", used: []) == key)
}

@Test func keysRunOutOfWords() {
    let made = CitationKey.make(
        family: "Xu", isOrganisation: false, year: nil, title: "On a 3D x map",
        used: ["xundmap", "xundmapx"])
    #expect(made == "xundmapxx")
    // Keys name folders, where case does not tell two apart.
    #expect(CitationKey.make(family: "Xu", isOrganisation: false, year: 2000, title: "", used: ["Xu2000Untitled"]) == "xu2000untitledx")
}

@Test func emptyDatePartsMeanNoDate() throws {
    #expect(try reference(#"{"issued":{"date-parts":[null]},"published-print":{"date-parts":[[]]}}"#).fields["date"] == nil)
}

@Test func aNullInAListIsAbsent() throws {
    let bare = #"{"type":"journal-article","title":"Heat","DOI":"10.1000/x""#
    let nulls = #","container-title":[null],"container-title-short":[null],"collection-title":[null],"ISBN":[null]}"#
    #expect(try reference(bare + nulls) == reference(bare + "}"))
    #expect(try reference(bare + #","container-title":[null,"Cities"]}"#).fields["journaltitle"] == "Cities")
}

@Test func usedKeysReachTheReference() throws {
    let r = try reference(
        #"{"type":"journal-article","title":"Human climate","author":[{"family":"Xu"}],"issued":{"date-parts":[[2020]]}}"#,
        used: ["xu2020human"])
    #expect(r.key == "xu2020humanclimate")
}

@Test(arguments: [
    "<!DOCTYPE html>", "[1]", #"{"title":5}"#, #"{"title":[null]}"#, #"{"author":"Xu"}"#,
    #"{"author":[1]}"#, #"{"author":[{"family":7}]}"#, #"{"DOI":7}"#, #"{"page":7}"#,
    #"{"issued":7}"#, #"{"issued":{"date-parts":7}}"#, #"{"issued":{"date-parts":[["soon"]]}}"#,
    #"{"publisher":["a"]}"#, #"{"update-to":[1]}"#,
])
func malformedRecordsThrow(json: String) {
    #expect(throws: RegistryError.unreadable) { try reference(json) }
}

@Test(arguments: [
    #"{"title":"An open { brace"}"#,
    #"{"title":"A } closed {one"}"#,
    #"{"title":"<i>unclosed italics"}"#,
    #"{"title":"stray</sub> close"}"#,
    #"{"author":[{"family":"Smi}th","given":"A{"}],"editor":[{"literal":"Group \\"}]}"#,
    #"{"author":[{"family":"Sm\\}ith","given":"J\\"}]}"#,
    #"{"URL":"https://example.org/{x","ISBN":"}","volume":"{","publisher":"}}","container-title":"{"}"#,
])
func unbalancedValuesStayReadable(json: String) throws {
    let made = try reference(json)
    let text = BibTeX.format(made)
    #expect(try BibTeX.parse(text) == [made])
    // BibTeX itself counts every brace, escaped or not.
    var depth = 0
    for character in text {
        if character == "{" { depth += 1 }
        if character == "}" { depth -= 1 }
        #expect(depth >= 0)
    }
    #expect(depth == 0)
}

@Test func unbalancedValuesKeepTheirWords() throws {
    #expect(try reference(#"{"title":"An open { brace {kept}"}"#).title == "An open { brace kept")
    #expect(try reference(#"{"title":"<i>unclosed italics"}"#).title == "unclosed italics")
    #expect(try reference(#"{"URL":"https://example.org/{x}}"}"#).fields["url"] == "https://example.org/{x}%7D")
}

/// Expected values are what Python's `html.unescape` gives.
@Test(arguments: [
    ("&amp;lt; &lt;b&gt; &apos;", "&lt; <b> '"),
    ("&amp &ltx &copy2020 R&D &regional", "& <x ©2020 R&D ®ional"),
    ("&#65;&#x42&#150;&#129;&#0;&#xD800;&#99999999999;&#1;|", "AB–\u{81}\u{FFFD}\u{FFFD}\u{FFFD}|"),
    ("&nbsp;&eacute;&yuml;&Alpha;&Omega;&sigma;&sigmaf;&omega;", "\u{A0}éÿΑΩσςω"),
    ("&unknown; & &; a&#;b", "&unknown; & &; a&#;b"),
])
func entitiesAreReadAsPythonReadsThem(text: String, plain: String) {
    #expect(HTMLEntities.unescape(text).unicodeScalars.elementsEqual(plain.unicodeScalars))
}
