import AppKit
import Foundation
import Kit
import Library
import PDFKit
import Support
import Testing

@testable import App
@testable import PaperPanel
@testable import Reader

private let filler = "Towns grow along slow rivers and then stop growing for a while. "
private let passage = "Heat kills more people in cities that have few trees"
private let gone = "Nobody has counted the trees in this town since the war"

extension Room {
    /// Xu's paper with a PDF, and a highlight with a thought on each of two passages.
    fileprivate func prepare() async throws -> URL {
        _ = try await work.store.addPDF(
            try pdf("old.pdf", pages: 2) { $0 == 0 ? filler + passage + ". " + gone + ". " + filler : "The end." }, label: "Main text",
            to: Self.xu)
        #expect(await eventually { self.paper(Self.xu)?.parts.count == 1 })
        work.open(Self.xu)
        let page = try #require(try await pages().pdf?.document.page(at: 0))
        let text = PageText(page: page)
        for (id, words) in [("a", passage), ("b", gone)] {
            let places = SqueezedText(text.string).places(of: SqueezedText(words).bytes)
            let range = SqueezedText(text.string).range(of: try #require(places.first))
            let mark = Highlight(
                id: id, part: "main", page: 0, rects: text.rects(for: range), start: range.lowerBound, length: range.count, colour: 2,
                text: words, created: Date(timeIntervalSinceReferenceDate: 1))
            let was = await work.store.paper(Self.xu)?.highlights ?? []
            try await work.store.setHighlights(was + [mark], was: was, in: Self.xu)
            _ = try await work.store.setThought("On \(id)", for: id, in: Self.xu, was: nil)
        }
        #expect(await eventually { self.paper(Self.xu)?.thoughts.count == 2 })
        return try pdf("new.pdf", pages: 3) { ["A new cover.", filler + passage + ". " + filler, "The end."][$0] }
    }

    fileprivate func mark(_ id: String) -> Highlight? { paper(Self.xu)?.highlights.first { $0.id == id } }
}

extension AppTests {
    @Test func replacingAPDFKeepsThoughts() async throws {
        let room = try await Room(showsPages: true)
        let new = try await room.prepare()
        room.picks = new
        let form: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { form.count != nil })
        #expect(form.count?.found == 1 && form.count?.lost == 1)
        #expect(form.outcome.first == "Highlights found in the new PDF: 1. Not found: 1.")
        #expect(room.trashed.isEmpty && room.mark("a")?.page == 0, "nothing is done yet")
        // One highlight would lose its place, so Return alone does not agree.
        #expect(!form.isAtMain && form.focus == "cancel")
        room.press("\r")
        #expect(room.shell.form == nil)
        try await room.settle()
        #expect(room.trashed.isEmpty && room.mark("a")?.page == 0)
        let again: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { again.count != nil })
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.shell.form == nil && room.mark("a")?.page == 1 })
        #expect(room.trashed.count == 1 && room.mark("a")?.notFound == nil)
        #expect(room.mark("b")?.notFound == true && room.mark("b")?.text == gone)
        #expect(room.paper(Room.xu)?.thoughts == ["a": "On a", "b": "On b"])
        #expect(FileManager.default.contentsEqual(atPath: room.root.appending(path: "\(Room.xu)/main.pdf").path, andPath: new.path))
        // The page on show is that of the new file, and the list has both.
        #expect(await room.eventually { room.realReader?.pdf?.document.pageCount == 3 })
        let paper = try #require(room.paper(Room.xu))
        #expect(HighlightKeys.highlights(of: paper, in: room.work).count == 2)
        #expect(await room.eventually { room.shell.pageCounts.count(of: room.root.appending(path: "\(Room.xu)/main.pdf")) == 3 })
    }

    /// Its old place means nothing in the new file.
    @Test func aHighlightThatWasNotFoundIsOnlyInTheList() async throws {
        let room = try await Room(showsPages: true)
        room.picks = try await room.prepare()
        #expect(await room.eventually { room.realReader?.pdf?.layer.highlight("b") != nil })
        let form: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { form.count != nil })
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.mark("b")?.notFound == true && room.realReader?.pdf?.document.pageCount == 3 })
        let reader = try await room.pages(), pdf = try #require(reader.pdf)
        for page in 0..<3 { pdf.layer.show(page: page) }
        func drawn() -> [Int] { (0..<3).map { pdf.document.page(at: $0)?.annotations.count ?? -1 } }
        #expect(drawn() == [0, 1, 0], "only the one that was found")
        let rect = try #require(room.mark("b")?.rects.first?.frame)
        #expect(pdf.layer.highlight(at: CGPoint(x: rect.midX, y: rect.midY), on: 0) == nil)

        // Chosen in the list, by key or by click, it is the current one and the page stays.
        reader.goToPage(3)
        let before = pdf.view.position()
        #expect(before?.page == 2)
        room.work.focus = .panel
        let list = HighlightKeys.of(room.work)
        room.work.currentHighlight = nil
        for _ in 0..<2 where room.work.currentHighlight != "b" { list.goToStart() }
        #expect(room.work.currentHighlight == "b")
        try await room.settle()
        #expect(pdf.view.position() == before)
        room.work.open(Room.xu, highlight: "b")
        try await room.settle()
        #expect(room.work.currentHighlight == "b" && pdf.view.position() == before && room.work.current?.positions["main"]?.page == 2)
        // Also in a tab that is opened for it.
        room.open(0)
        try await room.settle()
        room.work.open(Room.xu, highlight: "b")
        #expect(await room.eventually { room.realReader === reader && reader.pdf != nil })
        try await room.settle()
        #expect(room.work.currentHighlight == "b" && reader.pdf?.view.position()?.page == 2)
        // The keys on the page know only those that are on it.
        reader.goToHighlight(-1)
        #expect(room.work.currentHighlight == "a")

        // The copy leaves it out.
        let copy = room.root.appending(path: ".copy.pdf")
        reader.askWhere = { _, _ in copy }
        reader.exportPDF()
        #expect(await room.eventually { FileManager.default.fileExists(atPath: copy.path) })
        let exported = try #require(PDFDocument(url: copy))
        #expect((0..<3).map { exported.page(at: $0)?.annotations.count } == [0, 1, 0])
        #expect(exported.page(at: 1)?.annotations.first?.contents == "On a")
    }

    /// A new highlight at the place an earlier one had in the old file is another one.
    @Test func aNewHighlightDoesNotTurnIntoALostOne() async throws {
        let room = try await Room(showsPages: true)
        _ = try await room.prepare()
        let was = await room.work.store.paper(Room.xu)?.highlights ?? []
        let now = was.map { mark in
            var mark = mark
            mark.notFound = true
            return mark
        }
        try await room.work.store.setHighlights(now, was: was, in: Room.xu)
        #expect(await room.eventually { room.mark("b")?.notFound == true })
        let lost = try #require(room.mark("b")), start = try #require(lost.start), length = try #require(lost.length)
        let passage = Passage(page: lost.page, rects: lost.rects, range: start..<start + length, text: lost.text)
        let ids = HighlightEdits.of(room.work).add([passage], colour: 4, part: "main", in: Room.xu)
        #expect(ids.count == 1 && ids != ["b"])
        #expect(await room.eventually { room.paper(Room.xu)?.highlights.count == 3 })
        #expect(room.mark("b") == lost)
    }

    /// The words around a highlight are only in the file that is gone, and the user should know why.
    @Test(arguments: [true, false]) func itSaysWhyHighlightsAreNotFound(isMissing: Bool) async throws {
        let room = try await Room(showsPages: true)
        room.picks = try await room.prepare()
        let old = room.root.appending(path: "\(Room.xu)/main.pdf")
        if isMissing { try FileManager.default.removeItem(at: old) } else { try Data("just words".utf8).write(to: old) }
        let form: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { form.count != nil })
        #expect(form.count?.lost == 2)
        #expect(form.outcome.contains { $0.contains("The earlier PDF \(isMissing ? "is not in its folder" : "is damaged")") })
        #expect(form.outcome.contains { $0.contains("Trash") } == !isMissing)
    }

    @Test func aPDFWithoutHighlightsIsReplacedToo() async throws {
        let room = try await Room(highlights: 0, showsPages: true)
        room.open(0)
        _ = try await room.pages()
        let file = room.root.appending(path: "\(room.key(0))/main.pdf")
        #expect(await room.eventually { room.shell.pageCounts.count(of: file) == 3 })
        room.picks = try room.pdf(pages: 7) { "Page \($0)" }
        let form: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { form.outcome.first == "This PDF has no highlights." })
        room.press("\r")
        #expect(await room.eventually { room.realReader?.pdf?.document.pageCount == 7 })
        #expect(await room.eventually { room.shell.pageCounts.count(of: file) == 7 })
    }

    @Test func aReplacementCanBeCalledOff() async throws {
        let room = try await Room(showsPages: true)
        let new = try await room.prepare()
        room.work.open(Room.xu)
        let part = try #require(room.paper(Room.xu)?.parts.first)
        // Nothing is waited for up to the key, so it is still looking.
        let form = ReplacePDF(part, of: Room.xu, with: new, in: room.work)
        room.shell.show(form, in: room.work)
        room.press(Room.escape)
        #expect(room.shell.form == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(form.count == nil && room.trashed.isEmpty && room.mark("b")?.notFound == nil)
        let bad = room.root.appending(path: ".bad.pdf")
        try Data("%PDF-1.7 and no more".utf8).write(to: bad)
        room.picks = bad
        let again: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { again.problem?.contains("cannot be read") == true })
        #expect(!again.canSubmit && again.status == nil)
        room.press("\r")
        #expect(room.trashed.isEmpty)
    }

    @Test func highlightsChangedMeanwhileAreLookedForAgain() async throws {
        let room = try await Room(showsPages: true)
        let new = try await room.prepare()
        room.work.open(Room.xu)
        let part = try #require(room.paper(Room.xu)?.parts.first)
        let form = ReplacePDF(part, of: Room.xu, with: new, in: room.work)
        room.shell.show(form, in: room.work)
        #expect(await room.eventually { form.count?.lost == 1 })
        // Changed in another program: one has another colour, and one that was not found is gone.
        let was = await room.work.store.paper(Room.xu)?.highlights ?? []
        var now = was.filter { $0.id == "a" }
        now[0].colour = 5
        try await room.work.store.setHighlights(now, was: was, in: Room.xu)
        form.submit()
        #expect(await room.eventually { form.problem != nil })
        #expect(form.count?.lost == 0 && room.trashed.isEmpty, "the user agreed to other numbers")
        form.submit()
        #expect(await room.eventually { room.mark("a")?.page == 1 && room.shell.form == nil })
        #expect(room.mark("a")?.colour == 5 && room.mark("b") == nil)
    }

    /// What was found belongs to the file that was searched, and not to whatever has its name by now.
    @Test func aFileThatChangedMeanwhileIsSearchedAgain() async throws {
        let room = try await Room(showsPages: true)
        let new = try await room.prepare()
        room.picks = new
        let form: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { form.count?.found == 1 })
        try SamplePDF.make(pages: 4) { $0 == 3 ? filler + passage + ". " + gone + "." : "Other words." }.write(to: new)
        room.press(Room.tab + "\r")
        #expect(await room.eventually { form.problem != nil })
        #expect(form.count?.found == 2 && room.trashed.isEmpty)
        room.press("\r")
        #expect(await room.eventually { room.mark("a")?.page == 3 && room.mark("b")?.page == 3 })
        #expect(room.mark("b")?.notFound == nil)
    }

    /// The first file is still being searched when the user closes the form and chooses another.
    @Test func aSecondFileIsNotMixedUpWithTheFirst() async throws {
        let room = try await Room(showsPages: true)
        let first = try await room.prepare()
        let second = try room.pdf("second.pdf", pages: 5) { $0 == 4 ? filler + gone + ". " + filler : "Other words." }
        room.picks = first
        try await room.form("replace-pdf", as: ReplacePDF.self)
        room.press(Room.escape)
        room.picks = second
        let form: ReplacePDF = try await room.form("replace-pdf")
        #expect(await room.eventually { form.count != nil })
        try await Task.sleep(for: .milliseconds(200))
        room.press(Room.tab + "\r")
        #expect(await room.eventually { room.mark("b")?.page == 4 })
        #expect(room.mark("a")?.notFound == true && room.mark("b")?.notFound == nil)
        #expect(FileManager.default.contentsEqual(atPath: room.root.appending(path: "\(Room.xu)/main.pdf").path, andPath: second.path))
    }

    @Test func whereTheEarlierPDFIsStaysInSight() async throws {
        let room = try await Room(showsPages: true)
        let new = try await room.prepare()
        let part = try #require(room.paper(Room.xu)?.parts.first)
        let words = LibraryError.changedOutside(file: "main.pdf", kept: "main (replaced 1).pdf")
        let form = ReplacePDF(part, of: Room.xu, with: new, in: room.work, replace: { _ in throw words })
        room.shell.show(form, in: room.work)
        #expect(await room.eventually { form.count != nil })
        form.submit()
        #expect(await room.eventually { room.work.notice != nil })
        #expect(room.shell.form == nil && room.work.notice == words.localizedDescription)
    }
}
