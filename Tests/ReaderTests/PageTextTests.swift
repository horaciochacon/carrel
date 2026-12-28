import Foundation
import Library
import PDFKit
import Support
import Testing

@testable import Reader

// MARK: Helpers

/// Characters 6 wide and 10 high, with lines 12 apart, laid out as `text` is.
func typed(
    _ text: String, x: CGFloat = 100, top: CGFloat = 700, lineTops: [CGFloat] = []
) -> (string: String, bounds: [CGRect]) {
    var bounds: [CGRect] = []
    var line = 0
    var column: CGFloat = 0
    for unit in text.utf16 {
        if unit == 10 {
            bounds.append(.zero)
            line += 1
            column = 0
        } else {
            let y = line < lineTops.count ? lineTops[line] : top - 12 * CGFloat(line)
            bounds.append(CGRect(x: x + 6 * column, y: y, width: 6, height: 10))
            column += 1
        }
    }
    return (text, bounds)
}

func pageText(_ text: String, lineTops: [CGFloat] = []) -> PageText {
    let typed = typed(text, lineTops: lineTops)
    return PageText(string: typed.string, bounds: typed.bounds)
}

/// A page does not keep its document, and says nothing once that is gone.
func onFirstPage(_ data: Data, _ check: (PDFPage) throws -> Void) throws {
    let document = try #require(PDFDocument(data: data))
    try withExtendedLifetime(document) { try check(try #require(document.page(at: 0))) }
}

func offset(of words: String, in page: PageText) throws -> Int {
    let found = (page.string as NSString).range(of: words)
    try #require(found.location != NSNotFound)
    return found.location
}

func range(of words: String, in page: PageText) throws -> Range<Int> {
    let start = try offset(of: words, in: page)
    return start..<start + words.utf16.count
}

/// Two columns of numbered lines: L1 to L40 on the left, R1 to R40 on the right.
let numberedColumns: String = {
    let left = (1...60).map { "L\($0) some words" }
    let right = (1...60).map { "R\($0) other words" }
    return (left + right).joined(separator: "\n")
}()

private func words(in rects: [Rect], on page: PDFPage) -> String {
    rects.map { rect in
        // A little smaller, so that the lines above and below are not touched.
        let box = CGRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h).insetBy(dx: 0.5, dy: rect.h / 4)
        return page.selection(for: box)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }.joined(separator: "|")
}

private func draws(_ rects: [Rect], over page: PDFPage) throws -> (before: Int, after: Int) {
    func ink() throws -> Int {
        let side = 900
        let context = try #require(
            CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        page.draw(with: .cropBox, to: context)
        let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        return (0..<side * side).count { pixels[$0] < 128 }
    }
    let before = try ink()
    for rect in rects {
        let cover = PDFAnnotation(
            bounds: CGRect(x: rect.x, y: rect.y, width: rect.w, height: rect.h), forType: .square, withProperties: nil)
        cover.color = .white
        cover.interiorColor = .white
        page.addAnnotation(cover)
    }
    return (before, try ink())
}

// MARK: Lines and rectangles

@Test func linesComeFromPositions() {
    let page = pageText("one two\nthree\nfour")
    #expect(page.lines == [0..<7, 8..<13, 14..<18])

    // The same places without a break in the string, then with a break in the middle of a line.
    let two = typed("ab\ncd")
    let bounds = two.bounds.filter { $0 != .zero }
    #expect(PageText(string: "abcd", bounds: bounds).lines == [0..<2, 2..<4])
    let split = typed("ab cd").bounds
    #expect(PageText(string: "ab\ncd", bounds: split).lines == [0..<5])
}

@Test func columnsSideBySideAreTwoLines() {
    // One row of the page, without a line break between the columns.
    let left = typed("left", x: 100), right = typed("right", x: 100 + 4 * 6 + 14)
    let page = PageText(string: left.string + right.string, bounds: left.bounds + right.bounds)
    #expect(page.lines == [0..<4, 4..<9])
    #expect(page.rects(for: 0..<9).count == 2)
}

@Test func aNarrowGapStillPartsTheColumns() throws {
    let rows = String(repeating: "word and some more of them ", count: 160)
    try onFirstPage(SamplePDF.make(columns: 2, gutter: 14) { _ in rows }) { page in
        let text = PageText(page: page)
        #expect(text.lines.count > 80)
        let all = text.rects(for: 0..<text.length)
        #expect(all.contains { $0.x < 100 } && all.contains { $0.x > 300 })
        #expect(all.allSatisfy { $0.x + $0.w < 297.5 || $0.x > 297.5 })
    }
}

@Test func boundsThatDoNotFitTheTextDoNoHarm() {
    #expect(PageText(string: "ab\ncd", bounds: []).lines == [0..<2, 3..<5])
    #expect(PageText(string: "ab\ncd", bounds: []).rects(for: 0..<5).isEmpty)
    #expect(PageText(string: "a", bounds: [.null, .infinite, .zero]).rects(for: 0..<1).isEmpty)
    let page = pageText("one two")
    #expect(page.rects(for: -5..<900) == [Rect(x: 100, y: 700, w: 42, h: 10)])
    #expect(page.rects(for: 3..<3).isEmpty)
    #expect(page.quote(-5..<900) == "one two")
    #expect(page.quote(50..<60) == "")
}

@Test func rectsStayInTheirColumn() throws {
    try onFirstPage(SamplePDF.make(columns: 2) { _ in numberedColumns }) { page in
        let text = PageText(page: page)
        let start = try offset(of: "L3 ", in: text)
        let end = try range(of: "L4 some words", in: text).upperBound
        let rects = text.rects(for: start..<end)
        #expect(rects.count == 2)
        #expect(rects.allSatisfy { $0.x >= 59 && $0.x + $0.w < 285 })
        #expect(words(in: rects, on: page) == "L3 some words|L4 some words")
    }
}

@Test func placesAreRightAfterManyBreaksAndJoinedLetters() throws {
    // PDFKit's own bounds by index slip by one at each of these.
    try onFirstPage(
        SamplePDF.make { _ in
            "first \u{1D465} line\nsecond \u{FB01}eld office\nthird e\u{301}t\u{E9}\nlast target here"
        }
    ) { page in
        let text = PageText(page: page)
        #expect(text.lines.count == 4)
        let rects = text.rects(for: try range(of: "target", in: text))
        #expect(rects.count == 1)
        #expect(words(in: rects, on: page) == "target")
    }
}

@Test func aTallFontDoesNotReachOtherLines() throws {
    // PDFKit makes these lines much higher than the space between them.
    let plain = try SamplePDF.make(font: "Zapfino", leading: 22) { _ in "some\nmen are\nnever\nwise" }
    try onFirstPage(plain) { page in
        let text = PageText(page: page)
        #expect(text.lines.count == 4)
        let whole = try #require(page.selection(for: NSRange(location: 4, length: 4)))
        #expect(whole.bounds(for: page).height > 30)
        let rects = text.rects(for: 0..<text.length)
        #expect(rects.count == 4)
        for (upper, lower) in zip(rects, rects.dropFirst()) { #expect(lower.y + lower.h < upper.y + upper.h / 4) }
        let ink = try draws(rects, over: page)
        // Some strokes of this font reach past the letter's own width.
        #expect(ink.after < ink.before / 20)
    }
}

@Test func missingInkIsNoProblem() {
    let boxes = typed("a long line of words that nothing was drawn for").bounds
    #expect(PageText.match([], to: boxes).allSatisfy { $0.isNull })
    #expect(PageText.match([boxes[0]], to: boxes).filter { !$0.isNull } == [boxes[0]])
}

@Test(arguments: [0, 90, 180, 270], [nil, CGRect(x: 40, y: 50, width: 500, height: 760)])
func rectsCoverTheWordsOnTurnedPages(degrees: Int, crop: CGRect?) throws {
    for sideways in [false, true] {
        let plain = try SamplePDF.make(sideways: sideways) { _ in "Alpha beta gamma\nsecond line here\nthird" }
        try onFirstPage(SamplePDF.turned(plain, by: degrees, crop: crop)) { page in
            let text = PageText(page: page)
            #expect(text.lines.count == 3)
            let end = try range(of: "line here", in: text).upperBound
            #expect(text.rects(for: 0..<end).count == 2)
            let ink = try draws(text.rects(for: 0..<text.string.utf16.count), over: page)
            #expect(ink.before > 100)
            #expect(ink.after == 0)
        }
    }
}

@Test func aPageWithoutTextIsEmpty() throws {
    try onFirstPage(SamplePDF.withoutText()) { page in
        for text in [PageText(page: page), PageText(string: "", bounds: []), PageText(string: "\n \n", bounds: [])] {
            #expect(text.lines.isEmpty)
            #expect(text.rects(for: 0..<10).isEmpty)
            #expect(text.quote(0..<10) == "")
            for motion in [Motion.wordForward, .wordBack, .wordEnd, .lineStart, .lineEnd, .paragraph, .up, .down] {
                #expect(text.move(0, motion, count: 3) == 0)
            }
        }
    }
}
