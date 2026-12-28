import Foundation
import Kit
import Support
import Testing

@testable import App
@testable import Reader

/// Which PDFs are in memory, so that going from tab to tab takes no time.
extension AppTests {
    private func files(_ room: Room, _ numbers: [Int]) -> Set<URL> {
        Set(numbers.map { room.root.appending(path: room.key($0)).appending(path: "main.pdf") })
    }

    @Test func theTabsNextToTheOneOnShowAreReadAhead() async throws {
        let room = try await Room(papers: 5, showsPages: true)
        // As they come back after a launch: nothing has been read.
        room.work.tabs = (0..<5).map { WorkspaceTab(paper: room.key($0), part: "main") }
        let pdfs = OpenPDFs.of(room.work)
        #expect(pdfs.files.isEmpty)
        room.open(0)
        #expect(await room.eventually { Set(pdfs.files) == files(room, [0, 1, 4]) })
        // The one on show is still the one that is kept longest.
        #expect(pdfs.files.last == files(room, [0]).first)
        #expect(room.work.shown?.paper == room.key(0))
        // Their pages are drawn too, which takes most of the time.
        let next = try #require(pdfs.pdf(files(room, [1]).first))
        #expect(await room.eventually { next.view.superview == nil && next.view.hasDrawnPages })
        room.window.run("next-tab")
        room.window.catchUp()
        #expect(room.realReader?.pdf === next)
        #expect(await room.eventually { Set(pdfs.files) == files(room, [0, 1, 2, 4]) })
    }

    @Test func aFullMemoryLeavesOnlyTheOneOnShow() async throws {
        let room = try await Room(papers: 3, showsPages: true)
        let pdfs = OpenPDFs.of(room.work)
        for number in 0..<3 {
            room.open(number)
            #expect(await room.eventually { room.realReader?.pdf != nil })
        }
        #expect(Set(pdfs.files) == files(room, [0, 1, 2]))
        pdfs.keepOnlyTheOneOnShow()
        #expect(Set(pdfs.files) == files(room, [2]))
        #expect(room.realReader?.pdf?.file == files(room, [2]).first)
        // The others come back when they are asked for.
        room.open(0)
        #expect(await room.eventually { room.realReader?.pdf?.file == files(room, [0]).first })
    }

    /// So long that reading it takes a while, in the place of a paper's own.
    private func makeLong(_ room: Room, _ number: Int) throws -> URL {
        let file = try #require(files(room, [number]).first)
        try SamplePDF.make(pages: 400) { "Page \($0) tells how towns grow along slow rivers." }.write(to: file)
        return file
    }

    /// The user passes through a tab whose PDF is still being read, and goes back.
    @Test func aFullMemoryLeavesTheOneOnShowAfterPassingThroughATab() async throws {
        let room = try await Room(papers: 2, showsPages: true)
        let long = try makeLong(room, 1)
        let pdfs = OpenPDFs.of(room.work)
        room.open(0)
        #expect(await room.eventually { room.realReader?.pdf != nil })
        for milliseconds in 0..<10 {
            pdfs.forget(long)
            room.open(1)
            try await Task.sleep(for: .milliseconds(milliseconds))
            room.open(0)
            // Until the reading that nobody waits for has ended.
            try await Task.sleep(for: .milliseconds(200))
            pdfs.keepOnlyTheOneOnShow()
            #expect(Set(pdfs.files) == files(room, [0]), "after \(milliseconds) ms")
            let pdf = try #require(room.realReader?.pdf, "after \(milliseconds) ms")
            #expect(pdf.view.window === room.window.window)
        }
        room.press("G")
        #expect(room.realReader?.pdf?.view.position()?.page == 2)
    }

    @Test func whatIsReadForATabThatWasLeftIsNotTheLatest() async throws {
        let room = try await Room(papers: 2, showsPages: true)
        let long = try makeLong(room, 1)
        room.open(0)
        #expect(await room.eventually { room.realReader?.pdf != nil })
        room.work.tabs.append(WorkspaceTab(paper: room.key(1), part: "main"))
        let pdfs = OpenPDFs.of(room.work)
        pdfs.forget(long)
        _ = try await pdfs.read(long, of: room.key(1))
        #expect(pdfs.files.last == files(room, [0]).first)
    }

    @Test(arguments: [true, false]) func aPaperClosedWhileItIsReadDoesNotStay(isAhead: Bool) async throws {
        let room = try await Room(papers: 2, showsPages: true)
        let long = try makeLong(room, 1)
        room.open(0)
        room.work.tabs.append(WorkspaceTab(paper: room.key(1), part: "main"))
        let pdfs = OpenPDFs.of(room.work)
        let reading = Task { try await pdfs.read(long, of: room.key(1), isAhead: isAhead) }
        await Task.yield()
        #expect(!pdfs.files.contains(long))
        room.work.close(paper: room.key(1))
        _ = try await reading.value
        #expect(!pdfs.files.contains(long))
    }

    /// As when memory runs short meanwhile.
    @Test func aReadingThatWasCancelledDoesNotStay() async throws {
        let room = try await Room(papers: 2, showsPages: true)
        let long = try makeLong(room, 1)
        room.open(0)
        room.work.tabs.append(WorkspaceTab(paper: room.key(1), part: "main"))
        let pdfs = OpenPDFs.of(room.work)
        let reading = Task { try await pdfs.read(long, of: room.key(1), isAhead: true) }
        await Task.yield()
        reading.cancel()
        _ = try await reading.value
        #expect(!pdfs.files.contains(long))
    }

    @Test func theLastTenStay() async throws {
        let room = try await Room(papers: 12, showsPages: true)
        let pdfs = OpenPDFs.of(room.work)
        for number in 0..<12 {
            room.open(number)
            #expect(await room.eventually { room.realReader?.pdf?.file == files(room, [number]).first })
        }
        #expect(pdfs.files == (2..<12).map { files(room, [$0]).first })
    }

    @Test func aWindowWithoutFramesIsAnError() async throws {
        let room = try await Room()
        let watch = Stopwatch(isVisible: true)
        watch.window = room.window.window
        await #expect(throws: Stopwatch.Covered.self) { _ = try await watch.nextFrame() }
    }

    @Test func anAppThatNeverRestsIsMeasuredAllTheSame() async throws {
        var used = 0.0
        let start = ContinuousClock.now
        try await Measure.waitForRest(atMost: .milliseconds(200), every: .milliseconds(20)) {
            used += 1
            return used
        }
        #expect(ContinuousClock.now - start < .seconds(isOnSharedMac ? 30 : 5))
        var asked = 0
        try await Measure.waitForRest(atMost: .seconds(60), every: .milliseconds(20)) {
            asked += 1
            return 3
        }
        #expect(asked == 3)
    }
}
