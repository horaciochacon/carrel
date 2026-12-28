import AppKit
import Kit
import Library
import Testing

@testable import App
@testable import PaperPanel
@testable import Reader

extension Room {
    /// Waits for the pages of the tab on show, with their text.
    func pages() async throws -> ReaderController {
        #expect(await eventually { self.realReader?.pdf?.shownPages.isEmpty == false })
        let reader = try #require(realReader)
        for page in reader.pdf?.shownPages ?? [] { _ = await reader.pdf?.text(page) }
        window.catchUp()
        return reader
    }

    fileprivate func isOnPage(_ id: String) -> Bool {
        guard let pdf = realReader?.pdf, let mark = pdf.layer.highlight(id), let page = pdf.document.page(at: mark.page) else {
            return false
        }
        return mark.rects.map(\.frame).contains { pdf.view.isInSight($0, on: page) }
    }
}

// The window, the reader and the panel together, as the user has them.
extension AppTests {
    @Test func aPaperOpensAtItsHighlightInThePageAndThePanel() async throws {
        let room = try await Room(highlights: 60, showsPages: true)
        room.open(0, highlight: "h55")
        _ = try await room.pages()
        #expect(await room.eventually { room.isOnPage("h55") })
        #expect(room.realReader?.pdf?.view.position()?.page == 2)
        #expect(await room.eventually { room.showsCurrentRow() })
        // And again from another paper's tab.
        room.open(1)
        _ = try await room.pages()
        room.open(0, highlight: "h2")
        _ = try await room.pages()
        #expect(await room.eventually { room.isOnPage("h2") && room.showsCurrentRow() })
        #expect(room.work.registry.problems.isEmpty && room.shell.keys.problemsWithDefaults.isEmpty)
    }

    @Test func theRowOfANewHighlightComesIntoSight() async throws {
        let room = try await Room(highlights: 60, showsPages: true)
        let key = room.key(0)
        room.open(0)
        room.press("3G")
        let reader = try await room.pages()
        room.press("ve2")
        #expect(await room.eventually { room.work.catalogue.paper(key)?.highlights.count == 61 })
        let new = try #require(room.work.currentHighlight)
        #expect(reader.pdf?.layer.highlight(new)?.colour == 2)
        #expect(await room.eventually { room.showsCurrentRow() })
        #expect(room.work.focus == .reader)
    }

    @Test func aThoughtRightAfterHighlighting() async throws {
        let room = try await Room(highlights: 60, showsPages: true)
        let key = room.key(0)
        room.open(0)
        _ = try await room.pages()
        // In one go, before the highlight can be saved.
        room.press("ve1ijx")
        #expect(await room.box()?.string == "jx")
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains("jx") })
        #expect(room.work.focus == .reader && room.work.tabs.count == 1)
    }

    @Test func aTabKeepsItsPlace() async throws {
        let room = try await Room(showsPages: true)
        room.open(0)
        _ = try await room.pages()
        room.press("2Gjj")
        let place = try #require(room.realReader?.pdf?.view.position())
        #expect(place.page == 1)
        room.open(1)
        #expect(await room.eventually { room.realReader?.paper?.id == room.key(1) })
        _ = try await room.pages()
        room.press("gT")
        #expect(await room.eventually { room.realReader?.paper?.id == room.key(0) })
        _ = try await room.pages()
        let back = try #require(room.realReader?.pdf?.view.position())
        #expect(back.isSame(as: place))
    }

    @Test func aLostThoughtCanBeDiscardedAfterOneQuestion() async throws {
        let room = try await Room(showsPages: true)
        let key = room.key(0)
        room.open(0, highlight: "h0")
        _ = try await room.pages()
        var questions: [LossQuestion] = []
        room.work.confirm = {
            questions.append($0)
            return true
        }
        let edits = HighlightEdits.of(room.work)
        edits.beforeSavingHighlights = { [weak room] in room?.lock(key, true) }
        defer { room.lock(key, false) }
        room.press("dd")
        #expect(await room.eventually { !room.work.unsaved.isEmpty })
        let lost = try #require(room.work.unsaved.first)
        #expect(room.work.unsaved.count == 1 && lost.discard != nil)
        #expect(NoticeBar.texts(in: room.work).contains { $0.contains(lost.words) })
        questions = []
        await room.work.discard(lost)
        #expect(questions.count == 1 && room.work.unsaved.isEmpty)
        #expect(await room.work.finish().isEmpty)
    }

    /// A slip while text is selected must not close the paper.
    @Test func xClosesNoTabWhileTextIsSelected() async throws {
        let room = try await Room(showsPages: true)
        room.open(0)
        _ = try await room.pages()
        room.press("v")
        #expect(await room.eventually { room.work.mode == .select })
        room.press("x")
        #expect(room.work.tabs.count == 1 && room.work.mode == .select)
        room.press("w", .command)
        #expect(room.work.tabs.isEmpty)
        room.open(0)
        _ = try await room.pages()
        room.press("x")
        #expect(room.work.tabs.isEmpty)
    }

    /// Adding the PDF again would make another part, without the highlights.
    @Test func aPDFThatCannotBeShownNamesTheWayOut() async throws {
        let room = try await Room()
        let title = try #require(room.work.registry.command("replace-pdf")?.title)
        for problem in [PDFProblem.missing, .damaged, .locked] {
            let words = ReaderController.words(for: problem, with: "main.pdf").text
            #expect(words.contains("“\(title)” in the Paper menu") && words.contains("main.pdf") && !words.contains("add it"))
        }
    }
}
