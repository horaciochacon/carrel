import Library
import Testing

@testable import Sources

@Test func typedNamesAreReadAsPeopleWriteThem() {
    func authors(_ text: String) -> String? {
        TypedDetails(title: "Heat", authors: text).reference(doi: nil, used: []).fields["author"]
    }
    #expect(authors("Xu, Chi; Kohler, Tim") == "Xu, Chi and Kohler, Tim")
    #expect(authors("Chi Xu and Tim Kohler") == "Xu, Chi and Kohler, Tim")
    #expect(authors("Chi Xu, Tim Kohler, Ana van der Berg") == "Xu, Chi and Kohler, Tim and van der Berg, Ana")
    #expect(authors("García Márquez, Gabriel José;") == "García Márquez, Gabriel José")
    #expect(authors("{World Bank & Co}; Xu") == #"{World Bank \& Co} and {Xu}"#)
    #expect(authors("Xu, Chi et al.") == "Xu, Chi and others")
    #expect(authors("Xu, Chi; et al.") == "Xu, Chi and others")
    #expect(authors(" ; ") == nil)
}

@Test(arguments: [
    // Never split inside braces.
    ("{Institute for Health Metrics and Evaluation}", "{Institute for Health Metrics and Evaluation}"),
    ("{Food, Water and Air; a Group} and Chi Xu", "{Food, Water and Air; a Group} and Xu, Chi"),
    ("{World Bank}, Chi Xu", "{World Bank} and Xu, Chi"),
    // Capitals at the end are initials.
    ("Xu C, Kohler T, Lenton T", "Xu, C. and Kohler, T. and Lenton, T."),
    ("Xu C, Kohler TA, et al.", "Xu, C. and Kohler, T. A. and others"),
    ("Xu C", "Xu, C."),
    ("van der Berg AB; Lenton J-P", "van der Berg, A. B. and Lenton, J.-P."),
    ("Kohler T.A.; Xu C.", "Kohler, T.A. and Xu, C."),
    // As the APA style has it.
    ("Xu, C., Kohler, T. A., & Lenton, T.", "Xu, C. and Kohler, T. A. and Lenton, T."),
    // Given names first.
    ("Chi Xu, Tim Kohler", "Xu, Chi and Kohler, Tim"),
    ("Chi Xu, Tim Kohler, and Ana van der Berg", "Xu, Chi and Kohler, Tim and van der Berg, Ana"),
    ("T. A. Kohler and Chi Xu", "Kohler, T. A. and Xu, Chi"),
    // Family names first.
    ("García Márquez, Gabriel José and Xu, Chi", "García Márquez, Gabriel José and Xu, Chi"),
    ("van der Berg, Ana Maria", "van der Berg, Ana Maria"),
    ("Xu, Kohler, Lenton", "{Xu} and {Kohler} and {Lenton}"),
    ("King, Jr., Martin; Smith III, John", "King, Jr., Martin and Smith, III, John"),
    ("Martin King Jr.", "King, Jr., Martin"),
]) func usualWaysOfTypingAuthors(typed: String, meant: String) {
    #expect(TypedDetails(title: "Heat", authors: typed).reference(doi: nil, used: []).fields["author"] == meant)
}

@Test func namesOfAFoundReferenceStayAsTheyAre() {
    for author in [
        "García Márquez, Gabriel José", "{Institute for Health Metrics and Evaluation}", "{Food; Water and Air}", "Xu, C.",
        "King, Jr, Martin",
        #"M{\"u}ller, J{\"o}rg and {World Health Organization}"#, "Ng, A",
    ] {
        let found = Reference(type: "article", key: "it2020heat", fields: ["author": author, "title": "{Heat}", "date": "2020"])
        let before = TypedDetails(found)
        #expect(before.changing(found, from: before, used: []) == found)
        // Another title makes another key, which still begins with the first author's name.
        var after = before
        after.title = "Rain"
        let changed = after.changing(found, from: before, used: [])
        #expect(changed.fields["author"] == author)
        let name = CitationKey.make(
            family: found.authors[0], isOrganisation: author.hasPrefix("{"), year: 2020, title: "Rain", used: [])
        #expect(changed.key == name)
        #expect(after.readNames(from: before) == found.authors)
    }
}

@Test func typedDetailsMakeAReference() throws {
    let made = TypedDetails(title: "Heat & cities 100%", authors: "Xu, Chi", year: "2020").reference(doi: "10.1000/a", used: ["xu2020heat"])
    #expect(made.key == "xu2020heatcities" && made.type == "misc")
    #expect(made.fields["title"] == #"{Heat \& cities 100\%}"# && made.fields["date"] == "2020" && made.doi == "10.1000/a")
    #expect(made.title == "Heat & cities 100%" && made.year == 2020)
    // What goes into the library has to be readable there.
    let odd = TypedDetails(title: #"A } brace \"#, authors: "O{Neil, A").reference(doi: nil, used: [])
    #expect(try BibTeX.parse(BibTeX.format(odd)).first?.key == odd.key)
}

@Test func onlyWhatWasChangedIsWrittenAnew() {
    let found = Reference(
        type: "article", key: "xu2020future",
        fields: [
            "author": #"Xu, Chi and {World Bank} and others"#, "title": #"{Future \emph{niche}}"#, "date": "2020-05-03",
            "journaltitle": "PNAS",
        ])
    let before = TypedDetails(found)
    #expect(before == TypedDetails(title: "Future niche", authors: "Xu, Chi; {World Bank}; et al.", year: "2020"))
    #expect(before.changing(found, from: before, used: []) == found)
    // Only the key has to give way when it is taken, whatever its capitals.
    let taken = before.changing(found, from: before, used: ["XU2020future"])
    #expect(taken.key == "xu2020futureniche" && taken.fields == found.fields)

    var after = before
    after.year = "2021"
    let changed = after.changing(found, from: before, used: [])
    #expect(changed.fields["date"] == "2021" && changed.key == "xu2021future")
    #expect(changed.fields["title"] == found.fields["title"] && changed.fields["author"] == found.fields["author"])
    // Names as they were on show give the same names back.
    after = before
    after.authors = "Xu, Chi; {World Bank}"
    #expect(after.changing(found, from: before, used: []).fields["author"] == "Xu, Chi and {World Bank}")
}

/// The name came as "Family, Given", and one letter less in it does not make two people of it.
@Test(arguments: [
    ("García Márquez, Gabriel José", "García Márquez, Gabriel J.", ["García Márquez"]),
    ("García Márquez, Gabriel José", "Garcia Marquez, Gabriel José", ["Garcia Marquez"]),
    ("Xu, Chi; García Márquez, Gabriel José", "García Márquez, Gabriel J.", ["García Márquez"]),
    // Typed anew, it is read as anything else that is typed.
    ("García Márquez, Gabriel José", "Chi Xu, Tim Kohler", ["Xu", "Kohler"]),
    ("García Márquez, Gabriel José", "Chi Xu and Tim Kohler", ["Xu", "Kohler"]),
])
func anEditedNameIsStillOnePerson(found: String, edited: String, families: [String]) {
    let before = TypedDetails(title: "Rain", authors: found, year: "2020")
    var after = before
    after.authors = edited
    #expect(after.readNames(from: before) == families)
    let reference = Reference(
        type: "article", key: "old2020rain", fields: ["author": found.replacing("; ", with: " and "), "title": "Rain", "date": "2020"])
    let changed = after.changing(reference, from: before, used: [])
    #expect(changed.authors == families)
    #expect(changed.key == CitationKey.make(family: families[0], isOrganisation: false, year: 2020, title: "Rain", used: []))
}
