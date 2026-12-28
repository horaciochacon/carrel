import Foundation
import Support
import Testing

@testable import Sources

@Test(arguments: [
    ("Heat in cities\nAna Lee\ndoi:10.1000/HEAT\nAbstract", PDFMatch.paper),
    ("Heat in cities\nAna Lee\nAbstract\nHot days are more common than they were.", .paper),
    // Hardly a word, a paper that only names it, and a draft.
    ("Heat in cities", .unsure), ("Page 1", .unsure),
    (
        "Rain on plains\nBo Abe\n" + String(repeating: "Rain falls on the plains in the spring.\n", count: 30)
            + "1. Lee A. Heat in cities. 2021.", .unsure
    ),
    ("Preprint\nHeat in cities\nAna Lee\nAbstract\nHot days are more common than they were.", .unsure),
    ("Supplementary Information for\nHeat in cities\nhttps://doi.org/10.1000/heat", .supplement),
    ("Rain on plains\nBo Abe\ndoi:10.1000/rain\nAbstract", .unsure),
    ("Rain on plains", .unsure), ("", .unsure),
])
func aDownloadIsToldFromOthers(text: String, match: PDFMatch) async throws {
    let file = try temporaryFile(SamplePDF.make(pages: 2) { _ in text })
    defer { removeFolder(file.deletingLastPathComponent()) }
    #expect(await PDFMatch.of(file, doi: "https://doi.org/10.1000/heat", title: "Heat in cities") == match)
    try Data(contentsOf: file).prefix(60).write(to: file)
    #expect(await PDFMatch.of(file, doi: "10.1000/heat", title: "Heat in cities") == .unfinished)
}
