import AppKit
import Library
import Support
import Testing

@testable import App
@testable import Kit
@testable import PaperPanel

private let none = NSRange(location: NSNotFound, length: 0)

extension AppTests {
    @Test(arguments: [true, false]) func aLetterOnOlderWordsKeepsTheOutsideEdit(isComposing: Bool) async throws {
        let room = try await Room()
        let key = room.key(0)
        let before = try #require(room.work.catalogue.paper(key)?.thoughts["h0"])
        let place = Thoughts.Place(paper: key, highlight: "h0")
        room.open(0, highlight: "h0")
        room.press("i")
        let box = try #require(await room.box())
        room.press(" MINE")
        if isComposing { box.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: none) }
        let shown = box.string
        if !isComposing {
            // Holds the box back, as if SwiftUI had not come round to it yet, without the thought
            // hearing that anything is being composed.
            let delegate = box.delegate
            box.delegate = nil
            box.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
            box.delegate = delegate
        }
        try room.changeOutside(key, before, to: "THEIRS")
        #expect(await eventually(every: .zero) { room.thoughts.holdsBoth(at: place) })
        if isComposing { try await room.settle() }
        // The letter comes before the merged words have reached the box.
        #expect(!box.string.contains("THEIRS"))
        box.insertText("é", replacementRange: none)
        #expect(box.string == shown.replacingOccurrences(of: "´", with: "") + "é" || box.string.contains("THEIRS"))
        #expect(await room.eventually { room.note(key).contains("é") })
        #expect(room.note(key).contains("THEIRS"))
        #expect(await room.eventually { box.string.contains("THEIRS") })
        // And once more, from the box that has caught up.
        box.insertText("ß", replacementRange: none)
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains("ß") })
        #expect(room.note(key).components(separatedBy: "THEIRS").count == 2)
    }

    @Test(arguments: [true, false]) func undoAfterAMergeKeepsTheOutsideEdit(isLeftFirst: Bool) async throws {
        let room = try await Room()
        let key = room.key(0)
        let before = try #require(room.work.catalogue.paper(key)?.thoughts["h0"])
        room.open(0, highlight: "h0")
        room.press("i")
        _ = await room.box()
        room.press(" MINE")
        try room.changeOutside(key, before, to: "THEIRS")
        if !isLeftFirst { #expect(await room.eventually { room.note(key).contains("MINE") }) }
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains("MINE") && room.note(key).contains("THEIRS") })
        room.press("u")
        #expect(await room.eventually { !room.note(key).contains("MINE") })
        #expect(room.note(key).contains("THEIRS"))
        #expect(room.note(key).contains(before))
        room.press("r", .control)
        #expect(await room.eventually { room.note(key).contains("MINE") })
        #expect(room.note(key).components(separatedBy: "THEIRS").count == 2)
    }

    @Test func undoGoesToItsPaperFirst() async throws {
        let room = try await Room()
        room.open(0, highlight: "h0")
        room.press("i")
        _ = await room.box()
        room.press(" ADDED")
        room.press(Room.escape)
        #expect(await room.eventually { room.note(room.key(0)).contains("ADDED") })
        room.open(1)
        room.press("u")
        #expect(room.work.currentPaper?.id == room.key(0))
        #expect(room.work.currentHighlight == "h0")
        #expect(await room.eventually { !room.note(room.key(0)).contains("ADDED") })
    }

    @Test(arguments: [40, 150]) func aThoughtOnAHighlightJustMade(count: Int) async throws {
        let room = try await Room(papers: 1, highlights: count)
        let key = room.key(0)
        room.open(0)
        // So that the highlight comes long before the letters are given up, also on a slow Mac.
        room.work.patienceForText = .seconds(isOnSharedMac ? 15 : 2)
        // The reader says so at once, and saves after it.
        room.work.currentHighlight = "new"
        room.press("ijx words")
        try await Task.sleep(for: .milliseconds(1300))
        try await room.addHighlight("new", to: key)
        #expect(await room.box()?.string == "jx words")
        room.press(" and more")
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains("jx words and more") })
    }

    /// The highlight is still on its way to its file, so a warning would only flash and move the page.
    @Test func noWarningFlashesForAHighlightJustMade() async throws {
        let room = try await Room(papers: 1)
        let key = room.key(0)
        room.open(0)
        room.work.currentHighlight = "new"
        // Long enough for all that comes before the highlight, also on a slow Mac.
        room.thoughts.patienceForHighlight = .seconds(isOnSharedMac ? 15 : 1)
        room.press("iearly words")
        room.press(Room.escape)
        for _ in 0..<40 {
            #expect(room.work.unsaved.isEmpty)
            try await Task.sleep(for: .milliseconds(10))
        }
        // Whoever quits now is told at once.
        let start = ContinuousClock.now
        #expect(await room.work.finish().contains { $0.contains("early words") && $0.contains("no longer in the library") })
        #expect(ContinuousClock.now - start < .milliseconds(isOnSharedMac ? 5000 : 400))
        try await room.addHighlight("new", to: key)
        #expect(await room.eventually { room.note(key).contains("early words") })
        #expect(room.work.unsaved.isEmpty)
        #expect(await room.work.finish().isEmpty)
        // One that never comes is told of.
        room.thoughts.patienceForHighlight = .seconds(1)
        room.work.currentHighlight = "never"
        room.press("ilost words")
        room.press(Room.escape)
        #expect(await room.eventually { room.work.unsaved.first?.words == "lost words" })
    }

    @Test func lettersStayWhenNoBoxComes() async throws {
        let room = try await Room()
        room.open(0)
        room.work.currentHighlight = "never"
        room.press("ijx words")
        #expect(await room.eventually { room.thoughts.writing == nil })
        #expect(room.thoughts.text(at: .init(paper: room.key(0), highlight: "never")) == "jx words")
        #expect(room.work.tabs.count == 1)
        // The key works again.
        room.open(0, highlight: "h1")
        room.press("i")
        #expect(await room.box() != nil)
    }

    @Test(arguments: ["the app comes back", "the paper changes"]) func anUnsavedThoughtStaysInSight(and then: String) async throws {
        let room = try await Room()
        let key = room.key(0)
        let before = try #require(room.work.catalogue.paper(key)?.thoughts["h0"])
        room.open(0, highlight: "h1")
        room.press("i")
        _ = await room.box()
        room.lock(key)
        defer { room.lock(key, false) }
        room.press("precious")
        room.open(1)
        #expect(await room.eventually { NoticeBar.texts(in: room.work).contains { $0.contains("precious") } })
        room.lock(key, false)
        if then == "the paper changes" {
            try room.changeOutside(key, before, to: "OTHER")
        } else {
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApplication.shared)
        }
        #expect(await room.eventually { room.note(key).contains("precious") })
        #expect(await room.eventually { NoticeBar.texts(in: room.work).isEmpty })
    }

    @Test func aHighlightRemovedWhileTypingKeepsTheWords() async throws {
        let room = try await Room()
        let key = room.key(0)
        room.open(0, highlight: "h1")
        room.press("i")
        _ = await room.box()
        try await room.removeHighlight("h1", from: key)
        room.press("orphan")
        #expect(await room.eventually { NoticeBar.texts(in: room.work).contains { $0.contains("orphan") } })
        #expect(await room.eventually { room.thoughts.writing == nil })
    }

    @Test func menuKeysWorkInsideABox() async throws {
        let room = try await Room()
        room.open(0)
        room.open(1, highlight: "h1")
        room.press("i")
        _ = await room.box()
        room.press("kept")
        room.press("{", [.command, .shift])
        #expect(room.work.currentPaper?.id == room.key(0))
        #expect(await room.eventually { room.note(room.key(1)).contains("kept") })
        room.work.focus = .catalogue
        room.press("F", [.command, .shift])
        room.press("}", [.command, .shift])
        #expect(room.work.currentPaper?.id == room.key(1))
        room.press("i")
        room.press("F", [.command, .shift])
        room.press("w", .command)
        #expect(room.work.tabs.count == 1)
        // The key for reading is shown too.
        #expect(room.window.menu.commands.first { $0.command == "close-tab" }?.badge?.stringValue == "x")
    }

    @Test func aRowCanBePressedWithVoiceOver() async throws {
        let room = try await Room()
        room.window.window.contentView?.layoutSubtreeIfNeeded()
        let row = try #require(room.views(PaperCell.self).first)
        #expect(row.accessibilityPerformPress())
        #expect(room.work.currentPaper != nil)
    }
}

extension AppTests {
    /// A thought written while the note has lost its name waits, in sight, and goes into that note
    /// once it is back.
    @Test func aThoughtWaitsForARenamedNote() async throws {
        let room = try await Room()
        let key = room.key(0)
        let place = Thoughts.Place(paper: key, highlight: "h1")
        room.open(0, highlight: "h1")
        let folder = room.root.appending(path: key)
        let (note, other) = (folder.appending(path: "\(key).md"), folder.appending(path: "Renamed.md"))
        let before = try String(contentsOf: note, encoding: .utf8)
        try FileManager.default.moveItem(at: note, to: other)
        #expect(await room.eventually { room.paper(key)?.problems.contains { $0.contains("“Renamed.md”") } == true })
        #expect(try String(contentsOf: other, encoding: .utf8) == before)
        room.press("iWaiting words")
        #expect(await room.box() != nil)
        #expect(await room.eventually { room.thoughts.text(at: place).contains("Waiting words") })
        room.press(Room.escape)
        #expect(await room.eventually { room.work.unsaved.first?.why.contains("“Renamed.md”") == true })
        #expect(!FileManager.default.fileExists(atPath: note.path))
        let paper = try #require(room.paper(key))
        #expect(PaperHeader.remedy(for: paper.note) != nil)
        await PaperHeader.mend(paper, in: room.work)
        #expect(await room.eventually { room.note(key).contains("Waiting words") && room.work.unsaved.isEmpty })
        #expect(!FileManager.default.fileExists(atPath: other.path) && room.work.notice == nil)
    }
}
