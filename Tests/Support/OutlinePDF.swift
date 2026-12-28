import Foundation
import PDFKit

/// PDFs with an outline, whole or broken.
public struct SampleSection: Sendable {
    public var title: String
    /// Counted from 0; nil for one that leads nowhere.
    public var page: Int?
    public var y: Double?
    public var inside: [SampleSection]

    public init(_ title: String, page: Int?, y: Double? = nil, inside: [SampleSection] = []) {
        (self.title, self.page, self.y, self.inside) = (title, page, y, inside)
    }
}

extension SamplePDF {
    /// The same file with an outline.
    public static func outlined(_ data: Data, _ sections: [SampleSection]) throws -> Data {
        guard let document = PDFDocument(data: data) else { throw Failure() }
        func add(_ sections: [SampleSection], to parent: PDFOutline) {
            for section in sections {
                let item = PDFOutline()
                item.label = section.title
                if let page = section.page.flatMap(document.page(at:)) {
                    let unknown = CGFloat(kPDFDestinationUnspecifiedValue)
                    item.destination = PDFDestination(page: page, at: CGPoint(x: unknown, y: section.y.map { CGFloat($0) } ?? unknown))
                }
                parent.insertChild(item, at: parent.numberOfChildren)
                add(section.inside, to: item)
            }
        }
        let root = PDFOutline()
        add(sections, to: root)
        document.outlineRoot = root
        guard let outlined = document.dataRepresentation() else { throw Failure() }
        return outlined
    }

    /// Two empty pages with an outline written by hand, for mistakes that PDFKit would not make.
    /// - Parameter items: the objects from number 5 on. Object 5 is the outline; the pages are 3 and 4.
    public static func written(outline items: [String]) -> Data {
        let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>"
        let objects =
            [
                "<< /Type /Catalog /Pages 2 0 R /Outlines 5 0 R >>", "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>", page, page,
            ] + items
        var text = "%PDF-1.4\n"
        var places: [Int] = []
        for (number, object) in objects.enumerated() {
            places.append(text.utf8.count)
            text += "\(number + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for place in places { text += String(format: "%010d 00000 n \n", place) }
        text += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(text.utf8)
    }
}
