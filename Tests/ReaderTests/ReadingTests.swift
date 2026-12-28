import AppKit
import Foundation
import Kit
import Library
import PDFKit
import Support
import Testing

@testable import Reader

// Moving, selecting and highlighting in the reader.
extension ReaderControllerTests {
    @Test func keysMoveThroughThePages() async throws {
        let desk = try await Desk(pages: Desk.pages(20))
        let top = try #require(desk.view.position()?.y)
        desk.press("j")
        let one = top - (try #require(desk.view.position()?.y))
        desk.press("5j")
        let six = top - (try #require(desk.view.position()?.y))
        // Each press ends on a whole pixel.
        #expect(abs(six - 6 * one) < 6 / desk.view.scaleFactor)
        desk.press("6k")
        #expect(abs(top - (try #require(desk.view.position()?.y))) < 1)
        desk.press("<C-d>")
        #expect(abs((top - (try #require(desk.view.position()?.y))) * desk.view.scaleFactor - 350) < 1)
        desk.press("<C-u>")
        desk.press("12G")
        #expect(desk.page == 11)
        #expect(desk.work.current?.positions["main"]?.page == 11)
        desk.press("G")
        #expect(desk.page == 19)
        desk.press("gg")
        #expect(desk.page == 0)
        desk.press("99G")
        #expect(desk.page == 19)

        desk.press("<C-o>")
        #expect(desk.page == 0)
        desk.press("2<C-o>")
        #expect(desk.page == 11)
        desk.press("<C-i>")
        #expect(desk.page == 19)
        desk.press("999999j")
        #expect(desk.page == 19)
    }

    @Test func scrollingOnOnePageTellsNobodyUntilItRests() async throws {
        let desk = try await Desk()
        #expect(await desk.eventually { desk.reader.isAtRest })
        var changes = 0
        let watch = Watch { [work = desk.work] in
            _ = work.tabs
            changes += 1
        }
        for _ in 0..<5 { desk.press("j") }
        #expect(changes == 1)
        #expect(await desk.eventually { changes == 2 })
        #expect(desk.work.current?.positions["main"] == desk.view.position())
        #expect(await desk.eventually { desk.reader.isAtRest })
        try await Task.sleep(for: .milliseconds(300))
        #expect(changes == 2)
        _ = watch
    }

    @Test func aSelectionGrowsWithTheKeys() async throws {
        let desk = try await Desk(pages: ["alpha beta gamma delta\nepsilon zeta eta theta\niota kappa lambda mu"])
        func chosen() async throws -> String {
            desk.press("1")
            #expect(await desk.saved { !$0.highlights.isEmpty })
            let text = try #require(try desk.paper.highlights.last?.text)
            desk.press("dd")
            #expect(await desk.saved { $0.highlights.isEmpty })
            return text
        }
        try desk.click("zeta")
        desk.press("vwe")
        #expect(try await chosen() == "zeta eta")
        try desk.click("zeta")
        desk.press("vb")
        #expect(try await chosen() == "epsilon z")
        try desk.click("zeta")
        desk.press("v$")
        #expect(try await chosen() == "zeta eta theta")
        try desk.click("zeta")
        desk.press("v0")
        #expect(try await chosen() == "epsilon z")
        try desk.click("gamma")
        desk.press("vjj0")
        #expect(try await chosen() == "gamma delta epsilon zeta eta theta i")
        try desk.click("zeta")
        desk.press("v}")
        #expect(try await chosen() == "zeta eta theta iota kappa lambda mu")
        try desk.click("alpha")
        // 1 to 6 are colours here, so counts begin at 7.
        desk.press("v7w")
        #expect(try await chosen() == "alpha beta gamma delta epsilon zeta eta t")
        try desk.click("alpha")
        desk.press("ve<Esc>")
        #expect(desk.work.mode == .reader)
        desk.press("2")
        #expect(try desk.paper.highlights.isEmpty)
    }

    @Test func aSelectionGoesOverAPageBreak() async throws {
        let desk = try await Desk(pages: ["Towns grow along the slow river", "banks and never far from water"])
        try desk.click("slow")
        desk.press("vj3")
        #expect(await desk.saved { $0.highlights.count == 2 })
        let both = try desk.paper.highlights
        #expect(both.map(\.page) == [0, 1])
        #expect(both[0].text == "slow river")
        #expect(both[1].text.hasPrefix("banks and"))
        // Together they are one thing to undo.
        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.isEmpty })
    }

    /// Nothing may be lost when the user types faster than a page can be read.
    @Test func keysWaitForTheTextOfThePage() async throws {
        let desk = try await Desk(show: false)
        #expect(await desk.eventually { desk.pdf != nil })
        desk.press("v")
        #expect(desk.work.mode == .select)
        desk.press("ee2")
        #expect(desk.work.mode == .reader)
        #expect(await desk.saved { $0.highlights.count == 1 })
        #expect(try desk.paper.highlights.first?.text == "Page 1")
    }

    @Test func theMouseSelectsAndOffersColours() async throws {
        let desk = try await Desk()
        let from = try desk.place(of: "begins"), to = try desk.place(of: "Sentence")
        desk.drag(from: CGPoint(x: from.minX + 0.5, y: from.midY), to: CGPoint(x: to.maxX - 0.5, y: to.midY))
        #expect(desk.work.mode == .select)
        #expect(!desk.reader.stripHost.isHidden)
        let strip = desk.reader.stripHost.frame.insetBy(dx: ColourStrip.margin, dy: ColourStrip.margin)
        let page = try #require(desk.pdf?.document.page(at: 0))
        #expect(desk.reader.view.bounds.contains(strip))
        #expect(!strip.intersects(desk.view.convert(from.union(to), from: page)))
        desk.press("5")
        #expect(desk.reader.stripHost.isHidden && desk.view.currentSelection == nil)
        #expect(await desk.saved { $0.highlights.count == 1 })
        #expect(try desk.paper.highlights.first?.text == "begins here. Sentence")
        #expect(try desk.paper.highlights.first?.colour == 5)
    }

    @Test func theColoursComeBackWithTheSelection() async throws {
        let desk = try await Desk()
        let from = try desk.place(of: "begins")
        desk.drag(from: CGPoint(x: from.minX + 0.5, y: from.midY), to: CGPoint(x: from.maxX - 0.5, y: from.midY))
        let place = desk.reader.stripHost.frame
        #expect(!desk.reader.stripHost.isHidden)
        desk.view.goToEnd()
        #expect(desk.reader.stripHost.isHidden)
        desk.view.goToStart()
        #expect(!desk.reader.stripHost.isHidden)
        let now = desk.reader.stripHost.frame
        #expect(abs(now.minX - place.minX) < 1 && abs(now.minY - place.minY) < 1)
        // Not once the selection is gone.
        desk.press("<Esc>")
        desk.view.goToEnd()
        desk.view.goToStart()
        #expect(desk.reader.stripHost.isHidden)
    }

    @Test func theKeysGoOnWithWhatTheMouseChose() async throws {
        let desk = try await Desk()
        let from = try desk.place(of: "begins")
        desk.drag(from: CGPoint(x: from.minX + 0.5, y: from.midY), to: CGPoint(x: from.maxX - 0.5, y: from.midY))
        desk.press("ve")
        #expect(desk.work.mode == .select && desk.reader.stripHost.isHidden)
        desk.press("1")
        #expect(await desk.saved { $0.highlights.first?.text == "begins here" })
    }

    @Test func optionDragHighlightsAnArea() async throws {
        let desk = try await Desk(pages: [""])
        desk.drag(from: CGPoint(x: 120, y: 700), to: CGPoint(x: 260, y: 600), .option)
        #expect(await desk.saved { $0.highlights.count == 1 })
        let area = try #require(try desk.paper.highlights.first)
        #expect(area.text.isEmpty && area.start == nil && area.length == nil)
        let box = try #require(area.rects.first).frame
        #expect(abs(box.minX - 120) < 0.5 && abs(box.maxX - 260) < 0.5 && abs(box.minY - 600) < 0.5 && abs(box.maxY - 700) < 0.5)
        // A mere click with the key held is no area.
        desk.drag(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 300, y: 300), .option)
        try await Task.sleep(for: .milliseconds(50))
        #expect(try desk.paper.highlights.count == 1)
        desk.click(CGPoint(x: 200, y: 650))
        #expect(desk.work.currentHighlight == area.id)
    }

    @Test func aClickAndThePanelAgreeOnTheCurrentHighlight() async throws {
        let desk = try await Desk(pages: Desk.pages(9))
        try desk.click("towns")
        desk.press("ve1")
        desk.press("7G")
        try await desk.ready()
        try desk.click("rivers", on: 6)
        desk.press("ve2")
        #expect(await desk.saved { $0.highlights.count == 2 })
        let (first, second) = (try desk.paper.highlights[0].id, try desk.paper.highlights[1].id)

        desk.press("gg")
        try desk.click("towns")
        #expect(desk.work.currentHighlight == first)
        #expect(await desk.eventually { desk.pdf?.overlay(0)?.marks.current.count == 1 })
        try desk.click("begins")
        #expect(desk.work.currentHighlight == nil)

        // As the panel does.
        desk.work.open(Desk.key, highlight: second)
        #expect(desk.page == 6)
        // The current highlight does not hold the user back, and `]` begins at what is in sight.
        desk.press("gg")
        Watch.catchUp()
        #expect(desk.page == 0 && desk.work.currentHighlight == second)
        desk.press("]")
        #expect(desk.work.currentHighlight == first && desk.page == 0)
        desk.press("]")
        #expect(desk.work.currentHighlight == second && desk.page == 6)
        desk.press("[")
        #expect(desk.work.currentHighlight == first && desk.page == 0)
    }

    @Test func aCurrentHighlightDoesNotHoldTheUser() async throws {
        let desk = try await Desk(pages: Desk.pages(9))
        desk.press("7G")
        try await desk.ready()
        try desk.click("rivers", on: 6)
        desk.press("ve2")
        #expect(await desk.saved { $0.highlights.count == 1 })
        desk.press("<Esc>gg")
        // Chosen in the panel, so the page had to go there.
        desk.work.currentHighlight = try desk.paper.highlights.first?.id
        Watch.catchUp()
        #expect(desk.page == 6)
        desk.press("3G")
        Watch.catchUp()
        #expect(desk.page == 2 && desk.work.currentHighlight != nil)
    }

    @Test func theSamePassageOnlyChangesItsColour() async throws {
        let desk = try await Desk()
        try desk.click("towns")
        desk.press("ve1")
        // The Mac undoes together what happens in one go, which two key presses of a user never do.
        #expect(await desk.saved { $0.highlights.map(\.colour) == [1] })
        try desk.click("towns")
        desk.press("ve4")
        #expect(await desk.saved { $0.highlights.map(\.colour) == [4] })
        desk.work.undo.undo()
        #expect(await desk.saved { $0.highlights.map(\.colour) == [1] })
    }

    @Test func changesFromOutsideShowOnThePage() async throws {
        let desk = try await Desk()
        let page = try #require(desk.pdf?.document.page(at: 0))
        let mark = Highlight(
            id: "zz9", part: "main", page: 0, rects: [Rect(x: 60, y: 700, w: 100, h: 12)], start: 5, length: 9, colour: 3,
            text: "elsewhere", created: Date())
        let other = LibraryStore(root: desk.root)
        _ = await other.load()
        try await other.setHighlights([mark], was: [], in: Desk.key)
        #expect(await desk.eventually { page.annotations.count == 1 })
        try await other.setHighlights([], was: [mark], in: Desk.key)
        #expect(await desk.eventually { page.annotations.isEmpty })
    }

    @Test func aHighlightThatCannotBeSavedIsTakenBackAloud() async throws {
        let desk = try await Desk()
        let folder = desk.root.appending(path: Desk.key)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        try desk.click("towns")
        desk.press("ve1")
        #expect(desk.pdf?.document.page(at: 0)?.annotations.count == 1)
        #expect(await desk.eventually { desk.work.notice != nil })
        #expect(desk.work.notice?.hasPrefix("The highlight was not saved") == true)
        #expect(await desk.eventually { desk.pdf?.document.page(at: 0)?.annotations.isEmpty == true })
    }

    @Test func marksOfOtherAppsAreLeftAlone() async throws {
        let document = try #require(PDFDocument(data: SamplePDF.make { _ in Desk.pages(1)[0] }))
        let theirs = PDFAnnotation(bounds: CGRect(x: 60, y: 760, width: 100, height: 14), forType: .highlight, withProperties: nil)
        document.page(at: 0)?.addAnnotation(theirs)
        let desk = try await Desk(pdf: document.dataRepresentation())
        #expect(desk.pdf?.document.page(at: 0)?.annotations.count == 1)
        #expect(try desk.paper.highlights.isEmpty)
        desk.click(CGPoint(x: 80, y: 766))
        #expect(desk.work.currentHighlight == nil)
        #expect(desk.pdf?.document.page(at: 0)?.annotations.count == 1)
    }

    @Test(arguments: [(0, nil), (90, nil), (180, nil), (270, nil), (0, CGRect(x: 40, y: 50, width: 500, height: 740))] as [(Int, CGRect?)])
    func turnedAndCutPagesWorkTheSame(degrees: Int, crop: CGRect?) async throws {
        let plain = try SamplePDF.make(pages: 4) { Desk.pages(4)[$0] }
        let desk = try await Desk(pdf: SamplePDF.turned(plain, by: degrees, crop: crop))
        let first = try #require(desk.pdf?.document.page(at: 0))
        let top = desk.view.convert(first.bounds(for: .cropBox), from: first).maxY
        #expect(top < desk.view.bounds.maxY && top > desk.view.bounds.maxY - 20, "It opens at the top of the first page")
        try desk.click("rivers")
        desk.press("ve2")
        #expect(await desk.saved { $0.highlights.count == 1 })
        let highlight = try #require(try desk.paper.highlights.first)
        #expect(highlight.text == "rivers")
        // The frame on the overlay has to lie where PDFKit puts the word.
        let page = try #require(desk.pdf?.document.page(at: 0)), overlay = try #require(desk.pdf?.overlay(0))
        let word = overlay.convert(desk.view.convert(try desk.place(of: "rivers"), from: page), from: desk.view)
        let frame = try #require(overlay.ringForTest)
        #expect(abs(frame.midX - word.midX) < 3 && abs(frame.midY - word.midY) < 3)
        desk.press("3G")
        #expect(desk.page == 2)
    }

    @Test func pagesOfDifferentSizes() async throws {
        let document = try #require(PDFDocument(data: SamplePDF.make(pages: 6) { Desk.pages(6)[$0] }))
        document.page(at: 2)?.setBounds(CGRect(x: 0, y: 0, width: 1190, height: 842), for: .mediaBox)
        document.page(at: 2)?.setBounds(CGRect(x: 0, y: 0, width: 1190, height: 842), for: .cropBox)
        document.page(at: 3)?.setBounds(CGRect(x: 0, y: 600, width: 400, height: 242), for: .mediaBox)
        document.page(at: 3)?.setBounds(CGRect(x: 0, y: 600, width: 400, height: 242), for: .cropBox)
        let desk = try await Desk(pdf: document.dataRepresentation())
        // The wide page does not make the others small.
        #expect(desk.view.scaleFactor > 1)
        for page in [3, 4, 5, 6, 2] {
            desk.press("\(page)G")
            #expect(desk.page == page - 1)
        }
    }

    @Test(arguments: [500.0, 744, 1900]) func aPaperOpensAtTheFullWidth(width: Double) async throws {
        let desk = try await Desk(size: NSSize(width: width, height: 700))
        func shown() throws -> NSRect {
            let page = try #require(desk.pdf?.document.page(at: 0))
            return desk.view.convert(page.bounds(for: .cropBox), from: page)
        }
        let scroll = try #require(desk.view.documentView?.enclosingScrollView)
        #expect(try abs(shown().width - scroll.contentView.frame.width) < 1 && abs(shown().minX) < 1)
        #expect((desk.view.documentView?.frame.width ?? 0) <= scroll.contentView.bounds.width + 1, "it cannot be pushed sideways")
        // Also after the panels are hidden, but not once the user has chosen a size.
        desk.reader.view.setFrameSize(NSSize(width: width - 100, height: 700))
        desk.reader.view.layoutSubtreeIfNeeded()
        #expect(try abs(shown().width - scroll.contentView.frame.width) < 1)
        desk.reader.zoom(-3)
        let chosen = desk.view.scaleFactor
        desk.reader.view.setFrameSize(NSSize(width: width, height: 700))
        #expect(desk.view.scaleFactor == chosen)
        desk.reader.zoom(nil)
        #expect(try abs(shown().width - scroll.contentView.frame.width) < 1)
    }

    @Test func theWidthCanBeSet() async throws {
        let desk = try await Desk(size: NSSize(width: 1900, height: 700))
        let page = try #require(desk.pdf?.document.page(at: 0))
        func shown() -> NSRect { desk.view.convert(page.bounds(for: .cropBox), from: page) }
        let full = desk.view.scaleFactor
        desk.work.configuration = Configuration("reader.width = 'comfortable'", settings: ReaderSettings.all)
        Watch.catchUp()
        #expect(desk.view.scaleFactor == 1.5)
        #expect(abs(shown().midX - desk.view.bounds.midX) < 10, "in the middle")
        // What the user chose by hand stays.
        desk.reader.zoom(2)
        let chosen = desk.view.scaleFactor
        desk.work.configuration = Configuration()
        Watch.catchUp()
        #expect(desk.view.scaleFactor == chosen)
        desk.reader.zoom(nil)
        #expect(desk.view.scaleFactor == full)
    }

    @Test func theFirstColourCanBeSet() async throws {
        let desk = try await Desk()
        let edits = HighlightEdits.of(desk.work)
        #expect(edits.colour == 1)
        desk.work.configuration = Configuration("reader.highlight = 'green'", settings: ReaderSettings.all)
        #expect(edits.colour == 2)
        edits.colour = 5
        #expect(edits.colour == 5)
    }

    @Test func aLinkInThePDFIsAJump() async throws {
        let document = try #require(PDFDocument(data: SamplePDF.make(pages: 8) { Desk.pages(8)[$0] }))
        let first = try #require(document.page(at: 0)), sixth = try #require(document.page(at: 5))
        let link = PDFAnnotation(bounds: CGRect(x: 60, y: 300, width: 100, height: 20), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: sixth, at: CGPoint(x: 0, y: 500)))
        first.addAnnotation(link)
        let web = PDFAnnotation(bounds: CGRect(x: 60, y: 400, width: 100, height: 20), forType: .link, withProperties: nil)
        web.action = PDFActionURL(url: try #require(URL(string: "https://example.org/paper")))
        first.addAnnotation(web)
        let bad = PDFAnnotation(bounds: CGRect(x: 60, y: 440, width: 100, height: 20), forType: .link, withProperties: nil)
        bad.action = PDFActionURL(url: URL(filePath: "/System/Applications/Calculator.app"))
        first.addAnnotation(bad)
        let desk = try await Desk(pdf: document.dataRepresentation())
        var opened: [URL] = []
        desk.reader.openLink = { opened.append($0) }

        desk.click(CGPoint(x: 100, y: 410))
        desk.click(CGPoint(x: 100, y: 450))
        #expect(opened.map(\.absoluteString) == ["https://example.org/paper"])
        desk.click(CGPoint(x: 100, y: 310))
        #expect(desk.page == 5)
        desk.press("<C-o>")
        #expect(desk.page == 0)
        desk.press("<C-i>")
        #expect(desk.page == 5)
    }
}
