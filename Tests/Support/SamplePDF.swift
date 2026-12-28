import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// PDFs drawn on the spot, so that no page of anybody's paper is needed in the repo.
public enum SamplePDF {
    public struct Failure: Error {}

    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let margin: CGFloat = 60

    /// - Parameters:
    ///   - columns: the text fills the first column, then goes on in the next.
    ///   - gutter: the space between two columns.
    ///   - password: asked for when the file is opened. An empty one encrypts without asking.
    ///   - sideways: draws the text running up the page, as a wide table is before its page is turned.
    ///   - leading: from one line to the next, when it is not to be the font's own.
    ///   - text: what a page says, by its number from 0. An empty page has no text at all.
    public static func make(
        pages: Int = 1, columns: Int = 1, gutter: CGFloat = 24, password: String? = nil, sideways: Bool = false,
        font: String = "Helvetica", leading: CGFloat? = nil, text: (Int) -> String
    ) throws -> Data {
        let data = NSMutableData()
        var box = page
        var options: [CFString: Any] = [:]
        if let password {
            options[kCGPDFContextUserPassword] = password
            options[kCGPDFContextOwnerPassword] = password.isEmpty ? "owner" : password
        }
        guard let consumer = CGDataConsumer(data: data),
            let context = CGContext(consumer: consumer, mediaBox: &box, options as CFDictionary)
        else { throw Failure() }
        for number in 0..<pages {
            context.beginPDFPage(nil)
            draw(text(number), columns: columns, gutter: gutter, sideways: sideways, font: font, leading: leading, in: context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// The same file with every page turned, cut to a smaller visible part, or both.
    public static func turned(_ data: Data, by degrees: Int = 0, crop: CGRect? = nil) throws -> Data {
        guard let document = PDFDocument(data: data) else { throw Failure() }
        for page in (0..<document.pageCount).compactMap(document.page(at:)) {
            page.rotation = degrees
            if let crop { page.setBounds(crop, for: .cropBox) }
        }
        guard let turned = document.dataRepresentation() else { throw Failure() }
        return turned
    }

    /// A page with a drawing and no text, as a scan has.
    public static func withoutText() throws -> Data { try make { _ in "" } }

    /// Pages that are only pictures of text, as a scanner makes them: 300 dots to the inch, in grey.
    public static func scanned(pages: Int, text: (Int) -> String) throws -> Data {
        let scale = 300.0 / 72
        let data = NSMutableData()
        var box = page
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw Failure() }
        for number in 0..<pages {
            guard
                let sheet = CGContext(
                    data: nil, width: Int(page.width * scale), height: Int(page.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { throw Failure() }
            // Paper is not quite white.
            sheet.setFillColor(gray: 0.96, alpha: 1)
            sheet.fill(CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height))
            sheet.scaleBy(x: scale, y: scale)
            sheet.setFillColor(gray: 0, alpha: 1)
            draw(text(number), columns: 1, gutter: 0, sideways: false, font: "Helvetica", leading: nil, in: sheet)
            context.beginPDFPage(nil)
            // Through a JPEG file, or the PDF would hold every dot and be many times as large.
            let file = NSMutableData()
            guard let picture = sheet.makeImage(),
                let writer = CGImageDestinationCreateWithData(file, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw Failure() }
            CGImageDestinationAddImage(writer, picture, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
            guard CGImageDestinationFinalize(writer), let source = CGImageSourceCreateWithData(file, nil),
                let jpeg = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw Failure() }
            context.draw(jpeg, in: page)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    public static func locked(password: String) throws -> Data {
        try make(password: password) { _ in "Behind a password" }
    }

    /// Cut off halfway, as a download that stopped.
    public static func truncated() throws -> Data {
        let whole = try make(pages: 3) { "Page \($0 + 1)" }
        return whole.prefix(whole.count / 2)
    }

    private static func draw(
        _ text: String, columns: Int, gutter: CGFloat, sideways: Bool, font: String, leading: CGFloat?,
        in context: CGContext
    ) {
        guard !text.isEmpty else {
            context.setFillColor(gray: 0.8, alpha: 1)
            context.fill(page.insetBy(dx: margin, dy: margin))
            return
        }
        let size = sideways ? CGSize(width: page.height, height: page.width) : page.size
        if sideways {
            context.translateBy(x: page.width, y: 0)
            context.rotate(by: .pi / 2)
        }
        let font = CTFontCreateWithName(font as CFString, 11, nil)
        var attributes: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font]
        if var leading {
            attributes[.init(kCTParagraphStyleAttributeName as String)] = withUnsafePointer(to: &leading) { value in
                let size = MemoryLayout<CGFloat>.size
                let settings = [CTParagraphStyleSpecifier.minimumLineHeight, .maximumLineHeight].map {
                    CTParagraphStyleSetting(spec: $0, valueSize: size, value: value)
                }
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
        let words = NSAttributedString(string: text, attributes: attributes)
        let setter = CTFramesetterCreateWithAttributedString(words)
        let width = (size.width - 2 * margin - CGFloat(columns - 1) * gutter) / CGFloat(columns)
        var start = 0
        for column in 0..<columns where start < words.length {
            let x = margin + CGFloat(column) * (width + gutter)
            let box = CGRect(x: x, y: margin, width: width, height: size.height - 2 * margin)
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: start, length: 0), CGPath(rect: box, transform: nil), nil)
            CTFrameDraw(frame, context)
            start += CTFrameGetVisibleStringRange(frame).length
        }
    }
}
