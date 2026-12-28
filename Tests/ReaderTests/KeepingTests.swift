import AppKit
import Foundation
import Kit
import Library
import Support
import Testing

@testable import Reader

// What the user did must never get lost without a word.
extension ReaderControllerTests {
    @Test func aThoughtThatCannotBePutBackStaysInSight() async throws {
        let (desk, id) = try await Desk.withAThought()
        let edits = HighlightEdits.of(desk.work)
        edits.beforeSavingHighlights = { [weak desk] in desk?.lock(true) }
        defer { desk.lock(false) }
        desk.press("dd")
        #expect(await desk.eventually { !desk.work.unsaved.isEmpty })
        #expect(desk.work.unsaved.map(\.words) == ["Use this for the gap."])
        #expect(desk.work.notice?.hasPrefix("The highlight was not deleted.") == true)
        #expect(await desk.stored()?.highlights.map(\.id) == [id])
        #expect(await desk.stored()?.thoughts[id] == nil)
        // Quitting would lose it.
        #expect(await desk.work.finish().contains { $0.contains("Use this for the gap.") })

        // Those of the panel stay as they are.
        desk.work.setUnsaved([Workspace.Unsaved(id: "x", words: "Other words.", why: "") {}], of: "another")
        edits.beforeSavingHighlights = {}
        desk.lock(false)
        desk.work.unsaved.first?.tryAgain()
        #expect(await desk.saved { $0.thoughts[id] == "Use this for the gap." })
        #expect(await desk.eventually { desk.work.unsaved.map(\.words) == ["Other words."] })
        desk.work.setUnsaved([], of: "another")
        #expect(await desk.work.finish().isEmpty)
    }

    /// The words are nowhere but here, so they count as the thought of the highlight.
    @Test func deletingAgainAsksAboutWordsThatAreNotSaved() async throws {
        let (desk, id) = try await Desk.withAThought()
        let edits = HighlightEdits.of(desk.work)
        edits.beforeSavingHighlights = { [weak desk] in desk?.lock(true) }
        defer { desk.lock(false) }
        desk.press("dd")
        #expect(await desk.eventually { !desk.work.unsaved.isEmpty })
        edits.beforeSavingHighlights = {}
        desk.lock(false)
        #expect(desk.work.currentHighlight == nil)
        desk.work.currentHighlight = id
        desk.press("dd")
        #expect(await desk.saved { $0.highlights.isEmpty })
        #expect(desk.questions.count == 2 && desk.work.unsaved.isEmpty)
        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.map(\.id) == [id] && $0.thoughts[id] == "Use this for the gap." })
    }

    @Test func undoOfADeleteThatFailedLeavesTheNoteAlone() async throws {
        let (desk, id) = try await Desk.withAThought("Old words.")
        // Only the highlights cannot be saved, so the thought finds its way back.
        desk.lockHighlights(true)
        defer { desk.lockHighlights(false) }
        desk.press("dd")
        #expect(await desk.eventually { desk.work.notice != nil })
        #expect(await desk.saved { $0.thoughts[id] == "Old words." })
        #expect(desk.work.unsaved.isEmpty)
        desk.lockHighlights(false)
        _ = try await desk.work.store.setThought("New words.", for: id, in: Desk.key, was: "Old words.")
        #expect(await desk.saved { $0.thoughts[id] == "New words." })
        if desk.work.undo.canUndo { desk.work.undo.undo() }
        _ = await desk.work.finish()
        #expect(await desk.stored()?.thoughts[id] == "New words.")
        #expect(await desk.stored()?.highlights.map(\.id) == [id])
    }

    /// Undone before it was known that nothing had been deleted.
    @Test func undoOfADeleteThatIsStillFailing() async throws {
        let (desk, id) = try await Desk.withAThought("Old words.")
        let edits = HighlightEdits.of(desk.work)
        edits.beforeSavingHighlights = { [weak desk] in
            desk?.lock(true)
            desk?.work.undo.undo()
        }
        defer { desk.lock(false) }
        desk.press("dd")
        #expect(await desk.eventually { desk.work.notice != nil })
        _ = await desk.work.finish()
        #expect(await desk.stored()?.highlights.map(\.id) == [id])
        #expect(desk.work.unsaved.map(\.words) == ["Old words."])
        #expect(await desk.eventually { desk.pdf?.document.page(at: 0)?.annotations.count == 1 })
    }

    /// Or what was deleted would be out of reach for good.
    @Test func anUndoThatFailedCanBeAskedForAgain() async throws {
        let (desk, id) = try await Desk.withAThought()
        desk.press("dd")
        #expect(await desk.saved { $0.highlights.isEmpty })
        desk.lock(true)
        defer { desk.lock(false) }
        desk.work.undo.undo()
        #expect(await desk.eventually { desk.work.notice != nil })
        _ = await desk.work.finish()
        #expect(desk.pdf?.document.page(at: 0)?.annotations.isEmpty == true)
        desk.lock(false)
        #expect(desk.work.undo.undoActionName == "Delete Highlight")
        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.map(\.id) == [id] && $0.thoughts[id] == "Use this for the gap." })
    }

    @Test func undoOfADeleteTheUserRefusedDoesNothing() async throws {
        let desk = try await Desk()
        let id = try await desk.highlight(withThought: "Mine.")
        desk.answer = false
        desk.work.undo.undo()
        #expect(await desk.eventually { desk.questions.count == 1 })
        _ = await desk.work.finish()
        _ = try await desk.work.store.setThought("Mine, better.", for: id, in: Desk.key, was: "Mine.")
        if desk.work.undo.canRedo { desk.work.undo.redo() }
        _ = await desk.work.finish()
        #expect(await desk.stored()?.thoughts[id] == "Mine, better.")
        #expect(await desk.stored()?.highlights.count == 1)
    }

    // MARK: A highlight on its way

    // The text of a page the user has just jumped to is not there yet, so these all have to wait.

    @Test func aHighlightOutlivesASwitch() async throws {
        let desk = try await Desk(pages: Desk.pages(9), appendix: Desk.pages(2))
        desk.press("8Gvee2")
        #expect(desk.reader.pdf?.textIfThere(7) == nil)
        desk.work.current?.part = "appendix"
        Watch.catchUp()
        #expect(await desk.saved { $0.highlights.count == 1 })
        let highlight = try #require(try desk.paper.highlights.first)
        #expect(highlight.text == "Page 8" && highlight.part == "main" && highlight.page == 7 && highlight.colour == 2)
        #expect(desk.work.currentHighlight == nil)
    }

    @Test func aHighlightOutlivesAClick() async throws {
        let desk = try await Desk(pages: Desk.pages(9))
        desk.press("8Gvee3")
        try desk.click("rivers", on: 7)
        let caret = desk.pdf?.caret
        #expect(await desk.saved { $0.highlights.map(\.text) == ["Page 8"] })
        #expect(desk.pdf?.caret == caret && desk.work.currentHighlight == nil)
    }

    @Test func aHighlightOutlivesItsTab() async throws {
        let desk = try await Desk(pages: Desk.pages(9))
        desk.press("8Gvee3")
        if let tab = desk.work.current { desk.work.close(tab) }
        Watch.catchUp()
        #expect(await desk.work.finish().isEmpty)
        #expect(await desk.stored()?.highlights.map(\.text) == ["Page 8"])
    }

    @Test func quittingWaitsForAHighlight() async throws {
        let desk = try await Desk(pages: Desk.pages(9))
        desk.press("8Gvee3")
        #expect(await desk.work.finish().isEmpty)
        #expect(await desk.stored()?.highlights.map(\.text) == ["Page 8"])
    }

    @Test func fastTypingMakesTwoHighlights() async throws {
        let desk = try await Desk(pages: Desk.pages(9))
        desk.press("8Gvee1veee2")
        #expect(await desk.saved { $0.highlights.count == 2 })
        #expect(try desk.paper.highlights.map(\.text) == ["Page 8", "Page 8 begins"])
    }

    @Test func textThatComesLateDropsNoKeysForAnotherPDF() async throws {
        let desk = try await Desk(pages: Desk.pages(9), appendix: Desk.pages(9))
        desk.work.current?.part = "appendix"
        #expect(await desk.eventually { desk.pdf?.file.lastPathComponent == "appendix.pdf" })
        desk.work.current?.part = "main"
        #expect(await desk.eventually { desk.pdf?.file.lastPathComponent == "main.pdf" })
        desk.press("8Gv")
        desk.work.current?.part = "appendix"
        Watch.catchUp()
        #expect(desk.pdf?.file.lastPathComponent == "appendix.pdf")
        desk.press("6Gvee4")
        #expect(await desk.saved { $0.highlights.map(\.part) == ["appendix"] })
        #expect(try desk.paper.highlights.map(\.text) == ["Page 6"])
    }

    // MARK: The page stays where it is

    @Test func highlightingDoesNotMoveThePage() async throws {
        let desk = try await Desk(pages: ["Towns grow along the slow river", "banks and never far\nfrom water"])
        try desk.click("slow")
        desk.press("vjj")
        let place = desk.view.position()
        desk.press("2")
        Watch.catchUp()
        #expect(desk.view.position() == place)
        #expect(await desk.saved { $0.highlights.count == 2 })
        #expect(desk.work.currentHighlight == (try desk.paper.highlights.first?.id))
        #expect(desk.view.position() == place)
        desk.press("<C-o>")
        #expect(desk.view.position() == place)
    }

    @Test func aClickOnAHighlightDoesNotMoveThePage() async throws {
        let desk = try await Desk(pages: Desk.pages(3))
        try desk.click("towns")
        desk.press("vjjj1<Esc>")
        #expect(await desk.saved { $0.highlights.count == 1 })
        let highlight = try #require(try desk.paper.highlights.first)
        // Its first lines are above the window.
        let page = try #require(desk.pdf?.document.page(at: 0)), last = try #require(highlight.rects.last?.frame)
        desk.view.move(by: desk.view.convert(last, from: page).maxY - desk.view.bounds.maxY + 2)
        let place = desk.view.position()
        desk.click(CGPoint(x: last.minX + 4, y: last.minY + 2))
        Watch.catchUp()
        #expect(desk.work.currentHighlight == highlight.id)
        #expect(desk.view.position() == place)

        desk.press("<Esc>")
        let press = desk.event(.rightMouseDown, CGPoint(x: last.minX + 4, y: last.minY + 2), on: 0)
        #expect(desk.view.menu(for: press) != nil)
        Watch.catchUp()
        #expect(desk.work.currentHighlight == highlight.id && desk.view.position() == place)

        // Chosen in the panel, with a part of it in sight.
        desk.press("<Esc>")
        desk.work.currentHighlight = highlight.id
        Watch.catchUp()
        #expect(desk.view.position() == place)
    }

    // MARK: Sliding

    @Test(arguments: ["j", "gg", "G", "5G", "<C-o>"]) func aKeyEndsTheSlide(key: String) async throws {
        // The same keys without a slide show where they lead.
        let desk = try await Desk(pages: Desk.pages(9))
        desk.press("3G<C-d>" + key)
        let goal = try #require(desk.view.position())
        let other = try await Desk(pages: Desk.pages(9))
        other.press("3G")
        other.view.slidesUnseen = true
        other.press("<C-d>")
        try await Task.sleep(for: .milliseconds(50))
        other.press(key)
        try await Task.sleep(for: .milliseconds(400))
        let place = try #require(other.view.position())
        #expect(place.page == goal.page && abs((place.y ?? 0) - (goal.y ?? 0)) < 1)
    }

    @Test func aMatchEndsTheSlide() async throws {
        let desk = try await Desk(pages: (0..<9).map { $0 == 6 ? "The only town." : "Nothing." })
        desk.view.slidesUnseen = true
        desk.press("/")
        desk.reader.scroll(halfPages: 1)
        desk.reader.find("town")
        #expect(await desk.eventually(within: .milliseconds(isOnSharedMac ? 2_000 : 120)) { desk.page == 6 })
        try await Task.sleep(for: .milliseconds(400))
        #expect(desk.page == 6)
    }
}
