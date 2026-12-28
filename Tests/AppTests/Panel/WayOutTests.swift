import AppKit
@testable import Kit
import Library
import Testing

@testable import App
@testable import PaperPanel

/// Where the writing of a thought can stand.
enum Standing: CaseIterable { case waiting, inTheBox, boxLost }

/// What can happen then.
enum Event: CaseIterable {
    case letter, escape, click, search, tab, paper, pdf, filter, panelHidden, otherHighlight
    case boxLost, boxBack, timeOut, palette, failedSave, highlightDeleted
}

@MainActor private final class Counter { var count = 0 }

/// A library with a key that does nothing but count, to see whether keys are commands.
@MainActor private func room(_ counter: Counter) async throws -> Room {
    try await Room(
        highlights: 150, features: [Feature(commands: [Command(id: "count", title: "Count", keys: ["z"]) { _, _ in counter.count += 1 }])])
}

extension AppTests {
    @Test(arguments: ["tab", "page", "panel", "highlight"]) func leavingALostBoxLeavesNothingBehind(how: String) async throws {
        let counter = Counter()
        let room = try await room(counter)
        let key = room.key(0)
        room.open(1)
        room.open(0, highlight: "h1")
        room.press("i")
        let box = try #require(await room.box())
        try await room.type("first words")
        try await room.scrollAway(from: box)
        #expect(room.thoughts.writing != nil)
        switch how {
        case "tab": room.open(1)
        case "page": _ = room.window.window.makeFirstResponder(room.window.centre.responder)
        case "panel": room.work.showsPanel = false
        default: room.work.currentHighlight = "h3"
        }
        room.press("z")
        #expect(counter.count == 1)
        #expect(room.thoughts.writing == nil && !room.work.isExpectingText)
        #expect(await room.eventually { room.note(key).contains("first words") })
        // And back again.
        room.open(0, highlight: "h1")
        try await room.settle()
        room.press("i")
        try await room.type(" xt words")
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains("first words xt words") })
        room.press("z")
        #expect(counter.count == 2)
    }

    /// From wherever, whatever happens: a key is a command or a letter of the thought, and no word
    /// goes without a notice.
    @Test(arguments: Standing.allCases, Event.allCases) func nothingIsLost(standing: Standing, event: Event) async throws {
        let counter = Counter()
        let room = try await room(counter)
        let key = room.key(0)
        let place = Thoughts.Place(paper: key, highlight: "h1")
        if event == .pdf { try await room.addAppendix(to: key) }
        room.open(1)
        room.open(0, highlight: "h1")
        try await room.settle()
        var words = "ab"
        room.press("i")
        if standing == .waiting {
            // The box comes only in the next turn of the main loop.
            room.press(words)
            #expect(room.window.window.firstResponder is ThoughtBox == false)
        } else {
            let box = try #require(await room.box())
            room.press(words)
            if standing == .boxLost { try await room.scrollAway(from: box) }
        }

        /// Whether the user has left the thought by this.
        var isOver = true
        defer { room.lock(key, false) }
        switch event {
        case .letter:
            room.press("c")
            words += "c"
            isOver = false
        case .escape: room.press(Room.escape)
        case .click: _ = room.window.window.makeFirstResponder(room.window.centre.responder)
        case .search: room.press("F", [.command, .shift])
        case .tab: room.open(1)
        case .paper: room.open(2)
        case .pdf:
            let other = try #require(room.work.catalogue.paper(key)?.parts.last?.id)
            room.work.open(key, part: other)
        case .filter:
            room.thoughts.showsOnlyThoughts = true
            isOver = false
        case .panelHidden: room.work.showsPanel = false
        case .otherHighlight: room.work.currentHighlight = "h3"
        case .boxLost, .boxBack:
            if standing != .boxLost, let box = await room.box() { try await room.scrollAway(from: box) }
            if event == .boxBack, let list = room.panelList {
                list.contentView.scroll(to: .zero)
                list.reflectScrolledClipView(list.contentView)
                try await room.settle()
            }
            isOver = false
        case .timeOut:
            try await Task.sleep(for: room.work.patienceForText + .milliseconds(200))
            isOver = false
        case .palette: room.press("k", .command)
        case .failedSave:
            room.lock(key)
            isOver = false
        case .highlightDeleted:
            try await room.removeHighlight("h1", from: key)
            #expect(await room.eventually { room.paper(key)?.highlights.contains { $0.id == "h1" } == false })
            isOver = false
        }

        // The next key, at once.
        room.press("z")
        switch event {
        case .search:
            let input = room.window.window.firstResponder as? NSTextView
            #expect(input?.string == "z")
            _ = room.window.window.makeFirstResponder(room.window.centre.responder)
        case .palette:
            #expect(await room.eventually { room.shell.palette.query == "z" })
            room.shell.palette.close()
        case _ where isOver: #expect(counter.count == 1)
        default:
            #expect(counter.count == 0)
            words += "z"
        }
        if isOver { #expect(room.thoughts.writing == nil && !room.work.isExpectingText) }
        #expect(
            await room.eventually {
                room.note(key).contains(words) || NoticeBar.texts(in: room.work).contains { $0.contains(words) }
            })
        #expect(room.thoughts.text(at: place) == words)

        // Whatever it was, the keyboard is alive afterwards and the next thought is whole.
        room.lock(key, false)
        room.thoughts.showsOnlyThoughts = false
        room.press(Room.escape)
        #expect(await room.eventually { room.thoughts.writing == nil && !room.work.isExpectingText })
        room.open(0, highlight: "h2")
        try await room.settle()
        let count = counter.count
        room.press("z")
        #expect(counter.count == count + 1)
        room.press("i")
        try await room.type("next")
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains("next") })
    }

    /// The key after Escape is a command, also when the box had not come yet.
    @Test(arguments: [0, 120]) func afterEscapeKeysAreCommands(pause: Int) async throws {
        let counter = Counter()
        let room = try await room(counter)
        let key = room.key(0)
        room.open(0)
        room.work.currentHighlight = "new"
        room.press("iab")
        room.press(Room.escape)
        try await Task.sleep(for: .milliseconds(pause))
        room.press("z")
        try await Task.sleep(for: .milliseconds(100))
        // The reader has saved the highlight only now.
        try await room.addHighlight("new", to: key)
        #expect(await room.eventually { room.note(key).contains("ab") })
        #expect(room.thoughts.text(at: .init(paper: key, highlight: "new")) == "ab")
        #expect(counter.count == 1)
        #expect(await room.eventually { NoticeBar.texts(in: room.work).isEmpty })
    }
}
