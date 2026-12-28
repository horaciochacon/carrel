import AppKit
import Design
import Kit
import Library
import Support
import Testing

@testable import App
@testable import PaperPanel

extension Room {
    /// As a person types, with the app going on in between.
    func type(_ words: String) async throws {
        for letter in words {
            press(String(letter))
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    /// The scroll view of the panel.
    var panelList: NSScrollView? {
        views(NSScrollView.self).filter { $0.convert($0.bounds, to: nil).minX >= window.window.frame.width - Metrics.panelWidth }
            .max { $0.frame.height < $1.frame.height }
    }

    /// Scrolls the panel until the list has dropped the row with the box.
    func scrollAway(from box: ThoughtBox) async throws {
        let list = try #require(panelList)
        for _ in 0..<20 {
            list.contentView.scroll(to: NSPoint(x: 0, y: list.contentView.bounds.minY + 200))
            list.reflectScrolledClipView(list.contentView)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(await eventually { box.isGoing })
        // SwiftUI goes on updating a row it has taken out.
        try await Task.sleep(for: .milliseconds(100))
    }

    /// Whether the row with the ground of the current highlight is drawn in the panel.
    func showsCurrentRow() -> Bool {
        guard let content = window.window.contentView, let picture = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
            return false
        }
        content.cacheDisplay(in: content.bounds, to: picture)
        let scale = CGFloat(picture.pixelsWide) / content.bounds.width
        let x = Int((content.bounds.width - Metrics.panelWidth + 15) * scale)
        guard let card = picture.colorAt(x: x, y: 4) else { return false }
        let rows = stride(from: 0, to: picture.pixelsHigh, by: 2).filter { y in
            picture.colorAt(x: x, y: y).map { abs($0.brightnessComponent - card.brightnessComponent) > 0.02 } ?? false
        }
        return rows.count > 20
    }
}

extension AppTests {
    @Test(arguments: [12, 25, 60], [(false, true), (true, true), (false, false), (true, false)])
    func theBoxStaysWhileTheUserTypes(count: Int, how: (isOpenAlready: Bool, hasSameIDs: Bool)) async throws {
        let room = try await Room(highlights: count)
        let (first, key) = ("h\(count - 1)", room.key(1))
        var last = first
        if !how.hasSameIDs {
            // As the reader makes them, which is at random.
            last = "r\(count - 1)"
            let old = try #require(room.work.catalogue.paper(key)?.highlights)
            let new = old.enumerated().map { place, mark in
                Highlight(
                    id: "r\(place)", part: mark.part, page: mark.page, rects: mark.rects, start: mark.start, length: mark.length,
                    colour: mark.colour, text: mark.text, created: mark.created)
            }
            try await room.work.store.setHighlights(new, was: old, in: key)
            #expect(await room.eventually { room.work.catalogue.paper(key)?.highlights.last?.id == last })
        }
        if how.isOpenAlready {
            room.open(1)
            try await room.settle()
        }
        // The row at the same height in another paper, so that the list has it at hand.
        room.open(0, highlight: first)
        try await Task.sleep(for: .milliseconds(500))
        room.press("i")
        _ = await room.box()
        try await room.type("first")
        room.press(Room.escape)
        try await Task.sleep(for: .milliseconds(300))
        room.open(1, highlight: last)
        try await Task.sleep(for: .milliseconds(500))
        let before = room.thoughts.text(at: .init(paper: key, highlight: last))
        room.press("i")
        let box = try #require(await room.box())
        // Not even for a moment, although the words would be kept then too.
        var timesGone = 0
        box.cameOrWent = { [tell = box.cameOrWent] in
            if $0.isGoing { timesGone += 1 }
            tell($0)
        }
        try await room.type("next words")
        #expect((room.window.window.firstResponder as? ThoughtBox)?.string == before + "next words")
        #expect(timesGone == 0 && room.window.window.firstResponder === box)
        #expect(room.work.tabs.count == 2)
        room.press(Room.escape)
        #expect(await room.eventually { room.note(key).contains("next words") })
    }

    /// Whatever takes the box away, the letters after it are still words.
    @Test func lettersAfterALostBoxAreKept() async throws {
        let room = try await Room()
        let key = room.key(0)
        room.open(0, highlight: "h1")
        room.press("i")
        let box = try #require(await room.box())
        try await room.type("ne")
        box.removeFromSuperview()
        try await room.type("xt words")
        #expect(room.work.tabs.count == 1)
        #expect(await room.eventually { room.note(key).contains("next words") })
        #expect(
            await room.eventually {
                (room.window.window.firstResponder as? ThoughtBox)?.string == "next words"
                    || NoticeBar.texts(in: room.work).contains { $0.contains("next words") }
            })
    }

    /// The list makes only the rows in sight, and the user may look at another one while writing.
    @Test func scrollingAwayFromTheBoxLosesNothing() async throws {
        let room = try await Room(highlights: 150)
        room.open(0, highlight: "h1")
        room.press("i")
        let box = try #require(await room.box())
        try await room.type("ne")
        try await room.scrollAway(from: box)
        try await room.type("xt words")
        #expect(room.work.tabs.count == 1)
        #expect(await room.eventually { (room.window.window.firstResponder as? ThoughtBox)?.string == "next words" })
        #expect(await room.eventually { room.note(room.key(0)).contains("next words") })
    }

    @Test func thePaletteLeavesTheWordsOfAWaitingThought() async throws {
        let room = try await Room()
        let place = Thoughts.Place(paper: room.key(0), highlight: "new")
        room.open(0)
        room.work.currentHighlight = "new"
        room.press("iab")
        room.press("k", .command)
        #expect(room.shell.palette.isOpen)
        #expect(room.thoughts.writing == nil)
        #expect(room.thoughts.text(at: place) == "ab")
        // The row comes while the palette is open.
        try await room.addHighlight("new", to: room.key(0))
        room.press("xu")
        #expect(await room.eventually { room.shell.palette.query == "xu" })
        try await Task.sleep(for: .milliseconds(2300))
        #expect(room.shell.palette.isOpen && room.shell.palette.query == "xu")
        #expect(!(room.window.window.firstResponder is ThoughtBox))
        room.shell.palette.close()
        try await room.settle()
        room.press("i")
        #expect(await room.box()?.string == "ab")
    }

    @Test func unsavedWordsCanBeDiscarded() async throws {
        let room = try await Room()
        let key = room.key(0)
        room.open(0, highlight: "h1")
        room.press("i")
        _ = await room.box()
        try await room.type("or")
        try await room.removeHighlight("h1", from: key)
        try await room.type("phan")
        #expect(await room.eventually { room.work.unsaved.first?.words == "orphan" && room.thoughts.writing == nil })
        #expect(await !room.work.finish().isEmpty)
        final class Asked { var (question, answer) = ("", false) }
        let asked = Asked()
        room.work.confirm = {
            asked.question = $0.details; return asked.answer
        }
        let unsaved = try #require(room.work.unsaved.first)
        await room.work.discard(unsaved)
        #expect(asked.question.contains("orphan"))
        #expect(room.work.unsaved.count == 1)
        asked.answer = true
        await room.work.discard(unsaved)
        #expect(room.work.unsaved.isEmpty)
        #expect(await room.work.finish().isEmpty)
        // Nor does undo bring back what has nowhere to go.
        room.press("u")
        try await Task.sleep(for: .milliseconds(200))
        #expect(room.work.unsaved.isEmpty)
    }

    /// The list is for every feature, and a thought must not push out what another one put there.
    @Test func unsavedWordsOfAnotherFeatureStay() async throws {
        let room = try await Room()
        var (tried, isGivenUp) = (0, false)
        let work = room.work
        var other = Workspace.Unsaved(id: "h1", words: "from the reader", why: "The disk is full.") { tried += 1 }
        other.discard = {
            isGivenUp = true; work.setUnsaved([], of: "another")
        }
        work.setUnsaved([other], of: "another")
        room.open(0, highlight: "h1")
        room.press("i")
        _ = await room.box()
        room.lock(room.key(0))
        defer { room.lock(room.key(0), false) }
        room.press("mine")
        room.press(Room.escape)
        #expect(await room.eventually { work.unsaved.contains { $0.words == "mine" } })
        #expect(work.unsaved.contains { $0.words == "from the reader" })
        #expect(NoticeBar.texts(in: work).count == 2)
        // Both are told before the window closes or the library changes.
        let lost = await work.finish()
        #expect(lost.count { $0.contains("mine") } == 1 && lost.count { $0.contains("from the reader") } == 1)
        room.lock(room.key(0), false)
        work.unsaved.forEach { $0.tryAgain() }
        #expect(await room.eventually { !work.unsaved.contains { $0.words == "mine" } })
        #expect(tried == 1 && work.unsaved.map(\.words) == ["from the reader"])
        #expect(await work.finish().count == 1)
        work.confirm = { _ in true }
        if let first = work.unsaved.first { await work.discard(first) }
        #expect(isGivenUp && work.unsaved.isEmpty)
        #expect(await work.finish().isEmpty)
    }

    /// The keys that were held back until the box is there all come to it at once.
    @Test(arguments: [6, 40, 150]) func lettersKeepTheirOrder(count: Int) async throws {
        let room = try await Room(highlights: count)
        let (a, b) = ("h\(count * 2 / 5 * 2)", "h\(count * 2 / 5 * 2 - 1)")
        for number in [0, 1, 0] {
            room.open(number)
            try await room.settle()
        }
        for (number, id) in [(1, a), (0, b), (1, b), (0, a)] {
            let place = Thoughts.Place(paper: room.key(number), highlight: id)
            let before = room.thoughts.text(at: place)
            room.open(number, highlight: id)
            room.press("i")
            room.press("typed")
            _ = await room.box()
            room.press("!")
            #expect(room.thoughts.text(at: place) == before + "typed!")
            room.press(Room.escape)
            #expect(await room.eventually { room.note(place.paper).contains("typed!") })
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(room.work.tabs.count == 2)
    }

    /// SwiftUI brings the words round while a letter is in the box and nobody has heard of it yet.
    @Test func anUpdateInTheMiddleOfALetterWaits() async throws {
        let room = try await Room()
        room.open(0, highlight: "h1")
        room.press("i")
        let box = try #require(await room.box())
        let coordinator = try #require(box.delegate as? ThoughtEditor.Coordinator)
        room.press("ty")
        #expect(box.shouldChangeText(in: NSRange(location: 2, length: 0), replacementString: "p"))
        box.textStorage?.replaceCharacters(in: NSRange(location: 2, length: 0), with: "p")
        coordinator.update(box)
        #expect(box.string == "typ")
        box.didChangeText()
        #expect(room.thoughts.text(at: .init(paper: room.key(0), highlight: "h1")) == "typ")
        coordinator.update(box)
        #expect(box.string == "typ")
    }

    @Test(arguments: [false, true]) func aPaperOpensAtItsHighlight(isOpenAlready: Bool) async throws {
        let room = try await Room(highlights: 60)
        if isOpenAlready {
            room.open(1)
            try await room.settle()
        }
        room.open(0)
        try await room.settle()
        #expect(!room.showsCurrentRow())
        room.open(1, highlight: "h55")
        #expect(await room.eventually(within: .seconds(isOnSharedMac ? 20 : 2)) { room.showsCurrentRow() })
    }

    @Test func aNewHighlightComesIntoSight() async throws {
        let room = try await Room(papers: 1, highlights: 60)
        let key = room.key(0)
        room.open(0)
        try await room.settle()
        room.work.currentHighlight = "new"
        try await room.settle()
        try await room.addHighlight("new", to: key, start: 9000)
        #expect(await room.eventually(within: .seconds(isOnSharedMac ? 20 : 2)) { room.showsCurrentRow() })
    }
}
