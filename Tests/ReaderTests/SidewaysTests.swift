import AppKit
import Foundation
import Library
import PDFKit
import Support
import Testing

@testable import Reader

/// A page as it is drawn, one dot to a point.
private struct Drawing {
    private var pixels: [UInt8]
    private let width: Int, height: Int

    init(_ page: PDFPage) throws {
        let box = page.bounds(for: .mediaBox)
        (width, height) = (Int(box.width), Int(box.height))
        pixels = [UInt8](repeating: 255, count: width * height * 4)
        let turn = page.rotation
        // In the page's own coordinates.
        page.rotation = 0
        defer { page.rotation = turn }
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try #require(
                CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(box)
            page.draw(with: .mediaBox, to: context)
        }
    }

    /// Dots with a colour, which only the highlight has.
    func coloured(where fits: (CGPoint) -> Bool) -> Int { count(fits) { $1 - $0 > 25 } }

    /// Dots of bare paper, with neither the highlight nor a letter.
    func bare(where fits: (CGPoint) -> Bool) -> Int { count(fits) { darkest, _ in darkest > 250 } }

    private func count(_ fits: (CGPoint) -> Bool, _ isMeant: (_ darkest: Int, _ lightest: Int) -> Bool) -> Int {
        (0..<width * height).count { number in
            let (r, g, b) = (Int(pixels[number * 4]), Int(pixels[number * 4 + 1]), Int(pixels[number * 4 + 2]))
            guard isMeant(min(r, g, b), max(r, g, b)) else { return false }
            return fits(CGPoint(x: CGFloat(number % width) + 0.5, y: CGFloat(height - 1 - number / width) + 0.5))
        }
    }
}

@Suite struct SidewaysTests {
    private static let words = "Towns grow along slow rivers and then stop growing for a while. "

    /// The colour covers the lines and nothing beside them.
    private func check(_ page: PDFPage, _ rects: [Rect], _ name: String) throws {
        let drawing = try Drawing(page)
        let lines = rects.map(\.frame)
        let outside = drawing.coloured { point in !lines.contains { $0.insetBy(dx: -2, dy: -2).contains(point) } }
        // PDFKit leaves out a tenth of a line's height above and below, and rounds its ends.
        let middles = lines.map { $0.insetBy(dx: $0.width / 4, dy: 5) }
        #expect(middles.allSatisfy { !$0.isEmpty && $0.width > 3 })
        #expect(outside == 0, "\(name)")
        #expect(drawing.bare { point in middles.contains { $0.contains(point) } } == 0, "\(name)")
    }

    private func mark(_ text: PageText, _ range: Range<Int>) -> Highlight {
        Highlight(
            id: "a", part: "main", page: 0, rects: text.rects(for: range), start: range.lowerBound, length: range.count, colour: 3,
            text: "x", created: Date())
    }

    /// Text that runs up the page, one line and three, on an upright page and on turned ones, on the
    /// screen's page and in the copy.
    @Test(arguments: [0, 90, 270], [30, 250]) @MainActor func sidewaysTextIsCoveredAndNothingElse(turn: Int, length: Int) throws {
        let data = try SamplePDF.turned(
            SamplePDF.make(sideways: true) { _ in String(repeating: Self.words, count: 12) }, by: turn)
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let highlight = mark(PageText(page: page), 10..<10 + length)
        #expect(highlight.rects.allSatisfy { $0.h > $0.w })
        let file = FileManager.default.temporaryDirectory.appending(path: "carrel-sideways-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try exportCopy(of: document, highlights: [highlight], thoughts: [:], to: file)
        let copy = try #require(PDFDocument(url: file))
        try check(try #require(copy.page(at: 0)), highlight.rects, "copy")

        let layer = HighlightLayer(document: document)
        layer.set([highlight])
        layer.show(page: 0)
        try check(page, highlight.rects, "screen")
    }

    /// Text that runs down the page has its first line on the right.
    @Test func textDownThePage() {
        let lines = [Rect(x: 300, y: 200, w: 12, h: 400), Rect(x: 280, y: 300, w: 12, h: 300)]
        #expect(HighlightLayer.direction(of: lines.map(\.frame), turn: 0) == .down)
        #expect(HighlightLayer.direction(of: lines.reversed().map(\.frame), turn: 0) == .up)
        #expect(HighlightLayer.direction(of: [lines[0].frame], turn: 270) == .down)
        #expect(HighlightLayer.direction(of: [lines[0].frame], turn: 90) == .up)
        // A letter alone on the last line does not make a passage sideways.
        #expect(
            HighlightLayer.direction(
                of: [CGRect(x: 60, y: 700, width: 400, height: 12), CGRect(x: 60, y: 686, width: 3, height: 12)], turn: 0) == .right)
    }

    /// A drawn area that is taller than wide.
    @Test func aTallArea() throws {
        let document = try #require(PDFDocument(data: SamplePDF.make { _ in "Words" }))
        let area = Highlight(
            id: "a", part: "main", page: 0, rects: [Rect(x: 200, y: 200, w: 60, h: 400)], start: nil, length: nil, colour: 3, text: "",
            created: Date())
        document.page(at: 0)?.addAnnotation(try #require(HighlightLayer.annotation(for: area)))
        try check(try #require(document.page(at: 0)), area.rects, "area")
    }
}
