import Foundation
import Library
import PDFKit

/// Gives highlights that another program made in this same file their place in its text, so that they
/// are read, copied and found again like Carrel's own. One whose words are not under its rectangles
/// stays as it is, an area on the page.
///
/// - Returns: the highlights in the order given.
@concurrent public func placeInText(_ highlights: [Highlight], of file: URL) async throws(PDFProblem) -> [Highlight] {
    let document = try openPDF(file)
    var placed = highlights
    // The text of a page with its rectangles takes a while, so each is read once.
    for (page, marks) in Dictionary(grouping: highlights.indices, by: { highlights[$0].page }) {
        autoreleasepool {
            guard let text = document.page(at: page).map(PageText.init(page:)) else { return }
            let squeezed = SqueezedText(text.string)
            for mark in marks {
                let found = squeezed.places(of: SqueezedText(highlights[mark].text).bytes).map { place in
                    let range = squeezed.range(of: place), rects = text.rects(for: range)
                    return (range: range, rects: rects, shared: shared(rects, highlights[mark].rects))
                }
                // The same words may be on the page more than once.
                guard let best = found.max(by: { $0.shared < $1.shared }), best.shared > 0 else { continue }
                (placed[mark].rects, placed[mark].start, placed[mark].length) = (best.rects, best.range.lowerBound, best.range.count)
            }
        }
    }
    return placed
}

/// How much of the page both cover.
private func shared(_ some: [Rect], _ others: [Rect]) -> Double {
    some.reduce(0) { sum, one in
        others.reduce(sum) { sum, other in
            let both = one.frame.intersection(other.frame)
            return both.isNull ? sum : sum + both.width * both.height
        }
    }
}
