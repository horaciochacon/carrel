import AppKit
import PDFKit

extension NSView {
    /// Itself and everything in it of one kind.
    func all<View: NSView>(_ kind: View.Type) -> [View] { ((self as? View).map { [$0] } ?? []) + subviews.flatMap { $0.all(kind) } }
}

/// What PDFKit has drawn of the pages.
///
/// It draws them in square pieces on threads of its own and tells nobody when one is there, so
/// this looks at its layers, which are known only by their names. Nothing the user sees depends on
/// it: it serves `--measure`, which stops when it finds no pages, and `--snapshot`.
extension PDFView {
    private func layers(named name: String) -> [CALayer] {
        func inside(_ layer: CALayer) -> [CALayer] {
            if String(describing: type(of: layer)) == name { return [layer] }
            return layer.sublayers?.flatMap(inside) ?? []
        }
        return layer.map(inside) ?? []
    }

    private var pieces: [CALayer] { layers(named: "PDFPageLayerTile") }

    /// Highlights on the pages that are laid out, each in a layer of its own.
    var drawnHighlights: Int { layers(named: "PDFPageLayerMarkupAnnotationEffect").reduce(0) { $0 + ($1.sublayers?.count ?? 0) } }

    /// Whether every part of a page that is in the window has been drawn.
    var hasDrawnPages: Bool {
        guard let layer, document != nil, bounds.height > 0 else { return false }
        let drawn = pieces.filter { $0.contents != nil }.map { layer.convert($0.bounds, from: $0) }
        guard !drawn.isEmpty else { return false }
        // The pages' own places, as PDFKit tells which pages are visible a little late.
        var hasPage = false
        for x in stride(from: 0.05, through: 0.95, by: 0.1) {
            for y in stride(from: 0.01, through: 0.99, by: 0.07) {
                let point = CGPoint(x: bounds.minX + bounds.width * x, y: bounds.minY + bounds.height * y)
                guard page(for: point, nearest: false) != nil else { continue }
                hasPage = true
                if !drawn.contains(where: { $0.contains(point) }) { return false }
            }
        }
        return hasPage
    }

    /// The share of dots that are not the white of the paper, to be sure that the pieces are not blank.
    var inkOnPages: Double {
        var (ink, all) = (0, 0)
        for piece in pieces {
            guard let surface = piece.contents as? IOSurface else { continue }
            surface.lock(options: .readOnly, seed: nil)
            defer { surface.unlock(options: .readOnly, seed: nil) }
            let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
            for y in stride(from: 0, to: surface.height, by: 4) {
                for x in stride(from: 0, to: surface.width, by: 4) {
                    all += 1
                    // One byte of each dot is enough to tell letters from paper.
                    if bytes[y * surface.bytesPerRow + x * surface.bytesPerElement + 1] < 128 { ink += 1 }
                }
            }
        }
        return all == 0 ? 0 : Double(ink) / Double(all)
    }

    /// Puts pictures of the pages in sight over them while `work` runs, for `cacheDisplay`, which
    /// draws only the white of the paper and not the pieces.
    func withPictures<Result>(_ work: () throws -> Result) rethrows -> Result {
        let pictures = (documentView?.subviews ?? []).compactMap { sheet -> PagePicture? in
            let middle = convert(NSPoint(x: sheet.bounds.midX, y: sheet.bounds.midY), from: sheet)
            guard String(describing: type(of: sheet)) == "PDFPageView", let page = page(for: middle, nearest: false) else { return nil }
            let picture = PagePicture(page: page, box: displayBox)
            picture.frame = sheet.bounds
            // Under the selection and what else the app draws on a page.
            sheet.addSubview(picture, positioned: .below, relativeTo: nil)
            return picture
        }
        defer { pictures.forEach { $0.removeFromSuperview() } }
        return try work()
    }
}

private final class PagePicture: NSView {
    private let page: PDFPage
    private let box: PDFDisplayBox

    init(page: PDFPage, box: PDFDisplayBox) {
        self.page = page
        self.box = box
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        page.draw(with: box, to: context)
    }
}
