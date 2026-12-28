import Testing

@testable import Sources

private let prose = "The cities of the region have grown faster than the models of their climate allow for, as we show below."

private func own(_ pages: String..., properties: [String] = [], links: [String] = []) -> String? {
    OwnDOI.find(
        in: PDFReading(
            properties: properties,
            pages: pages.enumerated().map {
                PDFReading.Page(text: $0.element, links: $0.offset == 0 ? links : [])
            })
    ).doi
}

private func supplementTo(_ text: String, properties: [String] = []) -> String? {
    OwnDOI.find(in: PDFReading(properties: properties, pages: [PDFReading.Page(text: text)])).supplementTo
}

private func page(_ lines: String...) -> String { ([prose] + lines + [prose]).joined(separator: "\n") }

/// The ways a paper gives its own DOI.
@Test(arguments: [
    "https://doi.org/10.1000/abc.12.",
    "DOI: 10.1000/ABC.12",
    "doi:10.1000/abc.12;",
    "(doi: 10.1000/abc.12)",
    "Article DOI: http://dx.doi.org/10.1000/abc.12",
    "Digital Object Identifier 10.1000/abc.12",
    "DOI:\n10.1000/abc.12",
    "Lancet 2020; 395: 101–12 https://doi.org/10.1000/abc.12",
    "Journal of Heat | Vol. 4, No. 2, pp. 1–10 | doi:10.1000/abc.12",
    "Cite this article: Xu C, Lee A (2020) Future heat. J Heat 12: 3–9. doi:10.1000/abc.12",
    "Author manuscript; available in PMC 2021.\nPublished in final edited form as:\nJ Heat. 2020 May 4; 12(3): 3–9. doi:10.1000/abc.12.",
    "https://doi.org/10.1000/abc.12\u{2020}",
    "https://doi.org/10.1000/abc.12/-/DCSupplemental",
])
func aPaperNamesItself(line: String) {
    #expect(own(page(line)) == "10.1000/abc.12")
}

/// DOIs of other works, with nothing on the page that is the paper's.
@Test(arguments: [
    "References\n1. Lee A. Rain. J Clim 2019; 12: 3–4. doi:10.1000/other.1",
    "REFERENCES\ndoi:10.1000/other.1",
    "4. Bibliography\nhttps://doi.org/10.1000/other.1",
    "Lee A, Bo C. Rain in cities. J Clim 2019; 12: 3–4. doi:10.1000/other.1",
    "1 A. Lee, Rain in cities, J. Clim. 12 (2019) 3–4, https://doi.org/10.1000/other.1",
    "Lee et al. (2019) 12: 3–4 https://doi.org/10.1000/other.1",
    "See Comment page 7\nhttps://doi.org/10.1000/other.1",
    "Correction to: Rain in cities\nhttps://doi.org/10.1000/other.1",
    "This paper refers to https://doi.org/10.1000/other.1",
    "Data are available at\nhttps://doi.org/10.1000/other.1",
    "Supplementary material\nhttps://doi.org/10.1000/other.1",
    "https://doi.org/10.5281/zenodo.1234567",
    "as was shown before (10.1000/other.1) in cities",
    "https://doi.org/10.1000/other.1\nhttps://doi.org/10.1000/other.2",
])
func anotherWorkIsNotTaken(lines: String) {
    #expect(own(page(lines)) == nil)
}

@Test func twoArticlesOnOnePageAskTheUser() {
    // The end of one article, and the next one below it.
    #expect(own(page("DOI: 10.1000/first.1", prose, "DOI: 10.1000/second.2")) == nil)
    let letters = page(
        "Read the article online\nhttp://dx.doi.org/10.1000/first.1", prose,
        "Cite this article as A. Lee, Heat (2020). DOI: 10.1000/second.2")
    #expect(own(letters) == nil)
    // Only the first one's list stands between them.
    #expect(own(page("DOI: 10.1000/first.1", "References", "Lee A. Rain. 2019.", "doi:10.1000/second.2")) == nil)
    // The file itself says which one it is.
    #expect(own(page("DOI: 10.1000/first.1", prose, "DOI: 10.1000/second.2"), properties: ["doi:10.1000/second.2"]) == "10.1000/second.2")
}

@Test func theListAndTheDataDoNotHideTheOwnDOI() {
    let text = page(
        "https://doi.org/10.1000/abc.12", prose, "Data are at https://doi.org/10.5281/zenodo.123", "References",
        "1. Lee A. Rain. doi:10.2000/other.1")
    #expect(own(text) == "10.1000/abc.12")
}

// MARK: Line breaks

@Test(arguments: [
    // A sign at the end of the line shows that it goes on.
    ("https://doi.org/10.1000/\nabc.2020.12", "10.1000/abc.2020.12"),
    ("https://doi.org/10.1000/abc-\n2020.12", "10.1000/abc-2020.12"),
    ("https://doi.org/10.1000/S0140-\nS2020(12)3", "10.1000/s0140-s2020(12)3"),
    ("https://doi.org/\n10.1000/abc.12", "10.1000/abc.12"),
    ("https://doi.org/10.\n1000/abc.12", "10.1000/abc.12"),
    ("doi: 10.1000/ abc.12", "10.1000/abc.12"),
    // The next line has more to say than this one had room for.
    ("https://doi.org/10.1000/abc.12\n2020 was the warmest year in most of the cities that we have looked at so far", "10.1000/abc.12"),
    ("https://doi.org/10.1000/abc.12.\nThe year 2020 was warm.", "10.1000/abc.12"),
])
func aBrokenDOIIsPutTogether(lines: String, doi: String) {
    #expect(own(lines) == doi)
}

@Test func aBreakThatCouldBeEitherIsNotGuessed() {
    let start = "Published online 4 May 2020 https://doi.org/10.1000/j.heat"
    let lines = start + "\n2020.1234 and more of the text up to the end of the line"
    #expect(own(lines) == nil)
    // Anything that has it whole settles it.
    #expect(own(lines, links: ["https://doi.org/10.1000/j.heat2020.1234"]) == "10.1000/j.heat2020.1234")
    #expect(own(lines, properties: ["10.1000/j.heat"]) == "10.1000/j.heat")
}

// MARK: Properties, links and pages

@Test func propertiesNameThePaper() {
    #expect(own(prose, properties: ["Heat, 12 (2020) 1-10. doi:10.1000/abc.12"]) == "10.1000/abc.12")
    #expect(
        own(page("References", "doi:10.1000/other.1"), properties: ["10.1000/abc.12", "https://doi.org/10.1000/ABC.12"]) == "10.1000/abc.12"
    )
    // Two that disagree, or one that the page contradicts.
    #expect(own(prose, properties: ["10.1000/abc.12", "10.1000/other.1"]) == nil)
    #expect(own(page("DOI: 10.1000/abc.12"), properties: ["10.1000/abc.12", "10.1000/other.1"]) == "10.1000/abc.12")
    #expect(own(page("DOI: 10.1000/abc.12"), properties: ["10.1000/other.1"]) == nil)
}

@Test func theCrossmarkButtonNamesThePaper() {
    let button = "https://crossmark.crossref.org/dialog/?doi=10.1000%2Fabc.12&domain=pdf"
    #expect(own(prose, links: [button, "https://doi.org/10.1000/other.1"]) == "10.1000/abc.12")
    // A link in the text says nothing about whose DOI it is.
    #expect(own(prose, links: ["https://doi.org/10.1000/other.1"]) == nil)
}

@Test func aLinkTellsWhereTheDOIEnds() {
    #expect(own(page("DOI: 10.1000/abc.12Published"), links: ["https://doi.org/10.1000/abc.12"]) == "10.1000/abc.12")
}

@Test func spacesAndStrangeSignsInsideADOI() {
    let whole = "https://doi.org/10.1000/s123.a4567b"
    #expect(own(page("DOI: https:/ /doi.org/10.1000/s123 .a4567b"), links: [whole]) == "10.1000/s123.a4567b")
    #expect(own(page("DOI: 10.1000/abc.12\u{FFFF}.", "\u{FFFF}lee-123")) == "10.1000/abc.12")
    #expect(own(page("DOI: 10.1000/abc.12\u{8} 9")) == "10.1000/abc.12")
    #expect(own(page("DOI: 10.1000/a bc.12")) == nil)
}

@Test func aPaperAboutADatasetIsNotTheDataset() {
    let text = page("Dataset: doi:10.2000/set.12345", prose, prose) + "\nData 2020, 5, 99; doi:10.1000/data5010099"
    #expect(own(text, properties: ["10.2000/set.12345"]) == nil)
    #expect(own(text) == "10.1000/data5010099")
}

@Test func aCoverPageIsPassedOver() {
    #expect(own("University repository", page("DOI: 10.1000/abc.12")) == "10.1000/abc.12")
}

@Test func aRunningFooterNamesThePaper() {
    let footer = "Xu C, Lee A | https://doi.org/10.1000/abc.12"
    #expect(own(page(footer), page(footer)) == "10.1000/abc.12")
}

// MARK: arXiv

@Test func theStampInTheMarginIsRead() {
    #expect(own(page("arXiv:2001.00001v2 [cs.LG] 3 Jan 2020")) == "10.48550/arxiv.2001.00001")
    #expect(own(page("arXiv:hep-th/9901001v1 4 Jan 1999")) == "10.48550/arxiv.hep-th/9901001")
    #expect(
        own(page("arXiv:2001.00001v2 [cs.LG] 3 Jan 2020", "References", "Lee A. arXiv:1901.00002, 2019")) == "10.48550/arxiv.2001.00001")
    // Only a reference to another paper.
    #expect(own(page("Lee A. Rain. arXiv:1901.00002, 2019")) == nil)
    #expect(own(page("Lee A. Rain. arXiv:1901.00002v1 [cs.LG], 2019")) == nil)
}

// MARK: Writings about another work

private let longTitle = """
    The future of heat in the growing cities of the region: a modelling study of health, water, food and
    housing in one hundred and ninety places from the beginning of the century to its very end, with
    projections for each of the scenarios that the panel has put forward and for some that it has not
    """

/// Each of these gives the DOI of the work that it is about, and not one of its own.
@Test(arguments: [
    "Supplementary appendix\nThis appendix formed part of the original submission.\nSupplement to: Xu C, Lee A. \(longTitle)\nhttps://doi.org/10.1000/other.1",
    "Supplementary Information\n\(longTitle)\nChi Xu, Ana Lee\nDOI: 10.1000/other.1",
    "Supporting Information for\n\(longTitle)\nDOI: 10.1000/other.1",
    "Heat Journal\nAppendix A. Supplementary data\n\(longTitle)\nDOI: 10.1000/other.1",
    "Author Correction: \(longTitle)\n\(prose)\nhttps://doi.org/10.1000/other.1",
    "Heat Journal\nCorrigendum to “\(longTitle)”\nDOI: 10.1000/other.1",
    "Erratum\n\(longTitle)\nDOI: 10.1000/other.1",
    "\(longTitle)\n\(prose)\n\(prose)\nDOI of original article:\nhttps://doi.org/10.1000/other.1",
    "Expression of Concern: \(longTitle)\nDOI: 10.1000/other.1",
    "Heat is here\nThis article comments on: \(longTitle) doi:10.1000/other.1",
    "Heat is here\nThis article comments on:\n\(longTitle)\ndoi:10.1000/other.1",
    "Commentary\n\(prose)\nDOI: 10.1000/other.1",
    "Editorial\nLinked research paper\ndoi:10.1000/other.1",
    "Reply to: \(longTitle)\nDOI: 10.1000/other.1",
    "Authors' reply\n\(prose)\nDOI: 10.1000/other.1",
    "Peer Review File\n\(longTitle)\nDOI: 10.1000/other.1",
    "Book Review\n\(longTitle)\nDOI: 10.1000/other.1",
    "bioRxiv preprint\n\(longTitle)\n\(prose)\nPublished version:\nhttps://doi.org/10.1000/other.1",
    "Electronic copy available at: https://ssrn.com/abstract=1\n\(longTitle)\nPublished as Heat in cities, J Heat 2020\ndoi:10.1000/other.1",
    "\(longTitle)\nRelated article\nDOI: 10.1000/other.1",
])
func aWritingAboutAnotherWorkDoesNotTakeItsDOI(text: String) {
    #expect(own(text + "\n" + prose) == nil)
}

@Test func whatTheFileSaysOfItselfCountsForACorrection() {
    let text = "Author Correction: \(longTitle)\nDOI: 10.1000/other.1\n" + prose
    #expect(own(text, properties: ["10.1000/abc.12"]) == "10.1000/abc.12")
    let button = "https://crossmark.crossref.org/dialog/?doi=10.1000/abc.12"
    #expect(own(text, links: [button]) == "10.1000/abc.12")
    // The properties of a supplement are most often those of its paper.
    #expect(own("Supplementary Information\n\(longTitle)", properties: ["10.1000/other.1"], links: [button]) == nil)
}

@Test func aPreprintGivesItsOwnDOI() {
    let header = "bioRxiv preprint doi: https://doi.org/10.1101/2020.05.04.123456; this version posted May 4, 2020."
    #expect(own("\(header)\n\(longTitle)\nPublished version:\nhttps://doi.org/10.1000/other.1") == "10.1101/2020.05.04.123456")
    #expect(own("\(longTitle)\n\(prose)\n\(header)") == "10.1101/2020.05.04.123456")
    // PDFKit reads the pieces of that header in another order.
    let jumbled = "this version posted May 4, 2020. ; https://doi.org/10.1101/2020.05.04.123456 doi: medRxiv preprint"
    #expect(own("\(jumbled)\n\(longTitle)\nPublished version:\nhttps://doi.org/10.1000/other.1") == "10.1101/2020.05.04.123456")
}

/// Words that name a kind of writing are in many titles and texts.
@Test(arguments: [
    "A systematic review of heat in cities", "Review article\nHeat in cities", "Response to heat in cities",
    "Correction of bias in climate models", "Replying to heat: how cities adapt", "Supplementing food in cities",
    "SUPPLEMENT ARTICLE\nHeat in cities", "Appendix size and heat in children", "Commentary tracks of heat films",
    "ORIGINAL ARTICLE\nHeat in cities", "Heat in cities\n• View related articles\n• View linked articles",
    "Heat in cities\nIn reply we asked them, and a review of it follows.",
])
func anOrdinaryPaperKeepsItsDOI(opening: String) {
    #expect(own("\(opening)\nChi Xu, Ana Lee\n\(prose)\nDOI: 10.1000/abc.12\n\(prose)") == "10.1000/abc.12")
}

// MARK: References in running text

@Test(arguments: [
    "We did a citation analysis of the work of Lee (10.1000/other.1)",
    "In-text citations were counted. The method is that of Lee A. et al. 2019, https://doi.org/10.1000/other.1",
    "1 Lee A, Bo C. Rain in cities and in the fields around them. J Clim 2019; 12: 3–4.\ndoi: 10.1000/other.1",
    "1 Lee, A., Bo, C. Rain in cities and in the fields\naround them. J Clim (2019), 12, 3–4,\nhttps://doi.org/10.1000/other.1",
])
func aReferenceInTheTextIsNotTaken(lines: String) {
    #expect(own(page(lines)) == nil)
    #expect(own([prose, prose, prose, prose, prose, prose, lines].joined(separator: "\n")) == nil)
}

@Test(arguments: [
    "Citation: Xu C, Lee A (2020) \(longTitle). J Heat 12: 3–9.\nhttps://doi.org/10.1000/abc.12",
    "How to cite this article: Xu C, et al. Heat. J Heat 2020; 12: 3–9.\ndoi: 10.1000/abc.12",
    "Cite as: Xu C, Lee A. Heat. J Heat 2020; 12: 3–9. doi:10.1000/abc.12",
    "Suggested citation:\nXu C, Lee A, Bo D. 2020. Heat in cities. Geneva, Heat House.\nhttps://doi.org/10.1000/abc.12",
    "Citation for the published paper:\nXu, C.; Lee, A. (2020) Heat. J Heat.\nVolume: 12, Issue: 3, pp 3-9.\nhttp://dx.doi.org/10.1000/abc.12",
    "CITATION\nXu C, Lee A (2020) Heat. J Heat 12: 3–9. doi: 10.1000/abc.12",
])
func aLabelledCitationIsThePapersOwn(lines: String) {
    #expect(own(page(lines)) == "10.1000/abc.12")
}

// MARK: Headings of supplements

/// The paper's title, authors and DOI stand below the heading, as on the paper.
@Test(arguments: [
    "Supplement", "SUPPLEMENT", "Online Supplement", "Online Data Supplement", "Online-only Supplement", "Data Supplement",
    "Supplement 1. Trial protocol", "Supplement 2", "Supplemental Digital Content 1", "S1 Appendix", "S1 Text. Methods",
    "eAppendix 1. Methods", "eMethods", "Web extra material", "Annex 1", "Annex", "Appendix B", "Heat Journal\nSupplementary Data",
    "Supplementary material for:", "Supplementary Table 3", "Supporting information to the paper",
    "Supplementary appendix", "Supplementary Information", "Supporting Information for", "Appendix A. Supplementary data",
    "Heat Journal\nAppendix A. Supplementary data", "Supporting Information: S1 Text", "Additional file 1",
    "Supplementary Materials and Methods", "Supplementary Figures and Tables", "Supplementary Tables and Figures",
    "Supplementary Methods and Results", "Supplementary Information (SI)", "Electronic Supplementary Information (ESI)",
    "Electronic Supplementary Material (ESI) for Heat Journal", "Supplementary Information Appendix",
    "Supplementary Figure Legends", "Supplementary Data File 1", "Supplementary Material – Heat",
    "Supplementary Material, Xu et al.", "Supporting Information | Heat", "Supplementary Figure 1 | Heat in cities",
    "Supplementary Table 1 (continued)", "Supplementary Tables & Figures", "Supplementary Information Guide",
    "supplementary information", "Heat\nSUPPLEMENTARY INFORMATION\nhttps://heat.org/abc",
])
func aHeadingOfASupplementIsKnown(heading: String) {
    let text = "\(heading)\n\(longTitle)\nChi Xu, Ana Lee\nDOI: 10.1000/abc.12\n\(prose)"
    #expect(own(text) == nil && own(text, properties: ["10.1000/abc.12"]) == nil)
    #expect(supplementTo(text) == "10.1000/abc.12")
}

/// The first line is a heading whatever the title below it begins with.
@Test(arguments: [
    "In vivo effects of heat", "On the origin of heat", "Is heat a risk to health?", "Are cities too hot?",
    "By the sea: heat in ports", "With heat comes rain", "Available water in cities", "mRNA in the heat",
])
func aTitleBelowAHeadingDoesNotHideIt(title: String) {
    for heading in ["Supplementary Information", "Supplementary Material"] {
        #expect(own("\(heading)\n\(title)\n\(longTitle)\nDOI: 10.1000/abc.12\n\(prose)") == nil)
    }
    #expect(
        own(
            "Heat Journal\nSupplementary Information\n\(title.prefix(1).uppercased() + title.dropFirst())\n\(longTitle)\nDOI: 10.1000/abc.12\n\(prose)"
        ) == nil)
}

@Test(arguments: [
    "SUPPLEMENT ARTICLE\nHeat in cities", "Combining surveys with\nsupplementary data from satellites",
    "Combining surveys with\nsupplementary data\nfrom satellites", "Combining Surveys With\nSupplementary Data\nFrom Satellites",
    "Supplementary methods of ventilation in cities", "Supplementary Methods\nof Ventilation in Cities",
    "Supplement use among children", "Supplement 1, May 2019\nHeat in cities", "Annex buildings and heat",
    "Supporting information needs of patients", "S1 nuclease in cities", "Appendix size and heat",
    "Heat Journal\nSupplement—Heat in the cities of the north", "Surveys of cities and their\nsupplementary information",
    "Heat in cities\nSupplementary Data in\nthe North",
])
func aTitleWithTheWordsOfAHeadingIsAPaper(opening: String) {
    let text = "\(opening)\nChi Xu, Ana Lee\n\(prose)\n\(prose)\nDOI: 10.1000/abc.12\n\(prose)"
    #expect(own(text) == "10.1000/abc.12" && supplementTo(text) == nil)
}

/// It may be the file's own, if the heading is only part of a title.
@Test func theFilesOwnDOIIsNotOfferedAsThatOfAnotherPaper() {
    let text = "Supplementary Data\n\(longTitle)\nDOI: 10.1000/abc.12\n"
    #expect(supplementTo(text, properties: ["10.1000/abc.12"]) == nil)
    #expect(supplementTo("Supplementary Data\n\(longTitle)", properties: ["10.1000/abc.12"]) == nil)
    #expect(supplementTo("Supplement to: Xu C. Heat. 2020. doi:10.1000/abc.12", properties: ["10.1000/abc.12"]) == "10.1000/abc.12")
}
