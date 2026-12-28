import AppKit
import Design
import PDFKit

/// What is drawn over one page and is not a highlight: the selection, the caret, what was found,
/// and the frame around the current highlight. All places are in the page's own coordinates.
struct PageMarks: Equatable {
    var selection: [CGRect] = []
    var caret: CGRect?
    var matches: [CGRect] = []
    var match: [CGRect] = []
    var current: [CGRect] = []
    var currentColour: Int?
    /// While it is being drawn.
    var area: CGRect?
}

final class PageOverlay: NSView {
    private weak var pages: PDFView?
    private let page: PDFPage
    /// These are blended with the page, so that its letters stay black.
    private let found = CAShapeLayer(), selected = CAShapeLayer(), foundNow = CAShapeLayer()
    private let ring = CAShapeLayer(), caret = CAShapeLayer()

    static let selection = NSColor(srgbRed: 0.70, green: 0.745, blue: 0.80, alpha: 1)

    var marks = PageMarks() {
        didSet { if marks != oldValue { draw() } }
    }

    init(page: PDFPage, in pages: PDFView) {
        self.page = page
        self.pages = pages
        super.init(frame: page.bounds(for: pages.displayBox))
        wantsLayer = true
        for shape in [found, foundNow, selected] { shape.compositingFilter = "multiplyBlendMode" }
        ring.fillColor = nil
        ring.lineWidth = 1.5
        found.fillColor = NSColor(srgbRed: 1, green: 0.86, blue: 0.68, alpha: 1).cgColor
        // The Mac's own colour for a selection is that of a blue highlight. This grey-blue is none of
        // the six, and darkens a highlight that lies under it.
        selected.fillColor = Self.selection.cgColor
        foundNow.fillColor = NSColor(srgbRed: 1, green: 0.64, blue: 0.26, alpha: 1).cgColor
        for shape in [found, foundNow, selected, ring, caret] {
            shape.actions = ["path": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull()]
            layer?.addSublayer(shape)
        }
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    /// Where the frame around the current highlight is, for tests.
    var ringForTest: CGRect? { ring.path?.boundingBoxOfPath }

    /// The mouse is for the page under it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        draw()
    }

    private func draw() {
        guard window != nil, let pages else { return }
        // The page may be turned or cut, which PDFKit knows best.
        func here(_ box: CGRect) -> CGRect { convert(pages.convert(box, from: page), from: pages) }
        func path(_ boxes: [CGRect], corner: CGFloat = 1.5) -> CGPath {
            let path = CGMutablePath()
            for box in boxes.map(here) where box.isUsable {
                let corner = min(corner, box.width / 2, box.height / 2)
                path.addRoundedRect(in: box, cornerWidth: corner, cornerHeight: corner)
            }
            return path
        }
        found.path = path(marks.matches)
        foundNow.path = path(marks.match)
        // One shape, or lines that touch would be darker where they do.
        selected.path = path(marks.selection + (marks.area.map { [$0] } ?? []), corner: 0).normalized(using: .winding)
        // The page is white in the dark too, and so is what the Mac would choose for it.
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
            caret.fillColor = Theme.link.cgColor
        }
        let lines = marks.current.map { $0.insetBy(dx: -1.5, dy: -1.5) }
        ring.path = path(lines, corner: 3).normalized(using: .winding)
        ring.strokeColor = marks.currentColour.map { Theme.mark($0).blended(withFraction: 0.35, of: .black)?.cgColor } ?? nil
        caret.path = path(marks.caret.map { [$0] } ?? [], corner: 1)
    }
}
