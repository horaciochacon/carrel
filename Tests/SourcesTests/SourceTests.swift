import CoreGraphics
import Foundation
import Library
import PDFKit
import Support
import Synchronization
import Testing

@testable import Sources

/// Answers for one DOI as Crossref would, and fails the test when asked for another.
private func registry(for doi: String) -> Registry {
    Registry { request in
        let path = try #require(request.url).path
        #expect(path.hasSuffix("/" + doi))
        let record =
            #"{"type":"journal-article","DOI":"\#(doi)","title":"Future niche","author":[{"family":"Xu"}],"issued":{"date-parts":[[2020]]}}"#
        return try answer(request, path.hasPrefix("/doiRA/") ? #"[{"RA":"Crossref"}]"# : record)
    }
}

private let unasked = Registry { _ in
    Issue.record("the registry was asked")
    throw URLError(.badURL)
}
private let offline = Registry { _ in throw URLError(.notConnectedToInternet) }

private func draft(_ data: Data, name: String = "paper.pdf", _ registry: Registry = unasked) async throws -> Draft? {
    let file = try temporaryFile(data, name: name)
    defer { removeFolder(file.deletingLastPathComponent()) }
    let draft = try await PDFSource(registry: registry).draft(from: .file(file), used: [])
    if let draft { #expect(draft.pdf == file) }
    return draft
}

// MARK: PDFs

@Test func findsTheDOIOnTheFirstPages() async throws {
    for number in 0..<3 {
        let pdf = try SamplePDF.make(pages: 4) {
            $0 == number ? "Future\nniche\nhttps://doi.org/10.1000/abc.12.\nCities are warm." : "Words"
        }
        let draft = try #require(try await draft(pdf, registry(for: "10.1000/abc.12")))
        #expect(draft.reference?.key == "xu2020future" && draft.doi == "10.1000/abc.12" && draft.problem == nil)
    }
    // Later pages are other works' for sure.
    let late = try SamplePDF.make(pages: 4) { $0 == 3 ? "https://doi.org/10.1000/abc.12" : "Words" }
    #expect(try await draft(late)?.doi == nil)
}

@Test func noDOIAsksInsteadOfGuessing() async throws {
    let draft = try #require(
        try await draft(
            SamplePDF.make { _ in
                "Heat in cities\nWords\nReferences\n1. Lee A. Rain. J Clim 2019. doi:10.1000/other.1"
            }))
    #expect(draft.reference == nil && draft.doi == nil && draft.problem?.contains("No DOI") == true)
}

@Test func offlineKeepsWhatWasTyped() async throws {
    // The form has the text; the source says what went wrong.
    await #expect(throws: RegistryError.offline) {
        try await DOISource(registry: offline).draft(from: .text("10.1000/abc"), used: [])
    }
    let draft = try #require(try await draft(SamplePDF.make { _ in "DOI: 10.1000/abc.12" }, offline))
    #expect(draft.reference == nil && draft.doi == "10.1000/abc.12")
    #expect(draft.problem == "No internet connection. Try again, or add the details by hand.")
}

@Test func aPDFThatCannotBeReadSaysWhy() async throws {
    #expect(try await draft(SamplePDF.locked(password: "pw"))?.problem?.contains("password") == true)
    #expect(try await draft(Data("%PDF-1.7 and no more".utf8))?.problem?.contains("damaged") == true)
    #expect(try await draft(Data())?.problem?.contains("damaged") == true)
    #expect(try await draft(SamplePDF.withoutText())?.problem?.contains("scan") == true)
    #expect(try await draft(SamplePDF.truncated())?.reference == nil)
}

@Test func filesThatAreNotPDFsAreLeftToOthers() async throws {
    #expect(try await draft(Data("words".utf8), name: "notes.txt") == nil)
    #expect(try await PDFSource(registry: unasked).draft(from: .text("10.1000/abc"), used: []) == nil)
    // A download without its ending is still a PDF.
    let pdf = try SamplePDF.make { _ in "Future niche\nDOI: 10.1000/abc.12" }
    #expect(try await draft(pdf, name: "download", registry(for: "10.1000/abc.12"))?.reference != nil)
    let absent = FileManager.default.temporaryDirectory.appending(path: "absent-\(UUID().uuidString).pdf")
    await #expect(throws: LibraryError.notAFile(absent.lastPathComponent)) {
        try await PDFSource(registry: unasked).draft(from: .file(absent), used: [])
    }
}

@Test func theStampIsReadUpThePage() async throws {
    let pdf = try SamplePDF.make(sideways: true) { _ in "arXiv:2001.00001v2 [cs.LG] 3 Jan 2020\nFuture niche" }
    #expect(try await draft(pdf, registry(for: "10.48550/arxiv.2001.00001"))?.reference != nil)
}

@Test func theFilesOwnPropertiesAreRead() async throws {
    func pdf(info: [CFString: Any] = [:], metadata: String? = nil) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 200, height: 200)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary))
        if let metadata { context.addDocumentMetadata(Data(metadata.utf8) as CFData) }
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
    let subject = try pdf(info: [kCGPDFContextSubject: "Heat, 12 (2020) 1-10. doi:10.1000/abc.12"])
    #expect(try await draft(subject, registry(for: "10.1000/abc.12"))?.reference != nil)
    let xmp =
        #"<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:prism="http://prismstandard.org/namespaces/basic/2.0/"><prism:doi>10.1000/a&lt;b&gt;.12</prism:doi></rdf:Description></rdf:RDF></x:xmpmeta>"#
    #expect(try await draft(pdf(metadata: xmp), registry(for: "10.1000/a<b>.12"))?.doi == "10.1000/a<b>.12")
}

@Test func linksOnThePageAreRead() async throws {
    let document = try #require(PDFDocument(data: SamplePDF.make { _ in "Future niche" }))
    let button = PDFAnnotation(bounds: CGRect(x: 10, y: 10, width: 50, height: 20), forType: .link, withProperties: nil)
    button.url = URL(string: "https://crossmark.crossref.org/dialog/?doi=10.1000/abc.12")
    document.page(at: 0)?.addAnnotation(button)
    let pdf = try #require(document.dataRepresentation())
    #expect(try await draft(pdf, registry(for: "10.1000/abc.12"))?.reference != nil)
}

@MainActor @Test func pdfsAreReadOffTheInterfaceThread() async throws {
    let file = try temporaryFile(SamplePDF.make { _ in "Words" })
    defer { removeFolder(file.deletingLastPathComponent()) }
    let wasMain = Mutex<Bool?>(nil)
    let source = PDFSource(registry: unasked) { url in
        wasMain.withLock { $0 = Thread.isMainThread }
        return try PDFReading(url)
    }
    _ = try await source.draft(from: .file(file), used: [])
    #expect(wasMain.withLock { $0 } == false)
}

@Test func aCancelledSearchIsNotAProblemOfThePDF() async throws {
    let pdf = try SamplePDF.make { _ in "DOI: 10.1000/abc.12" }
    await #expect(throws: CancellationError.self) {
        try await draft(pdf, Registry { _ in throw URLError(.cancelled) })
    }
}

// MARK: Is it this paper?

@Test func aSupplementIsNotAPaper() async throws {
    let named = try #require(
        try await draft(
            SamplePDF.make { _ in
                "Supplementary appendix\nSupplement to: Xu C, Lee A. Heat in cities. J Heat 2020; 12: 3-9.\nhttps://doi.org/10.1000/abc.12\nMore words."
            }))
    #expect(named.reference == nil && named.doi == nil && named.supplementTo == "10.1000/abc.12")
    #expect(named.problem?.contains("supplement") == true)
    let silent = try #require(try await draft(SamplePDF.make { _ in "Supporting Information\nTables of heat" }))
    #expect(silent.supplementTo == nil && silent.problem?.contains("supplement") == true)
}

/// The registry's title is "Future niche" throughout.
@Test(arguments: ["Another paper altogether\nDOI: 10.1000/abc.12", "Futures\nOur niche is small.\nDOI: 10.1000/abc.12"])
func aReferenceWithAnotherTitleIsNotUsed(text: String) async throws {
    let draft = try #require(try await draft(SamplePDF.make { _ in text }, registry(for: "10.1000/abc.12")))
    #expect(draft.reference == nil && draft.doi == "10.1000/abc.12")
    #expect(draft.problem?.contains("“Future niche”") == true)
}

@Test(arguments: [
    ("The Résumé of heat: a <i>study</i> of cities & towns", "THE RESUME OF\nHEAT\nA STUDY OF CIT-\nIES AND TOWNS"),
    ("Heat and health in the growing cities of the south", "Heat and health in growing cities in the South1"),
    ("Heat in cities: evidence from one hundred and ninety places", "Heat in cities\nXu and Lee"),
    ("CO<sub>2</sub> in cities", "CO2 in cities"),
])
func smallDifferencesInATitleDoNotMatter(title: String, text: String) async throws {
    let known = registry(record: #"{"DOI":"10.1000/abc.12","title":"\#(title)"}"#)
    #expect(try await draft(SamplePDF.make { _ in text + "\nDOI: 10.1000/abc.12" }, known)?.reference != nil)
}

// MARK: DOIs

@Test func aTypedDOIBringsItsReference() async throws {
    let source = DOISource(registry: registry(for: "10.1000/abc"))
    let draft = try #require(try await source.draft(from: .text(" https://doi.org/10.1000/ABC "), used: ["xu2020future"]))
    #expect(draft.reference?.key == "xu2020futureniche" && draft.doi == "10.1000/abc" && draft.pdf == nil)
    let arXiv = DOISource(registry: registry(for: "10.48550/arxiv.hep-th/9901001"))
    #expect(try await arXiv.draft(from: .text("hep-th/9901001"), used: [])?.reference != nil)
}

@Test func otherTextIsNotForTheDOISource() async throws {
    let source = DOISource(registry: unasked)
    #expect(try await source.draft(from: .text("future climate niche"), used: []) == nil)
    #expect(try await source.draft(from: .text(""), used: []) == nil)
    #expect(try await source.draft(from: .file(URL(filePath: "/tmp/x.pdf")), used: []) == nil)
}
