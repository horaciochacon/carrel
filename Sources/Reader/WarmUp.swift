import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Gets the Mac ready to show PDFs, which takes a while the first time in an app. Better around the
/// launch than when the user opens a paper.
@MainActor enum WarmUp {
    private static var early: Task<Data?, Never>?
    private static var isDone = false

    /// What can be done beside the interface: while that makes its window, most of the processor is idle.
    static func beginEarly() {
        guard early == nil else { return }
        early = Task.detached(priority: .utility) {
            guard let data = page(with: picture()), let document = PDFDocument(data: data), let sheet = document.page(at: 0) else {
                return nil
            }
            let size = 300
            let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
            // The page does not hold its document.
            withExtendedLifetime(document) {
                if let context { sheet.draw(with: .mediaBox, to: context) }
            }
            // Without the picture, as with VoiceOver the Mac would look for words in it for seconds after the page is gone.
            return page(with: nil)
        }
    }

    /// Draws a page that nobody sees.
    static func begin() async {
        beginEarly()
        // The papers come on show first.
        try? await Task.sleep(for: .milliseconds(150))
        guard !isDone else { return }
        isDone = true
        guard let data = await early?.value, let document = PDFDocument(data: data) else { return }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = PDFView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        view.displayMode = .singlePageContinuous
        view.stopAnalysis()
        view.document = document
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        // Its pieces are drawn on other threads.
        try? await Task.sleep(for: .milliseconds(500))
        window.contentView = nil
    }

    /// - Parameter picture: fills the page behind a word, as in a scan.
    nonisolated private static func page(with picture: CGImage?) -> Data? {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return nil
        }
        context.beginPDFPage(nil)
        if let picture { context.draw(picture, in: box) }
        let word = NSAttributedString(string: "Carrel", attributes: [.font: NSFont.systemFont(ofSize: 40)])
        context.textPosition = CGPoint(x: 40, y: 140)
        CTLineDraw(CTLineCreateWithAttributedString(word), context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// Kept as a JPEG in the PDF only when it comes from one.
    nonisolated private static func picture() -> CGImage? {
        let size = 64
        guard
            let sheet = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        sheet.setFillColor(gray: 0.9, alpha: 1)
        sheet.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let file = NSMutableData()
        guard let image = sheet.makeImage(), let writer = CGImageDestinationCreateWithData(file, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer), let source = CGImageSourceCreateWithData(file, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
