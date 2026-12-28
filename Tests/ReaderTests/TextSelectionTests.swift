import CoreGraphics
import Kit
import Testing

@testable import Reader

/// A page of lines, each character ten points wide.
private func page(_ lines: [String]) -> PageText {
    let string = lines.joined(separator: "\n")
    var bounds: [CGRect] = []
    for (row, line) in lines.enumerated() {
        for column in 0..<line.utf16.count {
            bounds.append(CGRect(x: 50 + CGFloat(column) * 10, y: 700 - CGFloat(row) * 14, width: 10, height: 12))
        }
        bounds.append(.null)
    }
    return PageText(string: string, bounds: Array(bounds.dropLast()))
}

private let pages = [page(["one two", "three four"]), PageText.empty, page(["five six", "seven eight"])]

private func walk(_ from: Spot, _ motion: Motion, _ count: Int = 1, in pages: [PageText?] = pages) -> TextWalk.Step {
    TextWalk(pageCount: pages.count) { pages[$0] }.move(TextSelection(at: from), motion, count: count)
}

private func head(_ step: TextWalk.Step) -> Spot? {
    guard case .done(let selection) = step else { return nil }
    return selection.head
}

@Test func motionsGoOverAPageBreakAndPastAPicture() {
    let four = Spot(page: 0, offset: 14)
    #expect(head(walk(four, .wordForward)) == Spot(page: 2, offset: 0))
    #expect(head(walk(four, .wordForward, 3)) == Spot(page: 2, offset: 9))
    #expect(head(walk(Spot(page: 0, offset: 17), .wordEnd)) == Spot(page: 2, offset: 3))
    #expect(head(walk(Spot(page: 2, offset: 0), .wordBack)) == four)
    // The column stays: "four" begins at the seventh character.
    #expect(head(walk(four, .down)) == Spot(page: 2, offset: 6))
    #expect(head(walk(Spot(page: 2, offset: 6), .up)) == four)
    #expect(head(walk(Spot(page: 0, offset: 0), .down, 3)) == Spot(page: 2, offset: 9))
}

@Test func motionsStopAtTheEndsOfTheDocument() {
    #expect(head(walk(Spot(page: 2, offset: 15), .wordForward, 900_000)) == Spot(page: 2, offset: 19))
    #expect(head(walk(Spot(page: 0, offset: 4), .wordBack, 900_000)) == Spot(page: 0, offset: 0))
    #expect(head(walk(Spot(page: 0, offset: 0), .down, 900_000)) == Spot(page: 2, offset: 9))
    #expect(head(walk(Spot(page: 0, offset: 14), .lineEnd)) == Spot(page: 0, offset: 17))
}

@Test func aMotionAsksForThePageItNeeds() {
    #expect(walk(Spot(page: 0, offset: 14), .wordForward, in: [pages[0], nil, pages[2]]) == .needs(page: 1))
    #expect(walk(Spot(page: 0, offset: 14), .wordForward, in: [nil, nil, nil]) == .needs(page: 0))
}

@Test func aParagraphEndsBeforeTheNextOne() {
    let text = page(["one two", "three four", "", "", "", "five six", "seven"])
    guard case .done(let selection) = walk(Spot(page: 0, offset: 0), .paragraph, in: [text]) else {
        Issue.record("No selection")
        return
    }
    #expect(text.quote(selection.range(on: 0, of: text)) == "one two three four")
    // The rest of the page goes to its very end.
    guard case .done(let next) = TextWalk(pageCount: 1, text: { _ in text }).move(selection, .paragraph, count: 1) else {
        Issue.record("No selection")
        return
    }
    #expect(text.quote(next.range(on: 0, of: text)) == "one two three four five six seven")
}

@Test func aSelectionTakesBothEndsAndNoBlanks() {
    let backwards = TextSelection(from: Spot(page: 2, offset: 2), to: Spot(page: 0, offset: 14))
    #expect(pages[0].quote(backwards.range(on: 0, of: pages[0])) == "four")
    #expect(backwards.range(on: 1, of: pages[1]).isEmpty)
    #expect(pages[2].quote(backwards.range(on: 2, of: pages[2])) == "fiv")
    let blank = TextSelection(from: Spot(page: 0, offset: 0), to: Spot(page: 0, offset: 3))
    #expect(blank.range(on: 0, of: pages[0]) == 0..<3)
}

@Test func historyGoesBackAndForward() {
    var history = History()
    let places = (0..<4).map { PagePosition(page: $0) }
    history.jumped(from: places[0])
    history.jumped(from: places[1])
    #expect(history.go(-1, from: places[2]) == places[1])
    #expect(history.go(-1, from: places[1]) == places[0])
    #expect(history.go(-1, from: places[0]) == nil)
    #expect(history.go(2, from: places[0]) == places[2])
    #expect(history.go(1, from: places[2]) == nil)
    #expect(history.go(-9, from: places[2]) == places[0])
    // A new jump leaves the way forward behind.
    history.jumped(from: places[3])
    #expect(history.go(1, from: places[0]) == nil)
}

@MainActor @Test func theStripCoversNoSelectedLine() {
    let window = CGRect(x: 0, y: 0, width: 700, height: 600)
    func lines(_ top: CGFloat, _ count: Int) -> [CGRect] {
        (0..<count).map { CGRect(x: 60, y: top - CGFloat($0) * 16, width: 580, height: 14) }
    }
    for (chosen, pointer) in [
        (lines(400, 2), CGPoint(x: 640, y: 390)), (lines(580, 3), CGPoint(x: 0, y: 590)), (lines(60, 4), CGPoint(x: 690, y: 12)),
    ] {
        let strip = ColourStrip.place(beside: chosen, pointer: pointer, in: window)
        #expect(strip.map { window.contains($0) && !chosen.contains(where: $0.intersects) } == true)
    }
    // An indented first line is not nearer to a pointer at the end of the last one.
    let indented = [CGRect(x: 72, y: 416, width: 260, height: 14), CGRect(x: 60, y: 400, width: 272, height: 14)]
    #expect(ColourStrip.place(beside: indented, pointer: CGPoint(x: 331, y: 407), in: window)?.maxY == 392)
    // Two columns: under the end, inside its column, although the first one goes further down.
    let left = (0..<30).map { CGRect(x: 60, y: 500 - CGFloat($0) * 16, width: 260, height: 14) }
    let right = (0..<4).map { CGRect(x: 360, y: 500 - CGFloat($0) * 16, width: 260, height: 14) }
    let strip = ColourStrip.place(beside: left + right, pointer: CGPoint(x: 610, y: 455), in: window)
    #expect(strip.map { $0.maxY == 444 && $0.minX >= 360 && $0.maxX <= 620 } == true)
    #expect(ColourStrip.place(beside: lines(560, 34), pointer: CGPoint(x: 300, y: 40), in: window) == nil)
    #expect(ColourStrip.place(beside: lines(590, 40), pointer: .zero, in: window) == nil)
    #expect(ColourStrip.place(beside: [], pointer: .zero, in: window) == nil)
}

@MainActor @Test func linesThatMeetAreDrawnApart() {
    let drawn = HighlightLayer.apart([
        CGRect(x: 10, y: 100, width: 200, height: 14), CGRect(x: 10, y: 87, width: 200, height: 14),
        CGRect(x: 10, y: 74, width: 80, height: 14),
    ]).map { $0.insetBy(dx: -0.8, dy: -0.8) }
    #expect(drawn[0].minY >= drawn[1].maxY - 0.01 && drawn[1].minY >= drawn[2].maxY - 0.01)
    #expect(drawn[0].minX == 10 && drawn[0].width == 200)
}
