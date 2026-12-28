import AppKit
import Kit
import Library
import PDFKit

/// One PDF in memory with its pages on show or ready to be, so that coming back to it takes no time.
@MainActor final class ReadingPDF: NSObject {
    let file: URL
    /// Of the file as it was read, to notice another one in its place.
    let stamp: FileStamp?
    let document: PDFDocument
    let layer: HighlightLayer
    let search: PDFSearch
    private let texts: PageTexts
    private(set) var view: PageView!  // Made at the end of `init`, since it asks this object for overlays.

    /// Where the keys begin to select: the last click or match.
    var caret: Spot?
    var history = History()
    /// What the tab was told last. If it says something else now, the user was sent there.
    var told: PagePosition?
    /// The words of the document as far as it has been read.
    private(set) var words = DocumentWords()
    private(set) var isScan = false
    /// Called when it turns out to be one, which may take a slow file a while.
    var foundScan: () -> Void = {}
    var hasSaidScan = false

    /// What to draw over a page.
    var marks: (Int) -> PageMarks = { _ in PageMarks() }
    private var overlays: [Int: PageOverlay] = [:]

    init(file: URL, stamp: FileStamp?, document: PDFDocument, data: Data, width: PageWidth = .full) {
        self.file = file
        self.stamp = stamp
        self.document = document
        layer = HighlightLayer(document: document)
        search = PDFSearch(data: data)
        texts = PageTexts(data: data)
        super.init()
        view = PageView(document: document, overlays: self, width: width)
    }

    isolated deinit {
        reading?.cancel()
        annotationsComing?.cancel()
    }

    var pageCount: Int { document.pageCount }

    // MARK: Text

    /// The pages used last, the latest at the end.
    private var kept: [(page: Int, text: PageText)] = []
    /// Remembered apart, so that looking for text beyond many pictures comes to an end.
    private var blank: Set<Int> = []
    private var coming: [Int: Task<PageText, Never>] = [:]
    /// More than a selection may have pages.
    static let keptTexts = 40

    /// Nil until it has been read.
    func textIfThere(_ page: Int) -> PageText? {
        if blank.contains(page) { return .empty }
        guard let place = kept.firstIndex(where: { $0.page == page }) else { return nil }
        let entry = kept.remove(at: place)
        kept.append(entry)
        return entry.text
    }

    func text(_ page: Int) async -> PageText {
        if let text = textIfThere(page) { return text }
        let work = coming[page] ?? Task { [texts] in await texts.text(of: page) }
        coming[page] = work
        let text = await work.value
        coming[page] = nil
        if text.isBlank {
            blank.insert(page)
        } else if !kept.contains(where: { $0.page == page }) {
            kept.append((page, text))
            kept.removeFirst(max(0, kept.count - Self.keptTexts))
        }
        return text
    }

    /// The PDF's outline, once it has been read.
    private(set) var sections: [Section]?
    private var sectionsComing: Task<[Section], Never>?

    func readSections() async -> [Section] { await outline().value }

    /// Reads it once. The work does not hold this PDF, which may be closed meanwhile.
    @discardableResult private func outline() -> Task<[Section], Never> {
        if let sectionsComing { return sectionsComing }
        let work = Task { [weak self, texts] in
            try? await Task.sleep(for: Self.outlinePause)
            let all = await Section.read(texts.data)
            self?.sections = all
            return all
        }
        sectionsComing = work
        return work
    }

    private var reading: Task<Void, Never>?
    /// For tests: how long a slow file and a long outline take.
    static var scanPause = Duration.zero
    static var outlinePause = Duration.zero

    /// Goes through the whole document at leisure, for the hyphens in passages. Finding is faster after it too.
    func readAhead(from page: Int) {
        guard reading == nil else { return }
        outline()
        reading = Task(priority: .utility) { [weak self, search, texts] in
            try? await Task.sleep(for: Self.scanPause)
            let isScan = await texts.isScan()
            self?.isScan = isScan
            guard !isScan else {
                self?.foundScan()
                return
            }
            // The first highlight must not wait for the dictionary to be loaded.
            _ = Spelling.isWord("reading")
            var left = self?.pageCount ?? 0
            while left > 0, !Task.isCancelled {
                let words = await search.readWords(from: page, atMost: 12)
                self?.words = words
                left -= 12
            }
        }
    }

    private var annotationsComing: Task<Void, Never>?

    /// Reads the annotations of the pages around one, the nearest first, before they come into sight.
    /// A page full of links takes a while, which scrolling must not wait for.
    func readAnnotations(around page: Int) {
        annotationsComing?.cancel()
        let near = (1...4).flatMap { [page + $0, page - $0] }.filter { (0..<pageCount).contains($0) }
        annotationsComing = Task { [document] in
            for number in near where !Task.isCancelled {
                guard let page = document.page(at: number) as? ReadingPage else { continue }
                // Used on two threads at once, for which `ReadingPage.annotations` has a lock.
                nonisolated(unsafe) let shared = page
                await Self.readAnnotations(of: shared)
            }
        }
    }

    @concurrent nonisolated private static func readAnnotations(of page: sending ReadingPage) async { _ = page.annotations }

    /// Whether the user can see a character.
    func isSeen(_ spot: Spot, text: PageText) -> Bool {
        guard let page = document.page(at: spot.page), let box = text.box(at: spot.offset) else { return false }
        return view.bounds.contains(view.convert(box, from: page))
    }

    // MARK: Overlays

    func updateMarks() { for (page, overlay) in overlays { overlay.marks = marks(page) } }
    func overlay(_ page: Int) -> PageOverlay? { overlays[page] }
    /// The pages that can be seen or are next to them.
    var shownPages: [Int] { overlays.keys.sorted() }
}

extension ReadingPDF: @preconcurrency PDFPageOverlayViewProvider {
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        let number = document.index(for: page)
        // A page about to show gets its highlights now, and not a frame later.
        layer.show(page: number)
        let overlay = overlays[number] ?? PageOverlay(page: page, in: view)
        overlays[number] = overlay
        overlay.marks = marks(number)
        return overlay
    }

    func pdfView(_ view: PDFView, willEndDisplayingOverlayView overlay: NSView, for page: PDFPage) {
        let number = document.index(for: page)
        if overlays[number] === overlay { overlays[number] = nil }
    }
}
