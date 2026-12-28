import AppKit
import Foundation
import Kit
import Library
import Support
import Testing

@testable import Reader

// Finding, opening, and what stays in memory.
extension ReaderControllerTests {
    private static let towns = ["No such thing.", "One town here, one town there.", "Nothing.", "The last town."]

    private func type(_ text: String, in desk: Desk) {
        desk.reader.findBar.field.stringValue = text
        desk.reader.find(text)
    }

    private func send(_ command: Selector, in desk: Desk) {
        _ = desk.reader.findBar.control(desk.reader.findBar.field, textView: NSTextView(), doCommandBy: command)
    }

    @Test func findCountsAndGoesRound() async throws {
        let desk = try await Desk(pages: Self.towns)
        let bar = desk.reader.findBar
        desk.press("/")
        #expect(!bar.isHidden)
        #expect(bar.field.currentEditor() != nil && desk.window.firstResponder === bar.field.currentEditor())
        type("town", in: desk)
        #expect(await desk.eventually { bar.shownCount == "1 of 3" && desk.page == 1 })
        #expect(await desk.eventually { desk.pdf?.overlay(1)?.marks.match.count == 1 })
        #expect(desk.pdf?.overlay(1)?.marks.matches.count == 1)
        send(#selector(NSResponder.insertNewline(_:)), in: desk)
        #expect(bar.field.currentEditor() == nil && !bar.isHidden)

        desk.press("n")
        #expect(await desk.eventually { bar.shownCount == "2 of 3" })
        desk.press("n")
        #expect(await desk.eventually { bar.shownCount == "3 of 3" && desk.page == 3 })
        desk.press("n")
        #expect(await desk.eventually { bar.shownCount == "1 of 3" && desk.page == 1 })
        desk.press("N")
        #expect(await desk.eventually { bar.shownCount == "3 of 3" && desk.page == 3 })

        // The keys select from the match.
        #expect(await desk.eventually { desk.pdf?.caret?.page == 3 })
        desk.press("ve2")
        #expect(await desk.saved { $0.highlights.first?.text == "town" })
        #expect(await desk.eventually { desk.pdf?.overlay(3)?.marks.match.isEmpty == false })
        desk.press("<Esc>")
        #expect(bar.isHidden && desk.pdf?.overlay(3)?.marks.match.isEmpty == true)
        desk.press("<C-o>")
        #expect(desk.page == 0)
    }

    @Test func aNewQueryLeavesNothingOfTheOld() async throws {
        let desk = try await Desk(pages: Self.towns)
        desk.press("/")
        for text in ["t", "to", "town", "last"] { type(text, in: desk) }
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "1 of 1" && desk.page == 3 })
        #expect(desk.reader.finding?.pages.keys.sorted() == [3])
    }

    @Test func nothingFoundIsSaidAndEscapeGoesBack() async throws {
        let desk = try await Desk(pages: Self.towns)
        desk.press("2G")
        desk.press("/")
        type("last", in: desk)
        #expect(await desk.eventually { desk.page == 3 })
        type("lastly", in: desk)
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "Not found" })
        send(#selector(NSResponder.cancelOperation(_:)), in: desk)
        #expect(desk.reader.findBar.isHidden && desk.page == 1)
    }

    /// Ten pages with a match on those with the numbers 1, 4 and 7, counted from 0.
    private func deskAfterAFind() async throws -> Desk {
        let desk = try await Desk(pages: (0..<10).map { [1, 4, 7].contains($0) ? "Here is a town." : "Nothing on page \($0)." })
        desk.press("/")
        type("town", in: desk)
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "1 of 3" && desk.page == 1 })
        send(#selector(NSResponder.insertNewline(_:)), in: desk)
        return desk
    }

    @Test func aSecondFindBeginsWhereTheUserIsNow() async throws {
        let desk = try await deskAfterAFind()
        desk.press("6G/")
        let place = try #require(desk.view.position())
        // Every letter looks from page 5, and not from where the letter before it led.
        for text in ["to", "tow", "town"] {
            type(text, in: desk)
            #expect(await desk.eventually { desk.reader.finding?.isOver == true && desk.page != 5 })
        }
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "3 of 3" && desk.page == 7 })
        send(#selector(NSResponder.cancelOperation(_:)), in: desk)
        #expect(place.isSame(as: desk.view.position()))

        desk.press("/")
        type("town", in: desk)
        #expect(await desk.eventually { desk.page == 7 })
        send(#selector(NSResponder.insertNewline(_:)), in: desk)
        desk.press("<C-o>")
        #expect(place.isSame(as: desk.view.position()))
    }

    @Test func aClickOnThePageLeavesTheFieldAsReturnDoes() async throws {
        let desk = try await deskAfterAFind()
        desk.press("<Esc>6G/")
        type("town", in: desk)
        #expect(await desk.eventually { desk.page == 7 })
        try desk.click("Here", on: 7)
        #expect(desk.reader.looking.origin == nil && !desk.reader.findBar.isHidden)
        desk.press("<C-o>")
        #expect(desk.page == 5)
    }

    @Test func findingAgainBackwardsGoesBackwards() async throws {
        let desk = try await deskAfterAFind()
        desk.press("<Esc>6GN")
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "2 of 3" })
        #expect(await desk.eventually { desk.page == 4 })
        // Round the start of the PDF.
        desk.press("<Esc>gg2N")
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "2 of 3" && desk.page == 4 })
    }

    @Test func findingAgainCounts() async throws {
        let desk = try await deskAfterAFind()
        desk.press("<Esc>gg3n")
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "3 of 3" && desk.page == 7 })
        // From the match itself it goes on to the next one.
        desk.press("<Esc>n")
        #expect(await desk.eventually { desk.reader.findBar.shownCount == "1 of 3" && desk.page == 1 })
    }

    @Test(arguments: [("nn", 4), ("nnn", 7), ("2nn", 7), ("nN", 7), ("NN", 4), ("nnnn", 1)])
    func stepsBeforeTheFirstMatchCount(keys: String, page: Int) async throws {
        let desk = try await deskAfterAFind()
        desk.press("<Esc>gg" + keys)
        #expect(await desk.eventually { desk.reader.finding?.isOver == true && desk.page == page })
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.page == page)
    }

    @Test func matchesAreShownWhileTheRestIsRead() async throws {
        let desk = try await Desk(pages: Desk.pages(340).enumerated().map { [1, 2].contains($0) ? "A cow. " + $1 : $1 }, show: false)
        #expect(await desk.eventually { desk.pdf != nil })
        desk.press("/")
        type("cow", in: desk)
        var shown: [String] = []
        #expect(
            await desk.eventually {
                if shown.last != desk.reader.findBar.shownCount { shown.append(desk.reader.findBar.shownCount) }
                return desk.reader.finding?.isOver == true
            })
        #expect(shown.contains("1 of 2…"), "\(shown)")
    }

    @Test func aStepGoesOnlyToTheMatchThatIsNext() {
        var finding = Finding(query: "x", start: 5)
        finding.add([PageMatches(page: 5, ranges: [1..<2, 5..<6])])
        finding.begin { $0.range.lowerBound < 3 }
        #expect(finding.current == Finding.Match(page: 5, range: 5..<6))
        // What comes next is not known yet, and neither is the last one.
        finding.step(1)
        #expect(finding.current?.range == 5..<6)
        finding.add([PageMatches(page: 8, ranges: [0..<1])])
        #expect(finding.current?.page == 8)
        finding.step(1)
        finding.add([PageMatches(page: 2, ranges: [0..<1])])
        #expect(finding.current?.page == 2)
        finding.step(-3)
        #expect(finding.current == Finding.Match(page: 5, range: 1..<2))
        finding.step(-1)
        #expect(finding.current == Finding.Match(page: 5, range: 1..<2))
        finding.finish()
        #expect(finding.current?.page == 2)
    }

    /// The first match is still being looked for when the user goes elsewhere.
    @Test(arguments: ["n", "N", "nn", "3N"]) func aMatchThatComesLateDoesNotMoveTheUser(keys: String) async throws {
        let desk = try await deskAfterAFind()
        desk.press("<Esc>gg" + keys + "9G")
        #expect(await desk.eventually { desk.reader.finding?.isOver == true })
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.page == 8)
        // Asked for again, it goes there.
        desk.press("n")
        #expect(await desk.eventually { [1, 4, 7].contains(desk.page) })
    }

    @Test(arguments: ["100G", "<C-d>", "jj", "v"]) func aStepThatIsOwedEndsWhenTheUserGoesOn(keys: String) async throws {
        let desk = try await Desk(pages: Desk.pages(340).enumerated().map { [7, 200].contains($0) ? "A cow. " + $1 : $1 }, show: false)
        #expect(await desk.eventually { desk.pdf != nil })
        desk.press("/")
        type("cow", in: desk)
        #expect(await desk.eventually { desk.page == 7 && desk.pdf?.caret?.page == 7 })
        send(#selector(NSResponder.insertNewline(_:)), in: desk)
        desk.press("N" + keys)
        // Which one comes before the first is only known at the end.
        #expect(desk.reader.finding?.isOver == false)
        let place = try #require(desk.view.position())
        #expect(await desk.eventually { desk.reader.finding?.isOver == true })
        try await Task.sleep(for: .milliseconds(100))
        #expect(place.isSame(as: desk.view.position()))
    }

    @Test func findingAgainIsNoPlaceToComeBackTo() async throws {
        let desk = try await deskAfterAFind()
        desk.press("<Esc>ggn")
        #expect(await desk.eventually { desk.page == 1 })
        desk.press("9G/")
        send(#selector(NSResponder.cancelOperation(_:)), in: desk)
        #expect(desk.page == 8)
    }

    // MARK: Files

    @Test func aPDFThatCannotBeShownSaysWhy() async throws {
        let locked = try await Desk(pdf: SamplePDF.locked(password: "secret"), show: false)
        #expect(await locked.eventually { locked.reader.problem != nil })
        #expect(locked.reader.problem == .locked && locked.pdf == nil)
        let cut = try await Desk(pdf: SamplePDF.truncated(), show: false)
        #expect(await cut.eventually { cut.reader.problem != nil })
        #expect(cut.reader.problem == .damaged && cut.pdf == nil)
        let desk = try await Desk(show: false)
        try FileManager.default.removeItem(at: desk.file)
        OpenPDFs.of(desk.work).forget(desk.file)
        try desk.replaceReader()
        #expect(await desk.eventually { desk.reader.problem != nil })
        #expect(desk.reader.problem == .missing)
        // Keys do no harm here.
        desk.press("jv")
        #expect(desk.work.mode == .reader)
    }

    @Test func aDamagedFileThatIsPutRightCanBeTriedAgain() async throws {
        let desk = try await Desk(pdf: Data("not a PDF".utf8), show: false)
        #expect(await desk.eventually { desk.reader.problem != nil })
        try SamplePDF.make(pages: 2) { _ in "Whole again" }.write(to: desk.file)
        let part = try #require(try desk.paper.parts.first)
        desk.reader.show(paper: try desk.paper, part: part, position: nil)
        try await desk.ready()
        #expect(desk.reader.problem == nil)
    }

    @Test func aScanSaysHowItCanBeHighlighted() async throws {
        let desk = try await Desk(pdf: SamplePDF.withoutText(), show: false)
        #expect(await desk.eventually { desk.reader.shownHint == ReaderController.scanText })
        desk.press("v")
        #expect(desk.work.mode == .reader)
        desk.press("/")
        #expect(desk.reader.findBar.isHidden)
    }

    @Test func aSlowScanSaysSoToo() async throws {
        ReadingPDF.scanPause = .milliseconds(2600)
        defer { ReadingPDF.scanPause = .zero }
        let desk = try await Desk(pdf: SamplePDF.withoutText(), show: false)
        #expect(await desk.eventually(within: .seconds(isOnSharedMac ? 20 : 5)) { desk.reader.shownHint == ReaderController.scanText })
    }

    @Test func aReplacedPDFShowsAnew() async throws {
        let desk = try await Desk(pages: Desk.pages(5))
        desk.press("3G")
        try await Task.sleep(for: .milliseconds(20))
        try SamplePDF.make(pages: 7) { _ in "Another text altogether" }.write(to: desk.file)
        try desk.replaceReader()
        #expect(await desk.eventually { desk.pdf?.pageCount == 7 })
        #expect(desk.page == 2)
    }

    @Test func theLastTenPDFsStayInMemory() async throws {
        let desk = try await Desk(pages: Desk.pages(4))
        desk.press("3G")
        let first = desk.file
        let open = OpenPDFs.of(desk.work)
        for number in 0..<OpenPDFs.most {
            let copy = desk.root.appending(path: "copy.pdf")
            try SamplePDF.make(pages: 2) { _ in "Part \(number)" }.write(to: copy)
            let part = try await desk.work.store.addPDF(copy, label: "Part \(number)", to: Desk.key)
            #expect(await desk.saved { $0.parts.contains { $0.id == part.id } })
            desk.work.current?.part = part.id
            #expect(await desk.eventually { desk.pdf?.file.lastPathComponent == part.file })
        }
        #expect(open.files.count == OpenPDFs.most && !open.files.contains(first))
        desk.work.current?.part = "main"
        #expect(await desk.eventually { desk.pdf?.file == first })
        #expect(desk.page == 2)
        if let tab = desk.work.current { desk.work.close(tab) }
        Watch.catchUp()
        #expect(open.files.isEmpty)
    }

    @Test func anOldReaderDoesNotTakeThePlaceOfTheNew() async throws {
        let desk = try await Desk()
        let old = desk.reader
        try desk.replaceReader()
        #expect(desk.work.reader === desk.reader)
        old.view.removeFromSuperview()
        #expect(desk.work.reader === desk.reader)
        try await desk.ready()
        desk.press("2G")
        #expect(desk.page == 1)
    }

    @Test func theSelectionEndsWithItsPDF() async throws {
        let desk = try await Desk(appendix: Desk.pages(2))
        try desk.click("towns")
        desk.press("ve")
        desk.work.current?.part = "appendix"
        #expect(await desk.eventually { desk.pdf?.file.lastPathComponent == "appendix.pdf" })
        #expect(desk.work.mode == .reader && desk.reader.selection == nil)
    }

    // MARK: Speed

    @Test(.timed) func aLongPDFIsQuick() async throws {
        let desk = try await Desk(pages: Desk.pages(340), appendix: Desk.pages(3))
        let clock = ContinuousClock()
        func time(_ part: String) async -> Duration {
            let start = clock.now
            desk.work.current?.part = part
            Watch.catchUp()
            _ = await desk.eventually { desk.pdf?.file.lastPathComponent == "\(part).pdf" }
            return clock.now - start
        }
        _ = await time("appendix")
        let back = (await time("main"), await time("appendix"), await time("main"))
        // The limit is 50 ms; a debug build on a busy Mac gets some more.
        #expect(min(back.0, back.2) < .milliseconds(100))
        try desk.click("towns")
        desk.press("ve")
        let start = clock.now
        desk.press("1")
        #expect(clock.now - start < .milliseconds(60))
        #expect(desk.pdf?.document.page(at: 0)?.annotations.count == 1)
    }
}

@Test func matchesAreCountedInTheOrderOfThePages() {
    var finding = Finding(query: "town", start: 3)
    finding.add([PageMatches(page: 5, ranges: [0..<4, 8..<12])])
    finding.begin()
    #expect(finding.current == Finding.Match(page: 5, range: 0..<4))
    #expect(finding.text == "1 of 2…")
    finding.add([PageMatches(page: 1, ranges: [2..<6])])
    finding.finish()
    #expect(finding.text == "2 of 3")
    finding.step(1)
    #expect(finding.text == "3 of 3")
    finding.step(1)
    #expect(finding.current == Finding.Match(page: 1, range: 2..<6))
    finding.step(-1)
    #expect(finding.text == "3 of 3")
}
