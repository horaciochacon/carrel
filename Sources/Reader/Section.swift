import Foundation
import Kit
import PDFKit

/// One entry of a PDF's own outline.
struct Section: Equatable, Sendable {
    let title: String
    /// 0 for the outermost.
    let level: Int
    let place: PagePosition

    /// Broken files can go in circles.
    static let most = 10_000
    private static let deepest = 30

    /// In the order of the outline. Reading a long one takes a moment, so not on the interface thread.
    static func all(of document: PDFDocument) -> [Section] {
        var seen = 0
        func read(_ parent: PDFOutline, level: Int) -> [Section] {
            guard level < deepest else { return [] }
            var sections: [Section] = []
            for number in 0..<max(0, parent.numberOfChildren) {
                guard seen < most, let entry = parent.child(at: number) else { break }
                seen += 1
                let inside = read(entry, level: level + 1)
                let destination = entry.destination ?? (entry.action as? PDFActionGoTo)?.destination
                // One that leads nowhere is still the heading of those in it.
                guard let place = destination.flatMap({ PagePosition($0, in: document) }) ?? inside.first?.place else { continue }
                let title = (entry.label ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                sections.append(Section(title: title.isEmpty ? "Untitled" : title, level: level, place: place))
                sections += inside
            }
            return sections
        }
        return document.outlineRoot.map { read($0, level: 0) } ?? []
    }

    /// With a document of its own, which nobody has to wait for.
    @concurrent static func read(_ data: Data) async -> [Section] { PDFDocument(data: data).map(all) ?? [] }
}

extension PagePosition {
    /// Where a link or an outline leads; nil when its page is not in the document.
    init?(_ destination: PDFDestination, in document: PDFDocument) {
        guard let page = destination.page else { return nil }
        let number = document.index(for: page)
        guard (0..<document.pageCount).contains(number) else { return nil }
        let y = destination.point.y
        // Files leave out the height, or give one off the page, for "somewhere on this page".
        let sheet = page.bounds(for: .mediaBox).insetBy(dx: -1, dy: -1)
        let isPlace = y != CGFloat(kPDFDestinationUnspecifiedValue) && sheet.minY...sheet.maxY ~= y
        self.init(page: number, y: isPlace ? Double(y) : nil)
    }
}
