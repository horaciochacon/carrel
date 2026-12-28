import Foundation
import Library
import Support
import Testing

@testable import Sources

@Suite struct ZoteroTests {
    /// Gone at the end of the test.
    final class Place {
        let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")
        let zotero: SampleZotero
        init() throws { zotero = try SampleZotero(in: folder) }
        deinit { removeFolder(folder) }
        func read() async throws -> ZoteroLibrary { try await ZoteroLibrary.read(from: folder) }
        /// What is in the folder and when it was changed.
        func state() throws -> [String: Date?] {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            return try Dictionary(
                uniqueKeysWithValues: files.map {
                    ($0.path, try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                })
        }
    }

    @Test func readsAPaperWithItsDetails() async throws {
        let place = try Place()
        try place.zotero.add(
            [
                "title": "The effect of <i>environmental</i> change", "publicationTitle": "Global Environmental Change",
                "date": "2011-12-00 12/2011",
                "DOI": "https://doi.org/10.1000/ABC.1", "volume": "21", "issue": "3", "pages": "S3–S11",
                "journalAbbreviation": "Glob. Environ. Change",
                "url": "https://example.org",
            ], authors: ["Black, Richard", "van der Berg, Ada", "World Health Organization"])
        let paper = try #require(try await place.read().papers.first)
        #expect(paper.title == "The effect of environmental change" && paper.authors == "Black et al." && paper.year == 2011)
        #expect(paper.doi == "10.1000/abc.1" && paper.pdfs.isEmpty)
        let reference = paper.reference(used: [])
        #expect(reference.type == "article" && reference.key == "black2011effect")
        #expect(
            reference.fields == [
                "author": "Black, Richard and van der Berg, Ada and {World Health Organization}",
                "title": #"{The effect of \emph{environmental} change}"#, "journaltitle": "Global Environmental Change",
                "shortjournal": "Glob Environ Change", "date": "2011-12", "volume": "21", "number": "3", "pages": "S3--S11",
                "doi": "10.1000/abc.1",
            ])
        #expect(paper.reference(used: ["black2011effect"]).key == "black2011effectenvironmental")
    }

    @Test func otherKindsHaveTheirOwnFields() async throws {
        let place = try Place()
        try place.zotero.add(
            ["title": "On towns", "university": "University of Somewhere", "thesisType": "PhD thesis", "date": "2019-00-00 2019"],
            as: "thesis", authors: ["Ash, Jo, Jr."])
        try place.zotero.add(
            [
                "title": "Rivers", "bookTitle": "All the Rivers", "publisher": "Press", "ISBN": "978-1 978-2",
                "extra": "Note\nDOI: 10.1000/x.2",
            ],
            as: "bookSection", authors: ["Ash, Jo"], editors: ["Elm, Kim"])
        try place.zotero.add(
            ["title": "Counting", "institution": "UN", "reportNumber": "7", "url": "https://example.org/r"], as: "report", authors: ["UN"])
        let papers = try await place.read().papers.map { $0.reference(used: []) }
        // The one added last comes first.
        #expect(papers.map(\.type) == ["report", "incollection", "thesis"])
        #expect(
            papers[0].fields["institution"] == "{UN}" && papers[0].fields["number"] == "7"
                && papers[0].fields["url"] == "https://example.org/r")
        #expect(
            papers[1].fields["booktitle"] == "{All the Rivers}" && papers[1].fields["isbn"] == "978-1"
                && papers[1].fields["editor"] == "Elm, Kim")
        #expect(papers[1].fields["doi"] == "10.1000/x.2" && papers[1].fields["date"] == nil)
        #expect(papers[2].fields["institution"] == "{University of Somewhere}" && papers[2].fields["type"] == "PhD thesis")
        #expect(papers[2].fields["author"] == "Ash, Jr., Jo" && papers[2].fields["date"] == "2019")
    }

    @Test func leavesOutTheBinFeedsAndNotes() async throws {
        let place = try Place()
        try place.zotero.collect(1, "Work")
        try place.zotero.collect(2, "Aim 10", in: 1)
        try place.zotero.collect(3, "Aim 2", in: 1)
        try place.zotero.collect(4, "Shared", library: 2)
        try place.zotero.add(["title": "Kept"], collections: [2, 3])
        try place.zotero.add(["title": "Of the group"], library: 2, collections: [4])
        try place.zotero.add(["title": "From a feed"], library: 3)
        try place.zotero.add([:], as: "note")
        try place.zotero.bin(try place.zotero.add(["title": "Thrown away"]))
        let library = try await place.read()
        #expect(library.papers.map(\.title) == ["Of the group", "Kept"] && library.papers[1].collections == [2, 3])
        #expect(library.collections.map { $0.path + [$0.name] } == [["Work"], ["Work", "Aim 2"], ["Work", "Aim 10"], ["Shared"]])
        #expect(library.collections.map(\.group) == [nil, nil, nil, "Lab"])
    }

    @Test func findsByAuthorTitleAndYear() async throws {
        let place = try Place()
        try place.zotero.add(["title": "Migration and climate", "date": "2011-00-00 2011"], authors: ["Colón-González, Felipe"])
        let paper = try #require(try await place.read().papers.first)
        func holds(_ words: String...) -> Bool { paper.holds(words.map(SearchText.fold)) }
        #expect(holds("colon", "2011") && holds("climate", "migr") && !holds("climate", "2012"))
    }

    @Test func thePaperComesBeforeItsAppendix() async throws {
        let place = try Place(), pdf = try SamplePDF.make { _ in "Words" }
        let id = try place.zotero.add(["title": "Paper"])
        try place.zotero.attach(pdf, named: "mmc1.pdf", title: "Supplementary data", to: id, marks: [.init("S")])
        try place.zotero.attach(pdf, named: "copy.pdf", to: id)
        try place.zotero.attach(pdf, named: "read.pdf", to: id, marks: [.init("A"), .init("B", kind: 4)])
        try place.zotero.attach(nil, named: "gone.pdf", to: id)
        let paper = try #require(try await place.read().papers.first)
        #expect(paper.pdfs.map(\.file?.lastPathComponent) == ["read.pdf", "mmc1.pdf", "copy.pdf", nil])
        #expect(
            paper.pdfs.map(\.isAppendix) == [false, true, false, false] && paper.highlightCount == 2 && paper.pdfs[0].drawingCount == 1)
    }

    /// Zotero names files by the author, the year and the title, which it may cut off.
    @Test func aTitleAboutSupplementsMakesNoAppendix() async throws {
        let place = try Place(), pdf = try SamplePDF.make { _ in "Words" }
        let id = try place.zotero.add(["title": "Vitamin supplementation and supporting care"], authors: ["Appendix, Ann"])
        for name in [
            "Appendix - 2020 - Vitamin supplementation and supporting care.pdf", "Appendix - 2020 - Vitamin suppl.pdf",
            "12936_2020_MOESM1.pdf",
            "Vitamin supplementation - supplementary.pdf", "si.pdf",
        ] { try place.zotero.attach(pdf, named: name, to: id) }
        try place.zotero.attach(pdf, named: "a.pdf", title: "Additional file 2", to: id)
        let paper = try #require(try await place.read().papers.first)
        #expect(
            paper.pdfs.filter(\.isAppendix).compactMap(\.file?.lastPathComponent) == [
                "Vitamin supplementation - supplementary.pdf", "a.pdf",
            ])
    }

    /// The one that is on this Mac is the paper, and the highlights in the others are still counted.
    @Test func whatIsNotHereOrNoPDFHasNoFile() async throws {
        let place = try Place(), id = try place.zotero.add(["title": "Paper"])
        try place.zotero.attach(nil, named: "gone.pdf", to: id, marks: [.init("A"), .init("B")])
        try place.zotero.attach(Data("<p>".utf8), named: "page.html", title: "Snapshot", type: "text/html", to: id, marks: [.init("C")])
        try place.zotero.attach(Data("<p>".utf8), named: "plain.html", title: "Snapshot", type: "text/html", to: id)
        try place.zotero.attach(try SamplePDF.make { _ in "Words" }, named: "here.pdf", to: id)
        let paper = try #require(try await place.read().papers.first)
        #expect(paper.pdfs.map(\.file?.lastPathComponent) == ["here.pdf", nil, nil] && paper.highlightCount == 3)
        #expect(paper.source == "zotero:ITEM1" && paper.marks == ["A", "B", "C"])
    }

    @Test func highlightsKeepTheirNameColourAndComment() async throws {
        let place = try Place(), id = try place.zotero.add(["title": "Paper"])
        try place.zotero.attach(
            try SamplePDF.make { _ in "Words" }, named: "a.pdf", to: id,
            marks: [
                .init("ONE", "Some words", comment: " Mine ", colour: "#ff6666", page: 2, rects: [[10, 20, 30, 45]]),
                .init("AREA", kind: 3, colour: "#f19837", page: 3),
                .init("INK", kind: 4), .init("OLD", "Known already"), .init("BAD", "Nowhere", rects: []),
            ])
        let pdf = try #require(try await place.read().papers.first?.pdfs.first)
        let found = pdf.highlights(part: "main", but: ["OLD"], taken: [])
        #expect(found.map(\.highlight.zotero) == ["ONE", "AREA"] && found.map(\.comment) == ["Mine", nil])
        let one = found[0].highlight
        #expect(
            one.page == 2 && one.rects == [Rect(x: 10, y: 20, w: 20, h: 25)] && one.colour == 6 && one.text == "Some words"
                && one.start == nil)
        #expect(one.created == (try Date("2024-03-05T06:07:08Z", strategy: .iso8601)))
        #expect(
            ["#ffd400", "#5fb236", "#2ea8e5", "#e56eee", "#a28ae5", "#FF6666", "#facd5a", ""].map(ZoteroMark.nearest) == [
                1, 2, 3, 4, 5, 6, 1, 1,
            ])
    }

    /// Zotero may be open, and what it wrote last is in a file beside the database.
    @Test func readsWhatIsNewAndChangesNothing() async throws {
        let place = try Place()
        try place.zotero.add(["title": "First"])
        #expect(FileManager.default.fileExists(atPath: place.folder.appending(path: "zotero.sqlite-wal").path))
        let before = try place.state()
        let temporary = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")
        defer { removeFolder(temporary) }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        #expect(try await ZoteroLibrary.read(from: place.folder, copyingTo: temporary).papers.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).isEmpty)
        #expect(try place.state() == before)
        try place.zotero.add(["title": "Second"])
        #expect(try await place.read().papers.map(\.title) == ["Second", "First"])
    }

    @Test func saysWhatIsWrong() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "carrel-test-\(UUID().uuidString)")
        defer { removeFolder(folder) }
        await #expect(throws: ZoteroProblem.notThere(folder.path)) { try await ZoteroLibrary.read(from: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not a database, but long enough to be looked at".utf8).write(to: folder.appending(path: "zotero.sqlite"))
        await #expect(throws: ZoteroProblem.unreadable("file is not a database")) { try await ZoteroLibrary.read(from: folder) }
    }
}
