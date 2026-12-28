import Foundation
import Support
import Synchronization
import Testing

@testable import Sources

/// Answers by the start of the address, and keeps what was asked.
private final class FakeWeb: Sendable {
    let answers: [String: String]
    let asked = Mutex<[URLRequest]>([])
    init(_ answers: [String: String]) { self.answers = answers }

    var papers: OpenPapers {
        OpenPapers { [self] request in
            asked.withLock { $0.append(request) }
            let url = try #require(request.url)
            guard let body = answers.first(where: { url.absoluteString.contains($0.key) })?.value else {
                throw URLError(.notConnectedToInternet)
            }
            let status = Int(body) ?? (body.isEmpty ? 404 : 200)
            return try answer(request, body, status: status)
        } download: { _ in
            throw URLError(.notConnectedToInternet)
        }
    }
}

private let id = #"{"records":[{"doi":"10.1000/x","pmcid":"PMC12"}]}"#
private func listing(_ files: [(String, Int)]) -> String {
    #"<?xml version="1.0"?><ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">"#
        + files.map { "<Contents><Key>\($0.0)</Key><Size>\($0.1)</Size></Contents>" }.joined() + "</ListBucketResult>"
}
private let article = """
    <article xmlns:xlink="http://www.w3.org/1999/xlink"><supplementary-material><media xlink:href="review.pdf"><caption><p>Peer Review File</p></caption></media></supplementary-material>
    <supplementary-material><media xlink:href="z.pdf"><caption><p>Supplementary Information</p></caption></media></supplementary-material>
    <supplementary-material xlink:href="summary.pdf"><caption><p>Reporting Summary</p></caption></supplementary-material>
    <supplementary-material><label>S2</label><media xlink:href="a.pdf"/><media xlink:href="tables.xlsx"/><media xlink:href="more.docx"/></supplementary-material>
    <ref-list><ref><label>1.</label></ref><ref><label>2.</label></ref></ref-list></article>
    """

@Test func theArchiveGivesThePaperAndItsAppendicesInTheirOrder() async throws {
    let files = [
        ("PMC12.1/PMC12.1.pdf", 1), ("PMC12.10/PMC12.10.pdf", 7), ("PMC12.10/PMC12.10.xml", 1), ("PMC12.10/PMC12.10.json", 1),
        ("PMC12.10/PMC12.10.txt", 1), ("PMC12.10/a.pdf", 3), ("PMC12.10/z.pdf", 5), ("PMC12.10/review.pdf", 2), ("PMC12.10/summary.pdf", 2),
        ("PMC12.10/tables.xlsx", 2), ("PMC12.10/more.docx", 4), ("PMC12.10/figure 1.jpg", 2), ("PMC12.2/PMC12.2.pdf", 1),
    ]
    let web = FakeWeb(["idconv": id, "?list-type": listing(files), "PMC12.10.xml": article, "PMC12.10.json": "{}", "openalex": ""])
    let found = try await web.papers.find(doi: "https://doi.org/10.1000/X")
    let root = "https://pmc-oa-opendata.s3.amazonaws.com/PMC12.10/"
    #expect(found.papers.map(\.url.absoluteString) == [root + "PMC12.10.pdf"] && found.papers.first?.size == 7)
    #expect(
        found.appendices.map(\.url.absoluteString) == [root + "z.pdf", root + "a.pdf", root + "more.docx"]
            && found.appendices.map(\.size) == [5, 3, 4])
    #expect(
        found.appendices.map(\.name) == ["Supplementary Information", "S2", "S2"] && found.appendices.map(\.isWord) == [false, false, true])
    #expect(found.others == ["tables.xlsx"] && found.isArchived && found.reviews == 2 && !found.isArchiveSilent && !found.isIndexSilent)
    #expect(found.page?.absoluteString == "https://pmc.ncbi.nlm.nih.gov/articles/PMC12/")
    // Only the DOI leaves the Mac.
    for request in web.asked.withLock({ $0 }) {
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "carrel/1.0" && request.url?.absoluteString.contains("mail") == false)
    }
}

/// What comes after the last supplement in the article, such as the numbers of its references, is none of its words.
@Test func theLastSupplementHasOnlyItsOwnWords() {
    let text =
        "<article><body><sec><supplementary-material><media href=\"a.docx\"><caption><p>Supplementary Table 3</p></caption></media></supplementary-material></sec></body><back><ref-list><ref><label>1.</label></ref></ref-list></back></article>"
    let told = OpenPapers.supplements(in: Data(text.utf8))
    #expect(told.last?.file == "a.docx" && Set(told.map(\.words)) == ["Supplementary Table 3"])
}

@Test func elsewhereThePublishedPaperComesBeforeThePreprint() async throws {
    let places = """
        {"best_oa_location":{"landing_page_url":"https://journal.example/x"},"locations":[
        {"is_oa":true,"pdf_url":"https://preprints.example/x.pdf","version":"submittedVersion"},
        {"is_oa":true,"pdf_url":"http://library.example/x.pdf","version":"publishedVersion"},
        {"is_oa":false,"pdf_url":"https://closed.example/x.pdf","version":"publishedVersion"},
        {"is_oa":true,"pdf_url":"https://europepmc.org/x.pdf","version":"publishedVersion"},
        {"is_oa":true,"pdf_url":"file:///etc/passwd","version":"publishedVersion"},
        {"is_oa":true,"landing_page_url":"https://doi.org/10.1000/x","pdf_url":"https://journal.example/x.pdf","version":"submittedVersion"},
        {"is_oa":true,"pdf_url":null,"version":null}]}
        """
    let found = try await FakeWeb(["idconv": #"{"records":[{"status":"error"}]}"#, "openalex": places]).papers.find(doi: "10.1000/x")
    #expect(
        found.papers.map(\.url.absoluteString) == [
            "https://journal.example/x.pdf", "https://library.example/x.pdf", "https://preprints.example/x.pdf",
        ])
    #expect(found.papers.map(\.kind) == [.paper, .paper, .preprint] && !found.papers.contains(where: \.isSure))
    #expect(!found.isArchived && found.appendices.isEmpty && found.page?.host() == "journal.example")
}

@Test func arXivNeedsNobodyElse() async throws {
    let found = try await FakeWeb(["idconv": "", "openalex": ""]).papers.find(doi: "arXiv:2001.00001v2")
    let url = try #require(URL(string: "https://arxiv.org/pdf/2001.00001"))
    #expect(found.papers == [OpenPapers.File(url: url, kind: .paper)])
}

@Test func onePlaceIsEnoughAndNoneIsAnError() async throws {
    // The other may have had something, so the user must be able to ask again.
    for (web, isArchive) in [
        (FakeWeb(["idconv": ""]), false), (FakeWeb(["openalex": ""]), true), (FakeWeb(["idconv": "403", "openalex": ""]), true),
    ] {
        let found = try await web.papers.find(doi: "10.1000/x")
        #expect(found.isArchiveSilent == isArchive && found.isIndexSilent == !isArchive && found.papers.isEmpty)
    }
    #expect(try await FakeWeb(["idconv": "", "openalex": ""]).papers.find(doi: "10.1000/x") == OpenPapers.Found())
    await #expect(throws: RegistryError.unreadable) {
        try await FakeWeb(["idconv": "503", "openalex": "503"]).papers.find(doi: "10.1000/x")
    }
    await #expect(throws: RegistryError.offline) { try await FakeWeb([:]).papers.find(doi: "10.1000/x") }
}

@Test func theArchivesListIsEnoughWithoutTheArticle() async throws {
    let files = [("PMC12.1/PMC12.1.pdf", 1), ("PMC12.1/s1.pdf", 2)]
    let without = try await FakeWeb(["idconv": id, "?list-type": listing(files), "openalex": ""]).papers.find(doi: "10.1000/x")
    #expect(without.papers.map(\.kind) == [.paper] && without.appendices.count == 1)
    let web = FakeWeb(["idconv": id, "?list-type": listing(files), ".xml": "", ".json": #"{"is_manuscript": true}"#, "openalex": ""])
    #expect(try await web.papers.find(doi: "10.1000/x").papers.map(\.kind) == [.manuscript])
}

@Test(arguments: [
    ("Peer Review File", true), ("Transparent peer review", true), ("Reporting Summary", true), ("Supplementary Information", false),
    ("S2 Table. List of peer-reviewed articles included", false), ("Supplementary appendix 1", false), ("", false),
])
func onlyFilesAboutTheReviewAreLeftOut(words: String, isLeftOut: Bool) {
    #expect(OpenPapers.isAboutReview(words) == isLeftOut)
}

@Test func onlyThePaperItselfIsTakenFromAPlaceThatMayBeWrong() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-open-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let title = "Future of the human climate niche in crowded cities"
    func bring(_ content: Data, isSure: Bool, status: Int = 200, title: String = title) async throws -> Bool {
        let file = folder.appending(path: UUID().uuidString + ".tmp")
        try content.write(to: file)
        let papers = OpenPapers(fetch: Registry.live) { request in
            (file, try response(to: request, status: status))
        }
        let here = try await papers.bring(.init(url: folder, kind: .paper, isSure: isSure), title: title)
        #expect(here == nil ? !FileManager.default.fileExists(atPath: file.path) : here == file, "what is no use does not stay")
        return here != nil
    }
    let right = try SamplePDF.make(pages: 1) { _ in "\(title)\nChi Xu\nAbstract" }
    let wrong = try SamplePDF.make(pages: 1) { _ in "Rain on roofs and gardens of the north\nBo Kim\nAbstract" }
    #expect(try await bring(right, isSure: false))
    #expect(try await !bring(wrong, isSure: false))
    #expect(try await !bring(right, isSure: false, title: ""), "nobody can tell")
    #expect(try await !bring(SamplePDF.make(pages: 1) { _ in "12" }, isSure: false))
    #expect(try await bring(wrong, isSure: true), "an appendix has no such title")
    #expect(try await !bring(Data("<!DOCTYPE html>Are you a robot?".utf8), isSure: true))
    #expect(try await !bring(right, isSure: true, status: 403))
}
