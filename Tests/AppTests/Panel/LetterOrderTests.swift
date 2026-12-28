import AppKit
import Observation
import Testing

@testable import App
@testable import PaperPanel

/// SwiftUI may bring the views up to date in the middle of a change, before the new words are
/// stored. A box that then got its old words back would have its caret one letter too far left.
extension AppTests {
    /// What SwiftUI does then, at the one moment that matters.
    @Test func aBoxBroughtUpToDateWhileALetterIsStoredKeepsItsCaret() async throws {
        let room = try await Room(papers: 1)
        room.open(0, highlight: "h1")
        room.press("i")
        let box = try #require(await room.box())
        let editor = try #require(box.delegate as? ThoughtEditor.Coordinator)
        let place = Thoughts.Place(paper: room.key(0), highlight: "h1"), thoughts = room.thoughts
        room.press("w")
        var turns = 0
        let comeRound: @MainActor () -> Void = {
            turns += 1
            editor.update(box)
        }
        withObservationTracking {
            _ = thoughts.text(at: place)
        } onChange: {
            MainActor.assumeIsolated { comeRound() }
        }
        room.press("a")
        #expect(turns == 1)
        #expect(box.selectedRange().location == 2)
        room.press("ter")
        #expect(box.string == "water" && thoughts.text(at: place) == "water")
    }

    /// As it was found: a thought is left, and the next is far down in another paper, whose rows
    /// come while the first is still being saved. How fast one has to type for it depends on the Mac.
    @Test(arguments: [10, 20, 30, 40]) func theLettersOfAFarThoughtStayInOrder(pause: Int) async throws {
        let room = try await Room(papers: 2, highlights: 60)
        room.open(1)
        room.open(0, highlight: "h3")
        try await Task.sleep(for: .milliseconds(300))
        room.press("i")
        _ = try #require(await room.box())
        room.press("a")
        try await Task.sleep(for: .milliseconds(45))
        room.press(Room.escape)
        let place = Thoughts.Place(paper: room.key(1), highlight: "h50")
        let before = room.thoughts.text(at: place)
        room.work.open(place.paper, highlight: place.highlight)
        room.window.catchUp()
        room.press("i")
        for letter in "water" {
            room.press(String(letter))
            try await Task.sleep(for: .milliseconds(pause))
        }
        #expect(await room.box() != nil)
        #expect(room.thoughts.text(at: place) == before + "water")
    }
    /// The same in the field of the palette.
    @Test func thePaletteKeepsALetterThatIsBeingStored() async throws {
        let room = try await Room(papers: 1)
        room.window.run("palette")
        #expect(await room.eventually { room.window.window.firstResponder is NSTextView })
        let palette = room.shell.palette
        let editor = try #require(room.window.window.firstResponder as? NSTextView)
        let field = try #require(editor.delegate as? NSTextField)
        let coordinator = try #require(field.delegate as? PaletteField.Coordinator)
        room.press("wr")
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        var turns = 0
        let comeRound: @MainActor () -> Void = {
            turns += 1
            coordinator.update(field)
        }
        withObservationTracking {
            _ = palette.query
        } onChange: {
            MainActor.assumeIsolated { comeRound() }
        }
        room.press("a")
        #expect(turns == 1)
        #expect(field.stringValue == "war" && editor.selectedRange().location == 2)
        room.press("te")
        #expect(field.stringValue == "water" && palette.query == "water")
    }

    /// The same in a form.
    @Test func aFormKeepsALetterThatIsBeingStored() async throws {
        let room = try await Room(papers: 1)
        let form = NameForm("Rename This PDF", "", name: "Name", text: "", in: room.work) { _ in }
        room.shell.show(form, in: room.work)
        #expect(await room.eventually { room.hasKeyboard })
        let editor = try #require(room.window.window.firstResponder as? NSTextView)
        let field = try #require(editor.delegate as? NSTextField)
        let coordinator = try #require(field.delegate as? FormInput.Coordinator)
        room.press("wr")
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        var turns = 0
        let comeRound: @MainActor () -> Void = {
            turns += 1
            coordinator.update(field)
        }
        withObservationTracking {
            _ = form.text
        } onChange: {
            MainActor.assumeIsolated { comeRound() }
        }
        room.press("a")
        #expect(turns == 1)
        #expect(field.stringValue == "war" && editor.selectedRange().location == 2)
        room.press("te")
        #expect(field.stringValue == "water" && form.text == "water")
        // What the form itself changes still reaches the field.
        form.text = "lake"
        #expect(await room.eventually { field.stringValue == "lake" })
    }
}
