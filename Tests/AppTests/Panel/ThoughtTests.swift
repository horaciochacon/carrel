import AppKit
import Kit
import Library
import Support
import Testing

@testable import App
@testable import PaperPanel

// In the sample, h0 has a thought and h1 has none.

extension AppTests {
    @Test func thoughtIsSaved() async throws {
        let room = try await Room()
        room.open(0, highlight: "h1")
        room.press("i")
        room.press("jx for the gap")
        #expect(await room.box()?.string == "jx for the gap")
        room.press(Room.escape)
        #expect(room.work.focus == .reader)
        #expect(room.work.tabs.count == 1)
        #expect(await room.eventually { room.note(room.key(0)).contains("jx for the gap") })
    }

    @Test func thoughtSavesWhileTyping() async throws {
        let room = try await Room()
        room.open(0, highlight: "h1")
        room.press("i")
        let box = try #require(await room.box())
        room.press("half a sentence")
        #expect(await room.eventually(within: .seconds(isOnSharedMac ? 10 : 1)) { room.note(room.key(0)).contains("half a sentence") })
        // The box is still there with the caret where it was.
        #expect(room.window.window.firstResponder === box)
        room.press(" and more")
        #expect(box.string == "half a sentence and more")
    }

    /// Without a pause between the letters, so that a crash takes no more than the last two seconds.
    @Test(arguments: [false, true]) func steadyTypingIsSavedToo(isEditedOutside: Bool) async throws {
        let room = try await Room()
        let key = room.key(0), note = room.root.appending(path: "\(room.key(0))/\(room.key(0)).md")
        let before = try #require(room.work.catalogue.paper(key)?.thoughts["h0"])
        room.open(0, highlight: "h0")
        room.press("i")
        let box = try #require(await room.box())
        // In the middle of what is there.
        box.setSelectedRange(NSRange(location: 2, length: 0))
        let start = String(before.prefix(2)), end = String(before.dropFirst(2))
        var typed = ""
        var saved: [String] = []
        var times: [ContinuousClock.Instant] = []
        // For a Mac that stands still now and then, both the typing and the time to save it are longer.
        let slack = Duration.seconds(isOnSharedMac ? 1.5 : 0)
        /// What was typed long enough ago to be in the note, however slow the Mac is.
        func due() -> String { String(typed.prefix(times.count { .now - $0 > .milliseconds(2400) + slack })) }
        func type(for time: Duration) async throws {
            let stop = ContinuousClock.now + time
            while ContinuousClock.now < stop {
                let letter = String("abcdefghij".randomElement() ?? "a")
                room.press(letter)
                typed += letter
                times.append(.now)
                #expect(box.selectedRange() == NSRange(location: 2 + typed.count, length: 0))
                #expect(room.window.window.firstResponder === box)
                try await Task.sleep(for: .milliseconds(60))
                let now = room.note(key)
                if now != saved.last { saved.append(now) }
            }
        }
        try await type(for: .milliseconds(2800) + slack)
        #expect(room.note(key).contains(start + due()) && !due().isEmpty)
        // Not with every letter either.
        #expect(saved.count <= 3)
        if isEditedOutside {
            let now = room.note(key)
            try Data(now.replacingOccurrences(of: end, with: end + " THEIRS").utf8).write(to: note)
        }
        try await type(for: .milliseconds(2400) + slack)
        #expect(room.note(key).contains(start + due()))
        // A letter still being composed is left alone by the save that comes meanwhile.
        room.press("x")
        typed += "x"
        box.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(2300))
        #expect(box.hasMarkedText())
        box.insertText("é", replacementRange: NSRange(location: NSNotFound, length: 0))
        typed += "é"
        #expect(!box.hasMarkedText() && box.string.hasPrefix(start + typed))
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains(start + typed + end) })
        #expect(room.note(key).contains("THEIRS") == isEditedOutside)
        // All of it is one step.
        room.press("u")
        #expect(await room.eventually { room.note(key).contains(before) })
        #expect(!room.note(key).contains(typed) && room.note(key).contains("THEIRS") == isEditedOutside)
    }

    @Test func thoughtChangesCanBeUndone() async throws {
        let room = try await Room()
        let before = try #require(room.work.catalogue.paper(room.key(0))?.thoughts["h0"])
        room.open(0, highlight: "h0")
        room.press("i")
        _ = await room.box()
        room.press(" ADDED")
        room.press(Room.escape)
        #expect(await room.eventually { room.note(room.key(0)).contains("ADDED") })
        room.press("u")
        #expect(await room.eventually { !room.note(room.key(0)).contains("ADDED") })
        #expect(room.note(room.key(0)).contains(before))
        room.press("r", .control)
        #expect(await room.eventually { room.note(room.key(0)).contains("ADDED") })
    }

    @Test func hiddenPanelOpensForAThoughtThenHides() async throws {
        let room = try await Room()
        room.open(0, highlight: "h1")
        room.work.showsPanel = false
        room.window.catchUp()
        room.press("i")
        #expect(room.work.showsPanel)
        _ = await room.box()
        room.press("quick")
        room.press(Room.escape)
        #expect(!room.work.showsPanel)
        #expect(await room.eventually { room.note(room.key(0)).contains("quick") })

        // One that was open stays open.
        room.work.showsPanel = true
        room.press("i")
        _ = await room.box()
        room.press(Room.escape)
        #expect(room.work.showsPanel)
    }

    @Test func keptBothIsPointedOut() async throws {
        let room = try await Room()
        let key = room.key(0)
        let before = try #require(room.work.catalogue.paper(key)?.thoughts["h0"])
        let place = Thoughts.Place(paper: key, highlight: "h0")
        room.open(0, highlight: "h0")
        room.press("i")
        let box = try #require(await room.box())
        room.press(" MINE")
        try room.changeOutside(key, before, to: "THEIRS")
        #expect(await room.eventually { room.thoughts.holdsBoth(at: place) })
        #expect(await room.eventually { room.note(key).contains("MINE") && room.note(key).contains("THEIRS") })
        #expect(await room.eventually { box.string.contains("MINE") && box.string.contains("THEIRS") })
        // Going on keeps both, and does not ask again.
        room.press(Room.escape)
        try await Task.sleep(for: .milliseconds(300))
        #expect(room.note(key).components(separatedBy: "THEIRS").count == 2)
        #expect(room.note(key).components(separatedBy: "MINE").count == 2)
    }

    @Test func aChangeOutsideDoesNotReplaceTyping() async throws {
        let room = try await Room()
        let key = room.key(0)
        room.open(0, highlight: "h1")
        room.press("i")
        let box = try #require(await room.box())
        room.press("one")
        // Another highlight's thought changes, which has the whole paper read again.
        try room.changeOutside(key, try #require(room.work.catalogue.paper(key)?.thoughts["h0"]), to: "ELSEWHERE")
        for _ in 0..<20 {
            room.press("a")
            try await Task.sleep(for: .milliseconds(30))
        }
        #expect(await room.eventually { room.work.catalogue.paper(key)?.thoughts["h0"] == "ELSEWHERE" })
        #expect(box.string == "one" + String(repeating: "a", count: 20))
        #expect(room.window.window.firstResponder === box)
    }

    @Test func typingOnKeepsWhatCameFromOutside() {
        let outside = Thoughts.outside("mine\n\ntheirs", after: "mine ")
        #expect(Thoughts.joined("mine and more", outside) == "mine and more\n\ntheirs")
        #expect(Thoughts.joined("", outside) == "theirs")
        #expect(Thoughts.joined("mine", Thoughts.outside("theirs", after: "")) == "mine\n\ntheirs")
    }

    @Test(arguments: ["paper", "tab closed", "quit"]) func leavingKeepsTheWords(how: String) async throws {
        let room = try await Room()
        room.open(0, highlight: "h1")
        room.press("i")
        _ = await room.box()
        room.press("not lost")
        switch how {
        case "paper": room.open(1)
        case "tab closed": if let tab = room.work.current { room.work.close(tab) }
        default: #expect(await room.work.finish().isEmpty)
        }
        if how == "quit" {
            #expect(room.note(room.key(0)).contains("not lost"))
        } else {
            #expect(await room.eventually { room.note(room.key(0)).contains("not lost") })
            #expect(room.thoughts.writing == nil)
        }
    }

    @Test func aThoughtThatCannotBeSavedStays() async throws {
        let room = try await Room()
        let key = room.key(0)
        room.open(0, highlight: "h1")
        room.press("i")
        _ = await room.box()
        room.lock(key)
        defer { room.lock(key, false) }
        room.press("precious")
        let place = Thoughts.Place(paper: key, highlight: "h1")
        #expect(await room.eventually { room.thoughts.problem(at: place) != nil })
        #expect(room.thoughts.text(at: place) == "precious")
        #expect(await room.work.finish().count == 1)
        room.lock(key, false)
        room.thoughts.saveNow(place)
        #expect(await room.eventually { room.note(key).contains("precious") })
    }
}
