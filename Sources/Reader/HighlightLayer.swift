import AppKit
import Design
import Library
import PDFKit

/// Puts the user's highlights on the pages of one PDF, as annotations that are only in memory.
///
/// PDFKit draws those in a layer over the page, so a new one shows in the next frame, without the
/// page being drawn again. A page gets its own when it is first shown.
@MainActor final class HighlightLayer {
    private let document: PDFDocument
    private var highlights: [Int: [Highlight]] = [:]
    /// For the pages shown so far, what is on them.
    private var shown: [Int: [(highlight: Highlight, annotation: PDFAnnotation)]] = [:]

    init(document: PDFDocument) { self.document = document }

    /// Those that are not in this PDF have no place on its pages, whatever they say of one.
    func set(_ all: [Highlight]) {
        highlights = Dictionary(grouping: all.filter { $0.notFound != true }, by: \.page)
        for page in shown.keys { update(page) }
    }

    func on(_ page: Int) -> [Highlight] { highlights[page] ?? [] }

    func highlight(_ id: String) -> Highlight? {
        for page in highlights.values { if let found = page.first(where: { $0.id == id }) { return found } }
        return nil
    }

    /// In the order of reading, as in the panel.
    var inOrder: [Highlight] { highlights.values.flatMap(\.self).sorted { $0.place < $1.place } }

    /// The one under a point of the page. A short one inside a long one can still be clicked.
    func highlight(at point: CGPoint, on page: Int) -> Highlight? {
        on(page).filter { $0.rects.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(point) } }
            .min { $0.rects.reduce(0) { $0 + $1.w * $1.h } < $1.rects.reduce(0) { $0 + $1.w * $1.h } }
    }

    func show(page: Int) {
        if shown[page] == nil { shown[page] = [] }
        update(page)
    }

    private func update(_ number: Int) {
        guard let page = document.page(at: number) else { return }
        let new = on(number)
        var kept = shown[number] ?? []
        kept.removeAll { old in
            if new.contains(where: { $0.rects == old.highlight.rects && $0.colour == old.highlight.colour && $0.id == old.highlight.id }) {
                return false
            }
            page.removeAnnotation(old.annotation)
            return true
        }
        for highlight in new where !kept.contains(where: { $0.highlight.id == highlight.id }) {
            guard let annotation = Self.annotation(for: highlight, turn: page.rotation) else { continue }
            page.addAnnotation(annotation)
            kept.append((highlight, annotation))
        }
        shown[number] = kept
    }

    /// - Parameter opacity: less than 1 on this app's own pages, where PDFKit draws it over the letters.
    nonisolated static func annotation(for highlight: Highlight, turn: Int = 0, opacity: CGFloat = 0.45) -> PDFAnnotation? {
        let lines = apart(highlight.rects.map(\.frame).filter(\.isUsable))
        let bounds = lines.union
        guard !bounds.isNull else { return nil }
        let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        annotation.color = Theme.mark(highlight.colour).withAlphaComponent(opacity)
        // PDFKit rounds the ends of a line, by its height as the order of the corners has it.
        let direction = direction(of: highlight.rects.map(\.frame), turn: turn)
        annotation.quadrilateralPoints = lines.flatMap { line in
            corners(of: line, direction).map { NSValue(point: CGPoint(x: $0.x - bounds.minX, y: $0.y - bounds.minY)) }
        }
        return annotation
    }

    /// The two at the top of the letters, then the two at their foot, each from the start of the line.
    nonisolated private static func corners(of line: CGRect, _ direction: Direction) -> [CGPoint] {
        let (left, right, foot, top) = (line.minX, line.maxX, line.minY, line.maxY)
        let points =
            switch direction {
            case .up: [(left, foot), (left, top), (right, foot), (right, top)]
            case .down: [(right, top), (right, foot), (left, top), (left, foot)]
            case .right, .left: [(left, top), (right, top), (left, foot), (right, foot)]
            }
        return points.map { CGPoint(x: $0.0, y: $0.1) }
    }

    /// Which way the text runs. The longest line tells, since one of a single letter is always narrow.
    /// - Parameter turn: the page's, which is made so that its text can be read.
    nonisolated static func direction(of lines: [CGRect], turn: Int) -> Direction {
        guard let longest = lines.max(by: { max($0.width, $0.height) < max($1.width, $1.height) }), longest.height > longest.width
        else { return .right }
        // The next line is on the right of text that runs up the page.
        if let first = lines.first, let last = lines.last, abs(first.midX - last.midX) > 1 { return first.midX < last.midX ? .up : .down }
        return (turn % 360 + 360) % 360 == 270 ? .down : .up
    }

    /// PDFKit draws each line this much larger, and two that meet would show a darker seam.
    nonisolated private static let growth: CGFloat = 0.8

    /// The lines as they have to be given for none to be drawn over another.
    nonisolated static func apart(_ lines: [CGRect]) -> [CGRect] {
        var lines = lines
        for index in lines.indices.dropFirst() {
            let (above, below) = (lines[index - 1], lines[index])
            let overlap = below.maxY - above.minY
            guard overlap > 0, overlap < min(above.height, below.height) / 2, above.minY > below.minY,
                above.minX < below.maxX, below.minX < above.maxX
            else { continue }
            lines[index - 1] = CGRect(x: above.minX, y: above.minY + overlap / 2, width: above.width, height: above.height - overlap / 2)
            lines[index].size.height -= overlap / 2
        }
        return lines.map { line in
            line.insetBy(dx: min(growth, line.width / 4), dy: min(growth, line.height / 4))
        }
    }
}

extension Rect {
    var frame: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    init(_ frame: CGRect) { self.init(x: frame.minX, y: frame.minY, w: frame.width, h: frame.height) }
}
