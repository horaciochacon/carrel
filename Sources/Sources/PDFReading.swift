import CoreGraphics
import Foundation
import PDFKit

/// What a PDF's first pages and properties say, as text.
struct PDFReading: Equatable, Sendable {
    struct Page: Equatable, Sendable {
        var text: String
        /// The addresses that a click on the page leads to.
        var links: [String] = []
    }

    enum Failure: Error { case locked, damaged }

    /// The values in the document's properties that could hold a DOI.
    var properties: [String] = []
    var pages: [Page] = []

    /// A paper names itself on its first page, or on the second or third when a cover comes first.
    private static let pageCount = 3

    /// The text of the first page that has any, since a cover page may be a picture.
    var opening: String { pages.first { $0.text.contains { !$0.isWhitespace } }?.text ?? "" }

    /// A scan has pictures of its pages and no words.
    var hasText: Bool { !opening.isEmpty }

    init(properties: [String] = [], pages: [Page] = []) {
        self.properties = properties
        self.pages = pages
    }

    init(_ file: URL) throws {
        guard let document = PDFDocument(url: file) else { throw Failure.damaged }
        guard !document.isLocked else { throw Failure.locked }
        guard document.pageCount > 0 else { throw Failure.damaged }
        if let pdf = document.documentRef { properties = Self.info(of: pdf) + Self.metadata(of: pdf) }
        for number in 0..<min(document.pageCount, Self.pageCount) {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: number) else { throw Failure.damaged }
                let links = page.annotations.compactMap { $0.url?.absoluteString }
                pages.append(Page(text: page.string ?? "", links: links))
            }
        }
    }

    // MARK: Properties

    /// The document information, with the fields that publishers add to it, which PDFKit leaves out.
    private static func info(of pdf: CGPDFDocument) -> [String] {
        guard let info = pdf.info else { return [] }
        var values: [String] = []
        CGPDFDictionaryApplyBlock(
            info,
            { _, object, _ in
                var string: CGPDFStringRef?
                if CGPDFObjectGetValue(object, .string, &string), let string, let text = CGPDFStringCopyTextString(string) {
                    values.append(text as String)
                }
                return true
            }, nil)
        return values
    }

    /// The values in the XMP metadata, which is XML.
    private static func metadata(of pdf: CGPDFDocument) -> [String] {
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        guard let catalog = pdf.catalog, CGPDFDictionaryGetStream(catalog, "Metadata", &stream), let stream,
            let data = CGPDFStreamCopyData(stream, &format) as Data?
        else { return [] }
        // Element texts and attribute values alike.
        return String(decoding: data, as: UTF8.self).split { "<>\"".contains($0) }
            .filter { $0.contains("10.") }.map { HTMLEntities.unescape(String($0)) }
    }
}
