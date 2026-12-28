import AppKit
import Kit
import Library
import Support
import Testing

@testable import App
@testable import PaperPanel
@testable import Reader

/// Nothing may run on into a workspace that has ended, and no words may be dropped because it has.
extension AppTests {
    enum Stage: CaseIterable { case typed, saving, left, undone, highlightOnItsWay }

    @Test(arguments: Stage.allCases, [true, false])
    func wordsAreSafeWhenTheWorkspaceEnds(at stage: Stage, isLibraryThere: Bool) async throws {
        let root = try SampleLibrary.make(papers: 1, highlightsEach: 2)
        let away = root.deletingLastPathComponent().appending(path: root.lastPathComponent + "-away")
        defer { for folder in [root, away] { removeFolder(folder) } }
        let key = SampleLibrary.paper(0, highlights: 0).id
        let note = root.appending(path: "\(key)/\(key).md")
        func holds(_ words: String) -> Bool { (try? String(contentsOf: note, encoding: .utf8))?.contains(words) == true }
        weak var ended: Workspace?
        do {
            let window = try await Room.window(of: root, reader: FakeReader())
            let workspace = window.workspace, thoughts = Thoughts.of(workspace)
            ended = workspace
            await workspace.catalogue.loaded()
            workspace.open(key)
            var place = Thoughts.Place(paper: key, highlight: "h1")
            switch stage {
            case .typed: thoughts.typed("Last words", over: "", at: place)
            case .saving:
                // Work in front of it, so that the workspace goes while the store has the words.
                let store = workspace.store
                for number in 0..<300 { Task { try? await store.setGroups(["g\(number)"], was: [], of: key) } }
                thoughts.typed("Last words", over: "", at: place)
                try await Task.sleep(for: Thoughts.pause + .milliseconds(30))
            case .left:
                thoughts.typed("Last words", over: "", at: place)
                thoughts.saveNow(place)
            case .undone:
                workspace.currentHighlight = "h1"
                thoughts.write()
                thoughts.typed("First words", over: "", at: place)
                thoughts.leave()
                #expect(await eventually { holds("First words") })
                workspace.undo.undo()
                #expect(await eventually { !holds("First words") })
                workspace.undo.redo()
            case .highlightOnItsWay:
                let edits = HighlightEdits.of(workspace)
                edits.beforeSavingHighlights = { try? await Task.sleep(for: .milliseconds(150)) }
                let passage = Passage(page: 0, rects: [Rect(x: 1, y: 1, w: 9, h: 9)], range: nil, text: "new")
                place = Thoughts.Place(paper: key, highlight: try #require(edits.add([passage], colour: 1, part: "main", in: key).first))
                thoughts.typed("Last words", over: "", at: place)
                thoughts.saveNow(place)
            }
            if !isLibraryThere { try FileManager.default.moveItem(at: root, to: away) }
        }
        // It is not held for longer than its words are on their way.
        #expect(await eventually { ended == nil })
        if isLibraryThere { #expect(holds(stage == .undone ? "First words" : "Last words")) }
    }

    /// The user begins to write again while the last words are being saved. Later still, it would be too late.
    @Test(arguments: [true, false]) func lettersTypedWhileLeavingAreNotLost(leaves: Bool) async throws {
        let place = try Place()
        let session = try await place.opened()
        let other = try place.subfolder("Other")
        let window = try #require(session.controller)
        let workspace = window.workspace, thoughts = Thoughts.of(workspace)
        let key = try #require(workspace.catalogue.papers.first?.id)
        let note = place.folder.appending(path: "\(key)/\(key).md")
        workspace.open(key, highlight: "h1")
        window.catchUp()
        let at = Thoughts.Place(paper: key, highlight: "h1")
        func hasBox() async -> Bool {
            await eventually {
                window.window.contentView?.layoutSubtreeIfNeeded()
                return window.window.firstResponder is ThoughtBox
            }
        }
        window.window.press("i")
        #expect(await hasBox())
        window.window.press("a")
        // After the thoughts have had their turn, first with the window as usual and then for the last time.
        var turns = 0
        workspace.beforeClosing {
            turns += 1
            window.window.press("i")
            if turns == 1 { #expect(await hasBox()) }
            window.window.press(turns == 1 ? "b" : "c")
            return leaves ? nil : "Something else."
        }
        var isAsked = false
        workspace.confirm = { _ in
            isAsked = true
            return false
        }
        await session.change(to: other)
        #expect(turns == 2 && isAsked == !leaves && (session.controller === window) == !leaves)
        if leaves {
            #expect(try String(contentsOf: note, encoding: .utf8).contains("ab"))
            #expect(!thoughts.text(at: at).contains("c"))
        } else {
            // Pressed before the answer, and by now they would be commands.
            try await Task.sleep(for: .milliseconds(200))
            let text = try String(contentsOf: note, encoding: .utf8)
            #expect(text.contains("ab") && !text.contains("abc") && thoughts.writing == nil && workspace.tabs.count == 1)
        }
    }

    enum Leaving: CaseIterable { case quit, change }

    /// The user writes again after asking to leave, and the box comes only once the keyboard is held.
    @Test(arguments: Leaving.allCases, [(isNew: false, isCancelled: false), (true, false), (false, true), (true, true)])
    func lettersThatWaitForTheirBoxAreNotLost(leaving: Leaving, _ how: (isNew: Bool, isCancelled: Bool)) async throws {
        let place = try Place()
        let session = try await place.opened()
        let other = try place.subfolder("Other")
        let window = try #require(session.controller)
        let workspace = window.workspace, thoughts = Thoughts.of(workspace), edits = HighlightEdits.of(workspace)
        let key = try #require(workspace.catalogue.papers.first?.id)
        let note = place.folder.appending(path: "\(key)/\(key).md")
        func holds(_ words: String) -> Bool { (try? String(contentsOf: note, encoding: .utf8))?.contains(words) == true }
        workspace.open(key, highlight: "h1")
        window.catchUp()
        var id = "h1", turns = 0
        // The last to have its turn, so what is typed now waits until the thoughts have theirs again.
        workspace.beforeClosing {
            turns += 1
            if turns == 1 {
                if how.isNew {
                    edits.beforeSavingHighlights = { try? await Task.sleep(for: .milliseconds(150)) }
                    let passage = Passage(page: 0, rects: [Rect(x: 1, y: 1, w: 9, h: 9)], range: nil, text: "new")
                    id = edits.add([passage], colour: 1, part: "main", in: key).first ?? ""
                    workspace.currentHighlight = id
                    window.catchUp()
                }
                window.window.press("izqk")
                #expect(!(window.window.firstResponder is ThoughtBox))
            }
            return how.isCancelled ? "Something else." : nil
        }
        // The window lays itself out all the time, as on the screen.
        let drawing = Task {
            while !Task.isCancelled {
                window.window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        defer { drawing.cancel() }
        var details = ""
        workspace.confirm = {
            details = $0.details
            return false
        }
        switch leaving {
        case .quit: #expect(await session.mayQuit() == !how.isCancelled)
        case .change: await session.change(to: other)
        }
        #expect(turns == 2)
        #expect(await eventually { holds("zqk") } || details.contains("zqk"))
        if how.isCancelled {
            #expect(details == "Something else.")
            // It goes on in the same thought.
            window.window.press("i")
            #expect(
                await eventually {
                    window.window.contentView?.layoutSubtreeIfNeeded()
                    return window.window.firstResponder is ThoughtBox
                })
            window.window.press("j")
            #expect(thoughts.text(at: Thoughts.Place(paper: key, highlight: id)).contains("zqkj"))
        }
    }

    /// The same with a form that opens meanwhile and whose field takes a moment to come.
    @Test func lettersThatWaitForAFormAreNamed() async throws {
        let place = try Place()
        let session = try await place.opened()
        let window = try #require(session.controller)
        let workspace = window.workspace
        let form = NameForm("Rename This PDF", "", name: "Name", text: "", in: workspace) { _ in }
        var turns = 0
        workspace.beforeClosing {
            turns += 1
            guard turns == 1 else { return nil }
            Shell.of(workspace).show(form, in: workspace)
            window.catchUp()
            _ = window.window.makeFirstResponder(nil)
            workspace.expectText()
            window.window.press("zqk")
            #expect(workspace.isExpectingText && form.text.isEmpty)
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                form.showKeyboard()
            }
            return nil
        }
        var details = ""
        workspace.confirm = {
            details = $0.details
            return false
        }
        #expect(await session.mayQuit() == false)
        #expect(details.contains("zqk") && form.text == "zqk")
    }

    /// The first try fails, and the second does not.
    @Test func whatIsSavedInTheEndIsNotAskedAbout() async throws {
        let place = try Place()
        let session = try await place.opened()
        let workspace = try #require(session.controller?.workspace)
        let thoughts = Thoughts.of(workspace)
        let key = try #require(workspace.catalogue.papers.first?.id)
        let note = place.folder.appending(path: "\(key)/\(key).md"), aside = place.folder.appending(path: "aside.md")
        try FileManager.default.moveItem(at: note, to: aside)
        #expect(await eventually { workspace.catalogue.paper(key)?.note == .away })
        thoughts.typed("Last words", over: "", at: Thoughts.Place(paper: key, highlight: "h1"))
        var turns = 0
        workspace.beforeClosing {
            turns += 1
            if turns == 1 { try? FileManager.default.moveItem(at: aside, to: note) }
            return nil
        }
        workspace.confirm = {
            Issue.record("asked: \($0.details)")
            return false
        }
        #expect(await session.mayQuit())
        #expect(try String(contentsOf: note, encoding: .utf8).contains("Last words"))
    }

    /// The Mac may keep a view for a while after its window is gone.
    @Test func aBoxThatOutlivesItsWorkspaceDoesNothing() async throws {
        weak var ended: Workspace?
        var kept: (ThoughtBox, ThoughtEditor.Coordinator)?
        do {
            let room = try await Room(papers: 1)
            ended = room.work
            let place = Thoughts.Place(paper: room.key(0), highlight: "h1")
            let coordinator = ThoughtEditor.Coordinator(place: place, thoughts: room.thoughts)
            let box = ThoughtBox.make()
            box.delegate = coordinator
            kept = (box, coordinator)
        }
        #expect(await eventually { ended == nil })
        let (box, coordinator) = try #require(kept)
        box.insertText("late", replacementRange: NSRange(location: 0, length: 0))
        coordinator.textDidEndEditing(Notification(name: NSText.didEndEditingNotification, object: box))
        #expect(!coordinator.textView(box, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(coordinator.thoughts.isOver && box.string == "late")
    }
}
