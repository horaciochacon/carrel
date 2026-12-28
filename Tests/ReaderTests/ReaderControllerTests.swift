import AppKit
import CryptoKit
import Foundation
import Kit
import Library
import PDFKit
import Support
import Testing

@testable import Reader

extension ReaderControllerTests {
    /// Or PDFKit goes on looking for forms after the tab is closed, and holds all its pages until then.
    @Test(.disabled(if: NSWorkspace.shared.isVoiceOverEnabled)) func pagesAreNotSearchedForForms() async throws {
        let desk = try await Desk()
        try #require(
            desk.view.responds(to: Selector(("setDocumentAnalysisEnabled:")))
                && desk.view.responds(to: Selector(("isDocumentAnalysisEnabled"))))
        #expect(desk.view.value(forKey: "documentAnalysisEnabled") as? Bool == false)
    }

    @Test func colourKeyMakesAHighlight() async throws {
        let desk = try await Desk()
        try desk.click("towns")
        desk.press("v")
        #expect(desk.work.mode == .select)
        desk.press("e2")
        #expect(desk.work.mode == .reader)
        #expect(await desk.saved { $0.highlights.count == 1 })
        let highlight = try #require(try desk.paper.highlights.first)
        #expect(highlight.colour == 2)
        #expect(highlight.text == "towns")
        #expect(highlight.page == 0 && highlight.part == "main" && highlight.length == 5)
        #expect(desk.work.currentHighlight == highlight.id)
        let box = try desk.place(of: "towns")
        #expect(highlight.rects.count == 1 && highlight.rects[0].frame.insetBy(dx: -1, dy: -1).contains(box.insetBy(dx: 1, dy: 1)))
    }

    @Test func readingKeysWorkRightAfterHighlighting() async throws {
        let desk = try await Desk()
        try desk.click("towns")
        desk.press("ve2")
        let before = try #require(desk.view.position()?.y)
        desk.press("j")
        #expect(try #require(desk.view.position()?.y) < before)
        #expect(await desk.saved { $0.highlights.count == 1 })
        #expect(await desk.stored()?.thoughts.isEmpty == true)
    }

    @Test func aHighlightShowsBeforeItIsSaved() async throws {
        let desk = try await Desk()
        let page = try #require(desk.pdf?.document.page(at: 0))
        try desk.click("towns")
        desk.press("ve")
        desk.press("4")
        // Nothing has been waited for, so the file cannot have it yet.
        #expect(page.annotations.count == 1)
        #expect(try desk.paper.highlights.isEmpty)
        #expect(await desk.saved { $0.highlights.count == 1 })
        #expect(page.annotations.count == 1)
    }

    @Test func returnUsesTheLastColour() async throws {
        let desk = try await Desk()
        try desk.click("towns")
        desk.press("ve2")
        try desk.click("rivers")
        desk.press("ve<CR>")
        #expect(await desk.saved { $0.highlights.count == 2 })
        #expect(try desk.paper.highlights.map(\.colour) == [2, 2])
        #expect(try desk.paper.highlights.map(\.text) == ["towns", "rivers"])
    }

    @Test func undoAndRedo() async throws {
        let desk = try await Desk()
        try desk.click("towns")
        desk.press("ve2")
        #expect(await desk.saved { $0.highlights.count == 1 })
        let highlight = try #require(try desk.paper.highlights.first)
        #expect(desk.work.undo.undoActionName == "Highlight")
        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.isEmpty })
        #expect(desk.pdf?.document.page(at: 0)?.annotations.isEmpty == true)
        desk.work.undo.redo()
        #expect(await desk.saved { $0.highlights == [highlight] })
        #expect(await desk.stored()?.highlights.map(\.id) == [highlight.id])
    }

    @Test func deletingWithAThoughtAsks() async throws {
        let (desk, id) = try await Desk.withAThought()

        desk.answer = false
        desk.press("dd")
        #expect(await desk.eventually { desk.questions.count == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(await desk.stored()?.highlights.count == 1)
        #expect(await desk.stored()?.thoughts[id] == "Use this for the gap.")

        desk.answer = true
        desk.press("dd")
        #expect(await desk.saved { $0.highlights.isEmpty && $0.thoughts.isEmpty })
        #expect(desk.questions.count == 2)
        #expect(desk.work.undo.undoActionName == "Delete Highlight")
        #expect(desk.work.currentHighlight == nil)

        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.map(\.id) == [id] && $0.thoughts[id] == "Use this for the gap." })
        // They agreed to this once.
        desk.work.undo.redo()
        #expect(await desk.saved { $0.highlights.isEmpty && $0.thoughts.isEmpty })
        #expect(desk.questions.count == 2)
    }

    @Test func deletingWithoutAThoughtDoesNotAsk() async throws {
        let desk = try await Desk()
        try desk.click("towns")
        desk.press("ve2")
        #expect(await desk.saved { $0.highlights.count == 1 })
        desk.press("dd")
        #expect(await desk.saved { $0.highlights.isEmpty })
        #expect(desk.questions.isEmpty)
    }

    /// The note may have got a thought since, and nobody asked the user about losing that.
    @Test func undoingAHighlightThatHasAThoughtAsks() async throws {
        let desk = try await Desk()
        let id = try await desk.highlight(withThought: "Mine.")
        desk.answer = false
        desk.work.undo.undo()
        #expect(await desk.eventually { desk.questions.count == 1 })
        #expect(await desk.eventually { desk.pdf?.document.page(at: 0)?.annotations.count == 1 })
        #expect(await desk.stored()?.thoughts[id] == "Mine.")
        #expect(await desk.stored()?.highlights.count == 1)
    }

    @Test func pdfFileIsUntouched() async throws {
        let desk = try await Desk()
        func digest() throws -> SHA256.Digest { SHA256.hash(data: try Data(contentsOf: desk.file)) }
        let before = try digest()
        try desk.click("towns")
        desk.press("vee3")
        desk.drag(from: CGPoint(x: 100, y: 600), to: CGPoint(x: 250, y: 500), .option)
        #expect(await desk.saved { $0.highlights.count == 2 })
        #expect(try digest() == before)
        // The document does not even know where its file is.
        #expect(desk.pdf?.document.documentURL == nil)
    }

    @Test func copyWithCitation() async throws {
        let desk = try await Desk(appendix: Desk.pages(2))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        desk.reader.pasteboard = board
        desk.press("2G")
        try await desk.ready()
        try desk.click("towns", on: 1)
        desk.press("vey")
        #expect(board.string(forType: .string) == "\"towns\" [@xu2020future, p. 2]")
        #expect(desk.work.mode == .reader)

        desk.press("ga")
        desk.work.current?.part = "appendix"
        #expect(await desk.eventually { desk.pdf?.file.lastPathComponent == "appendix.pdf" })
        try await desk.ready()
        try desk.click("rivers")
        desk.press("ve3")
        desk.press("y")
        #expect(board.string(forType: .string) == "\"rivers\" [@xu2020future, Appendix, p. 1]")
    }

    @Test func positionReturns() async throws {
        let desk = try await Desk(pages: Desk.pages(9), appendix: Desk.pages(3))
        desk.press("7Gjj")
        #expect(desk.page == 6)
        let place = try #require(desk.view.position()?.y)
        desk.work.current?.part = "appendix"
        #expect(await desk.eventually { desk.pdf?.file.lastPathComponent == "appendix.pdf" })
        #expect(desk.page == 0)
        #expect(desk.work.current?.positions["main"]?.page == 6)
        desk.work.current?.part = "main"
        #expect(await desk.eventually { desk.pdf?.file.lastPathComponent == "main.pdf" })
        #expect(desk.page == 6)
        #expect(abs(try #require(desk.view.position()?.y) - place) < 1)

        // Another reader, which knows only what the tab says.
        OpenPDFs.of(desk.work).forget(desk.file)
        try desk.replaceReader()
        try await desk.ready()
        #expect(desk.page == 6)
        #expect(abs(try #require(desk.view.position()?.y) - place) < 1)
    }
}
