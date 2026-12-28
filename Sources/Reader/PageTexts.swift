import Foundation
import PDFKit

/// Reads the text of pages away from the interface.
///
/// It has a document of its own, because PDFKit's objects must not be used from two threads. Both
/// documents are made from the same bytes, so their pages and places agree.
actor PageTexts {
    let data: Data
    private var document: PDFDocument?

    init(data: Data) { self.data = data }

    func text(of page: Int) -> PageText {
        autoreleasepool { opened?.page(at: page).map(PageText.init(page:)) } ?? .empty
    }

    /// Looks at a few pages from the whole file, as a cover can be a picture.
    func isScan() -> Bool {
        guard let document = opened else { return false }
        let step = max(1, document.pageCount / 8)
        return !stride(from: 0, to: document.pageCount, by: step).contains { number in
            autoreleasepool { document.page(at: number)?.string?.contains { !$0.isWhitespace } ?? false }
        }
    }

    private var opened: PDFDocument? {
        if document == nil { document = PDFDocument(data: data) }
        return document
    }
}

extension PageText {
    static let empty = PageText(string: "", bounds: [])
    var isBlank: Bool { layout.isEmpty }
}
