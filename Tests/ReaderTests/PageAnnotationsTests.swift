import AppKit
import Foundation
import Kit
import Library
import ObjectiveC
import PDFKit
import Support
import Synchronization
import Testing

@testable import Reader

/// PDFKit crashes when a page's annotations are read on one thread while they change on another.
@Suite(.serialized) @MainActor struct PageAnnotationsTests {
    /// Every page has a link and a square, so that PDFKit has something to read.
    private func linked(pages: Int) throws -> Data {
        let plain = try #require(PDFDocument(data: SamplePDF.make(pages: pages) { "Page \($0 + 1)" }))
        for number in 0..<pages {
            let link = PDFAnnotation(bounds: CGRect(x: 60, y: 60, width: 30, height: 10), forType: .link, withProperties: nil)
            link.url = URL(string: "https://example.org")
            plain.page(at: number)?.addAnnotation(link)
            // PDFKit makes a layer for this one, and none for a link without a frame.
            plain.page(at: number)?.addAnnotation(
                PDFAnnotation(bounds: CGRect(x: 120, y: 60, width: 30, height: 10), forType: .square, withProperties: nil))
        }
        return try #require(plain.dataRepresentation())
    }

    private func document(pages: Int) throws -> PDFDocument { try read(linked(pages: pages)) }

    /// As the app reads a file, which need not stay.
    private func read(_ data: Data) throws -> PDFDocument {
        let folder = try TemporaryFolder()
        return try readPDF(folder.file(data)).document
    }

    private func shown(_ document: PDFDocument) -> (pdf: ReadingPDF, window: NSWindow) {
        let pdf = ReadingPDF(file: URL(filePath: "/made/up.pdf"), stamp: nil, document: document, data: Data())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 744, height: 700), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(pdf.view)
        window.contentView?.layoutSubtreeIfNeeded()
        return (pdf, window)
    }

    /// The crash comes from a copy of the list made on another thread, whoever asked for it. How
    /// PDFKit gets there may change with macOS, so this watches the copying itself.
    @Test func theListOfAnnotationsIsCopiedOnlyOnTheMainThread() async throws {
        let copies = try Copies()
        defer { copies.stop() }
        let desk = try await Desk(pdf: linked(pages: 20))
        let document = try #require(desk.pdf?.document)
        for page in [5, 2, 12] {
            desk.reader.go(to: PagePosition(page: page))
            try await Task.sleep(for: .milliseconds(200))
        }
        // The wheel moves the pages without asking the reader.
        let clip = try #require(desk.view.documentView?.enclosingScrollView?.contentView)
        for _ in 0..<20 {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + 250))
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(copies.elsewhere == 0)
        // So far that nobody has read the page ahead. If only this fails, PDFKit no longer asks a page for
        // its document before it reads the annotations, as `ReadingPage.document` needs.
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: 0))
        try await Task.sleep(for: .milliseconds(300))
        #expect(copies.elsewhere == 0)
        #expect(copies.isOnMain(try #require(document.page(at: 19))))
        // Or it would have watched nothing.
        for page in [0, 5, 2, 12] { #expect(copies.isOnMain(try #require(document.page(at: page)))) }
    }

    /// What PDFKit does for each piece of a page. It ends the whole test run where this is not safe.
    @Test(arguments: [true, false]) func aPageCanBeReadElsewhereWhileHighlightsChange(isDrawn: Bool) async throws {
        let document = try document(pages: 1)
        let page = try #require(document.page(at: 0))
        // Only what is tried here: the page used on two threads at once, as PDFKit does.
        nonisolated(unsafe) let elsewhere = page
        let reading = Task.detached {
            var count = 0
            let context = CGContext(
                data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
            while !Task.isCancelled {
                autoreleasepool {
                    if isDrawn { context.map { elsewhere.draw(with: .mediaBox, to: $0) } } else { _ = elsewhere.annotations.count }
                }
                count += 1
            }
            return count
        }
        let end = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < end {
            let all = (0..<8).map { _ in
                PDFAnnotation(bounds: CGRect(x: 60, y: 90, width: 90, height: 12), forType: .highlight, withProperties: nil)
            }
            all.forEach(page.addAnnotation)
            all.forEach(page.removeAnnotation)
        }
        reading.cancel()
        #expect(await reading.value > 0)
        #expect(page.annotations.count == 2)
    }

    /// PDFKit shows highlights and other annotations in layers over the page. With its own pages there are as many.
    @Test func highlightsAndOtherAnnotationsAreStillShown() async throws {
        var layers: [Bool: [String: Int]] = [:]
        for isOurs in [true, false] {
            let document = try document(pages: 3)
            if !isOurs { document.delegate = nil }
            let (pdf, window) = shown(document)
            defer { window.close() }
            #expect(document.page(at: 0) is ReadingPage == isOurs)
            pdf.layer.set(
                [0, 1].map { page in
                    Highlight(
                        id: "h\(page)", part: "main", page: page, rects: [Rect(x: 60, y: 90, w: 90, h: 12)], start: nil, length: nil,
                        colour: 1, text: "",
                        created: .now)
                })
            try await Task.sleep(for: .milliseconds(300))
            layers[isOurs] = annotationLayers(in: try #require(pdf.view.layer))
        }
        #expect(layers[true] == layers[false])
        #expect(layers[true]?["PDFPageLayerMarkupAnnotationEffect"] == 2)
        #expect(layers[true]?["PDFPageLayerAnnotationEffect"] ?? 0 >= 2)
    }

    private func annotationLayers(in layer: CALayer) -> [String: Int] {
        var counts: [String: Int] = [:]
        let name = String(describing: type(of: layer))
        // A highlight has a layer for each of its lines.
        if name.contains("AnnotationEffect") { counts[name] = name.contains("Markup") ? layer.sublayers?.count ?? 0 : 1 }
        for inner in layer.sublayers ?? [] { counts.merge(annotationLayers(in: inner), uniquingKeysWith: +) }
        return counts
    }

    @Test func linksWithinThePDFStillKnowTheirPage() throws {
        let plain = try #require(PDFDocument(data: SamplePDF.make(pages: 3) { "Page \($0 + 1)" }))
        let link = PDFAnnotation(bounds: CGRect(x: 60, y: 60, width: 30, height: 10), forType: .link, withProperties: nil)
        link.action = PDFActionGoTo(destination: PDFDestination(page: try #require(plain.page(at: 2)), at: CGPoint(x: 0, y: 500)))
        plain.page(at: 0)?.addAnnotation(link)
        let document = try read(try #require(plain.dataRepresentation()))
        let first = try #require(document.page(at: 0)?.annotations.first)
        let goal = try #require((first.action as? PDFActionGoTo)?.destination.page ?? first.destination?.page)
        #expect(document.index(for: goal) == 2)
        #expect(goal is ReadingPage)
    }
}

/// Notes on which thread PDFKit copies a page's list of annotations, for all pages of the reader. It has
/// no public name for that, so the test fails if a later macOS does it by another one.
@MainActor private final class Copies {
    private let method: Method
    private let old: IMP
    private let found = Found()

    private final class Found: Sendable {
        let counts = Mutex((onMain: Set<ObjectIdentifier>(), elsewhere: 0))
    }
    /// Those with the lock of `ReadingPage` do not count.
    var elsewhere: Int { found.counts.withLock(\.elsewhere) }
    func isOnMain(_ page: PDFPage) -> Bool { found.counts.withLock { $0.onMain.contains(ObjectIdentifier(page)) } }

    init() throws {
        let name = NSSelectorFromString("lazilyLoadAnnotations")
        method = try #require(class_getInstanceMethod(PDFPage.self, name))
        old = method_getImplementation(method)
        // Its real shape: no arguments, and a list as the answer.
        let original = unsafeBitCast(old, to: (@convention(c) (PDFPage, Selector) -> Unmanaged<NSArray>?).self)
        let replacement: @convention(block) @Sendable (PDFPage) -> Unmanaged<NSArray>? = { [found] page in
            if Thread.isMainThread {
                found.counts.withLock { _ = $0.onMain.insert(ObjectIdentifier(page)) }
            } else if page is ReadingPage, !Thread.callStackSymbols.contains(where: { $0.contains("ReadingPageC11annotations") }) {
                found.counts.withLock { $0.elsewhere += 1 }
            }
            return original(page, name)
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    func stop() { method_setImplementation(method, old) }
}
