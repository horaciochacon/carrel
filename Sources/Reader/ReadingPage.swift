import Foundation
import PDFKit

/// A page whose highlights can change while PDFKit draws it.
///
/// PDFKit copies a page's list of annotations on other threads: once when it makes the view of the
/// page, and again for each piece of the page it draws. Nothing keeps that apart from adding or
/// removing one, so the copy can hold rubbish, and the app crashes (seen in macOS 26.7). PDFKit makes
/// no copy for the view when the list has been read before. So the reader does that for the first
/// pages, before each jump, and for the pages around the one on show. Pieces are drawn without the
/// list. PDFKit shows annotations in layers of their own, so none is missing from the screen.
final class ReadingPage: PDFPage {
    /// Used on the main thread only. PDFKit makes pages past Swift's `init`, so this begins as zero bytes.
    private var hasRead = false
    /// Between reading the list on another thread and changing it. For all pages, since a page could
    /// not make its own.
    private static let turn = NSRecursiveLock()

    /// On the main thread, before PDFKit makes the page's view.
    func readFirst() {
        // While a page is being made it has no document yet, which its links need. Reading asks for
        // the document again, and must not begin a second time.
        guard Thread.isMainThread, !hasRead, super.document != nil else { return }
        hasRead = true
        _ = super.annotations
    }

    /// For pages the reader did not see coming, as after a long throw of the wheel. In macOS 26.7 PDFKit
    /// was seen to ask a page for this when it makes its view, before it reads the annotations. Only
    /// those pages depend on that order.
    override var document: PDFDocument? {
        readFirst()
        return super.document
    }

    /// Pieces of the page are drawn on other threads.
    override var displaysAnnotations: Bool {
        get {
            readFirst()
            return Thread.isMainThread && super.displaysAnnotations
        }
        set { super.displaysAnnotations = newValue }
    }

    /// Asked on other threads by the reader, for pages about to come, and by the Mac when it looks
    /// for forms, as with VoiceOver.
    override var annotations: [PDFAnnotation] {
        readFirst()
        return Self.turn.withLock { super.annotations }
    }

    override func addAnnotation(_ annotation: PDFAnnotation) { change { super.addAnnotation(annotation) } }
    override func removeAnnotation(_ annotation: PDFAnnotation) { change { super.removeAnnotation(annotation) } }

    private func change(_ work: () -> Void) {
        readFirst()
        // Elsewhere only PDFKit changes them, with a lock of its own. Taking both could stop the app.
        guard Thread.isMainThread else { return work() }
        Self.turn.withLock(work)
    }
}

/// Tells a document to make such pages.
final class PageMaker: NSObject, PDFDocumentDelegate, Sendable {
    /// A document does not hold its delegate.
    static let shared = PageMaker()
    func classForPage() -> AnyClass { ReadingPage.self }
}
