import Foundation
import Kit
import Library
import Testing

@testable import Reader

/// What the user can do to a highlight.
enum Deed: CaseIterable { case add, delete, recolour }

/// What cannot be written: all of the paper's folder, only the highlights, only the note, or
/// everything from the moment the thought has gone.
enum Lock: CaseIterable { case folder, highlights, note, midway }

/// What happens to a highlight between Try Again and the next step.
enum Edit: CaseIterable { case nothing, thoughtOutside, thoughtHere, noThought, colourOutside, goneOutside }

// Undo and redo while the folder cannot be written.
extension ReaderControllerTests {
    private static let words = "Use this for the gap."

    private struct State: Equatable {
        var colours: [Int]
        var thoughts: [String]
        init(_ colours: [Int], _ thoughts: [String]) { (self.colours, self.thoughts) = (colours, thoughts) }
        init(_ paper: Paper?) { self.init(paper?.highlights.map(\.colour) ?? [], paper.map { Array($0.thoughts.values) } ?? []) }
    }

    private func set(_ lock: Lock, _ isLocked: Bool, on desk: Desk) {
        let edits = HighlightEdits.of(desk.work)
        edits.beforeSavingHighlights = {}
        switch lock {
        case .folder: desk.lock(isLocked)
        case .highlights: desk.lockHighlights(isLocked)
        case .note: desk.lockNote(isLocked)
        case .midway:
            if isLocked { edits.beforeSavingHighlights = { [weak desk] in desk?.lock(true) } } else { desk.lock(false) }
        }
    }

    /// - Parameter failing: which step fails: 0 for the deed, then undo, redo and undo.
    @Test(arguments: Deed.allCases, Lock.allCases) func noStepThatFailsLosesWords(deed: Deed, lock: Lock) async throws {
        for failing in 0...3 {
            let desk = try await Desk()
            let place: Comment = "\(deed), \(lock), step \(failing)"
            defer { set(lock, false, on: desk) }
            let undo = desk.work.undo
            try desk.click("towns")
            desk.press("ve2")
            #expect(await desk.saved { $0.highlights.count == 1 }, place)
            let id = try #require(desk.work.currentHighlight)
            _ = try await desk.work.store.setThought(Self.words, for: id, in: Desk.key, was: nil)
            #expect(await desk.saved { $0.thoughts.count == 1 }, place)
            let there = State([2], [Self.words])
            let (before, after) =
                switch deed {
                case .add: (State([], []), there)
                case .delete: (there, State([], []))
                case .recolour: (there, State([4], [Self.words]))
                }

            // To save again on an unlocked folder what failed on a locked one, a step is done twice.
            func take(_ step: Int) async throws {
                switch step {
                case 0 where deed == .delete:
                    desk.work.currentHighlight = id
                    await HighlightEdits.of(desk.work).remove(id, in: Desk.key)
                case 0 where deed == .recolour:
                    try desk.click("towns")
                    desk.press("ve4")
                case 0: break
                case 2: undo.redo()
                default: undo.undo()
                }
                _ = await HighlightEdits.of(desk.work).settled()
            }
            for step in 0...3 {
                let (old, new) = step % 2 == 0 ? (before, after) : (after, before)
                if step == failing, !(deed == .add && step == 0) {
                    set(lock, true, on: desk)
                    try await take(step)
                    // As it was, or what is missing is in sight, also for one who quits.
                    let stored = State(await desk.stored())
                    let hasWords = !(old.thoughts + new.thoughts).isEmpty
                    let isThere = stored.thoughts == [Self.words] || desk.work.unsaved.map(\.words) == [Self.words]
                    let isDone = stored == new
                    #expect(!hasWords || isThere || isDone && new.thoughts.isEmpty, place)
                    if stored.thoughts.isEmpty, !isDone || !new.thoughts.isEmpty {
                        #expect(await desk.work.finish().joined().contains(Self.words), place)
                    }
                    set(lock, false, on: desk)
                    // The same again, now that it can be saved.
                    if stored != new {
                        if stored.colours == new.colours { desk.work.unsaved.first?.tryAgain() } else { try await take(step) }
                        _ = await HighlightEdits.of(desk.work).settled()
                    }
                } else {
                    try await take(step)
                }
                #expect(State(await desk.stored()) == new, "\(place) at \(step)")
                #expect(await desk.saved { State($0) == new }, "\(place) at \(step)")
                #expect(desk.work.unsaved.isEmpty, "\(place) at \(step)")
            }
        }
    }

    /// A highlight with a thought that was undone, and could not be done again.
    private func deskAfterAFailedRedo() async throws -> (Desk, String) {
        let desk = try await Desk()
        let id = try await desk.highlight(withThought: Self.words)
        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.isEmpty })
        desk.lock(true)
        desk.work.undo.redo()
        _ = await HighlightEdits.of(desk.work).settled()
        #expect(desk.work.unsaved.map(\.words) == [Self.words])
        return (desk, id)
    }

    @Test func tryAgainBringsBackTheHighlightToo() async throws {
        let (desk, id) = try await deskAfterAFailedRedo()
        desk.lock(false)
        desk.work.unsaved.first?.tryAgain()
        #expect(await desk.saved { $0.highlights.map(\.id) == [id] && $0.thoughts[id] == Self.words })
        #expect(await desk.eventually { desk.work.unsaved.isEmpty })
        #expect(await desk.eventually { desk.pdf?.document.page(at: 0)?.annotations.count == 1 })
        // Redo has nothing left to do, and does no harm.
        desk.work.undo.redo()
        _ = await desk.work.finish()
        #expect(await desk.stored()?.highlights.count == 1)
        #expect(await desk.stored()?.thoughts[id] == Self.words)
    }

    @Test func quittingTriesOnceMore() async throws {
        let (desk, id) = try await deskAfterAFailedRedo()
        #expect(await desk.work.finish().joined().contains(Self.words))
        desk.lock(false)
        #expect(await desk.work.finish().isEmpty)
        #expect(await desk.stored()?.highlights.map(\.id) == [id])
        #expect(await desk.stored()?.thoughts[id] == Self.words)
    }

    /// The Mac forgets what can be done again as soon as something new can be undone.
    @Test func aFailedRedoLeavesTheOthersToBeDoneAgain() async throws {
        let desk = try await Desk()
        for (number, word) in ["towns", "rivers"].enumerated() {
            try desk.click(word)
            desk.press("ve2")
            #expect(await desk.saved { $0.highlights.count == number + 1 })
            let id = try #require(desk.work.currentHighlight)
            _ = try await desk.work.store.setThought("On \(word).", for: id, in: Desk.key, was: nil)
        }
        for left in [1, 0] {
            desk.work.undo.undo()
            #expect(await desk.saved { $0.highlights.count == left })
        }
        desk.lock(true)
        desk.work.undo.redo()
        _ = await HighlightEdits.of(desk.work).settled()
        desk.lock(false)
        for there in [1, 2] {
            desk.work.undo.redo()
            #expect(await desk.saved { $0.highlights.count == there && $0.thoughts.count == there })
        }
        #expect(try Set(desk.paper.thoughts.values) == ["On towns.", "On rivers."])
    }

    /// The deletion is asked for again before it is known that undoing it did not work.
    @Test func aRedoBeforeTheUndoHasFailed() async throws {
        let desk = try await Desk()
        let id = try await desk.highlight(withThought: Self.words)
        desk.press("dd")
        #expect(await desk.saved { $0.highlights.isEmpty })
        desk.lock(true)
        desk.work.undo.undo()
        desk.work.undo.redo()
        _ = await HighlightEdits.of(desk.work).settled()
        desk.lock(false)
        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.map(\.id) == [id] && $0.thoughts[id] == Self.words })
    }

    @Test func aLostThoughtCanBeGivenUp() async throws {
        let (desk, id) = try await deskAfterAFailedRedo()
        defer { desk.lock(false) }
        let entry = try #require(desk.work.unsaved.first)
        desk.answer = false
        await desk.work.discard(entry)
        #expect(desk.work.unsaved.count == 1)
        desk.answer = true
        await desk.work.discard(entry)
        #expect(desk.work.unsaved.isEmpty)
        #expect(await desk.work.finish().isEmpty)
        _ = id
    }

    @Test func aThoughtWhoseHighlightIsGoneCanBeGivenUp() async throws {
        let desk = try await Desk()
        _ = try await desk.highlight(withThought: Self.words)
        set(.midway, true, on: desk)
        desk.press("dd")
        #expect(await desk.eventually { !desk.work.unsaved.isEmpty })
        set(.midway, false, on: desk)
        let other = LibraryStore(root: desk.root)
        _ = await other.load()
        let marks = await other.paper(Desk.key)?.highlights ?? []
        try await other.setHighlights([], was: marks, in: Desk.key)
        #expect(await desk.saved { $0.highlights.isEmpty })
        desk.work.unsaved.first?.tryAgain()
        _ = await HighlightEdits.of(desk.work).settled()
        let entry = try #require(desk.work.unsaved.first)
        await desk.work.discard(entry)
        #expect(desk.work.unsaved.isEmpty)
    }

    /// Try Again has done what the failed step was for, which is still there to be done.
    @Test(arguments: Edit.allCases, [true, false]) func aStepAfterTryAgainKeepsWhatIsNewer(edit: Edit, isRedo: Bool) async throws {
        let desk = try await Desk()
        defer { desk.lock(false) }
        let undo = desk.work.undo, edits = HighlightEdits.of(desk.work)
        let id = try await desk.highlight(withThought: "Old.")
        func step() { if isRedo { undo.redo() } else { undo.undo() } }
        if isRedo { undo.undo() } else { await edits.remove(id, in: Desk.key) }
        #expect(await desk.saved { $0.highlights.isEmpty })
        desk.lock(true)
        step()
        await edits.settled()
        desk.lock(false)
        desk.work.unsaved.first?.tryAgain()
        #expect(await desk.saved { State($0) == State([2], ["Old."]) })
        #expect(await desk.eventually { desk.work.unsaved.isEmpty })

        let other = LibraryStore(root: desk.root)
        _ = await other.load()
        let marks = await other.paper(Desk.key)?.highlights ?? []
        var wanted = State([2], ["Old."])
        switch edit {
        case .nothing: break
        case .thoughtOutside, .thoughtHere:
            // The panel saves through the workspace's own store.
            let store = edit == .thoughtHere ? desk.work.store : other
            _ = try await store.setThought("New.", for: id, in: Desk.key, was: "Old.")
            wanted.thoughts = ["New."]
        case .noThought:
            _ = try await other.setThought(nil, for: id, in: Desk.key, was: "Old.")
            wanted.thoughts = []
        case .colourOutside:
            var changed = marks
            changed[0].colour = 5
            try await other.setHighlights(changed, was: marks, in: Desk.key)
            wanted.colours = [5]
        case .goneOutside:
            _ = try await other.setThought(nil, for: id, in: Desk.key, was: "Old.")
            try await other.setHighlights([], was: marks, in: Desk.key)
        }
        let now = edit == .goneOutside ? State([], []) : wanted
        #expect(await desk.saved { State($0) == now })

        step()
        await edits.settled()
        #expect(State(await desk.stored()) == wanted)
        #expect(await desk.saved { State($0) == wanted } && desk.work.unsaved.isEmpty)
        // The page shows it at once too.
        #expect(edits.highlights(of: try desk.paper).map(\.colour) == wanted.colours)

        // And there and back again, with what it says now.
        if isRedo { undo.undo() } else { undo.redo() }
        await edits.settled()
        #expect(State(await desk.stored()) == State([], []))
        step()
        await edits.settled()
        #expect(State(await desk.stored()) == wanted)
    }
}
