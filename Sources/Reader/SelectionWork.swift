import CoreGraphics
import Kit
import Library

/// One selection, from the key or the drag that began it until it is used or given up.
///
/// It holds the PDF and all it needs besides. What was asked of it is done also when the user has
/// clicked elsewhere, gone to another PDF or closed the tab before the text of the page was there.
@MainActor final class SelectionWork {
    let pdf: ReadingPDF
    let paper: String
    let part: PDFPart
    private(set) var selection: TextSelection?
    /// What the mouse chose, exactly as PDFKit has it, until a key changes it.
    private(set) var exact: [Int: [Range<Int>]]?

    /// Whether the user has gone on, so that the page and the caret are no longer its business.
    var isLeft = false
    /// Said to the user when it comes to nothing.
    var gaveUp: (String) -> Void = { _ in }

    /// More would make a highlight for every page of a long document by one slip.
    static let mostPages = 20
    static let tooLong = "Select at most \(mostPages) pages at a time."

    /// By the mouse, or with the keys where `begin` says.
    init(in pdf: ReadingPDF, paper: String, part: PDFPart, exact: [Int: [Range<Int>]]? = nil) {
        self.pdf = pdf
        self.paper = paper
        self.part = part
        guard let exact, let first = exact.keys.min(), let last = exact.keys.max(),
            let start = exact[first]?.map(\.lowerBound).min(), let end = exact[last]?.map(\.upperBound).max()
        else { return }
        self.exact = exact
        selection = TextSelection(from: Spot(page: first, offset: start), to: Spot(page: last, offset: end - 1))
    }

    // MARK: Order

    /// Each gives the page whose text it needs first, or nil when it is done.
    private var waiting: [() -> Int?] = []
    private var isFetching = false
    /// The one before, while it is not done: fast typing does what slow typing does.
    private var earlier: SelectionWork?
    private var isEnded = false
    private var whenDone: [() -> Void] = []

    var isDone: Bool { isEnded && waiting.isEmpty }

    private func enqueue(_ work: @escaping () -> Int?) {
        waiting.append(work)
        workOff()
    }

    private func workOff() {
        guard !isFetching, earlier == nil else { return }
        while let work = waiting.first {
            if let page = work() {
                isFetching = true
                Task {
                    _ = await pdf.text(page)
                    isFetching = false
                    workOff()
                }
                return
            }
            if !waiting.isEmpty { waiting.removeFirst() }
        }
        guard isEnded else { return }
        let told = whenDone
        whenDone = []
        told.forEach { $0() }
    }

    func done() async {
        if !isDone { await withCheckedContinuation { next in whenDone.append { next.resume() } } }
    }

    /// Nothing more is wanted of it.
    func cancel() {
        isLeft = true
        isEnded = true
        waiting = []
        earlier = nil
        if !isFetching { workOff() }
    }

    // MARK: With the keys

    /// At the last click or match, or on the first line in sight.
    /// - Parameter earlier: a selection still being finished, at whose start this one begins.
    func begin(after earlier: SelectionWork?) {
        pdf.view.endSlide()
        // As it is now: until the text is there the user may have clicked or scrolled.
        let caret = pdf.caret
        let first = pdf.view.position()?.page ?? 0
        let seen = Dictionary(
            uniqueKeysWithValues: Set([first, first + 1, caret?.page ?? first]).compactMap { page in
                pdf.document.page(at: page).map { (page, pdf.view.convert(pdf.view.bounds, to: $0)) }
            })
        func isSeen(_ spot: Spot, _ text: PageText) -> Bool {
            guard let box = text.box(at: spot.offset) else { return false }
            return seen[spot.page]?.contains(box) ?? false
        }
        if let earlier, !earlier.isDone {
            self.earlier = earlier
            earlier.whenDone.append { [self] in
                self.earlier = nil
                workOff()
            }
        }
        enqueue { [unowned self, before = self.earlier] in
            if let caret = before?.selection?.start ?? caret {
                guard let text = pdf.textIfThere(caret.page) else { return caret.page }
                if isSeen(caret, text) { return start(at: caret) }
            }
            for page in [first, first + 1] where page < pdf.pageCount {
                guard let text = pdf.textIfThere(page) else { return page }
                let lines = text.order.map { Spot(page: page, offset: text.lines[$0].lowerBound) }
                if let line = lines.first(where: { isSeen($0, text) }) { return start(at: line) }
            }
            waiting = []
            isEnded = true
            gaveUp("There is no text here to select. Hold Option and drag to highlight an area.")
            return nil
        }
    }

    private func start(at spot: Spot) -> Int? {
        selection = TextSelection(at: spot)
        pdf.updateMarks()
        return nil
    }

    func extend(_ motion: Motion, count: Int) {
        enqueue { [unowned self] in
            guard let selection else { return nil }
            switch TextWalk(pageCount: pdf.pageCount, text: pdf.textIfThere).move(selection, motion, count: count) {
            case .needs(let page): return page
            case .done(let moved):
                self.selection = moved
                guard !isLeft else { return nil }
                pdf.updateMarks()
                if let page = pdf.document.page(at: moved.head.page), let box = pdf.textIfThere(moved.head.page)?.box(at: moved.head.offset)
                {
                    pdf.view.follow(box, on: page)
                }
                return nil
            }
        }
    }

    /// The keys go on with what the mouse chose.
    func takeOver() { exact = nil }

    // MARK: Using it

    /// Hands over what is selected, which goes on.
    func read(_ use: @escaping ([Passage]) -> Void) {
        enqueue { [unowned self] in
            switch passages() {
            case .needs(let page): return page
            case .ready(let passages):
                use(passages)
                return nil
            }
        }
    }

    /// Hands over what was selected, now or when its text is there. Nothing can call it off.
    func finish(_ use: @escaping ([Passage]) -> Void) {
        enqueue { [unowned self] in
            guard let selection else { return nil }
            // Known only now if the keys had to wait.
            if selection.pages.count > Self.mostPages {
                gaveUp(Self.tooLong)
                return nil
            }
            switch passages() {
            case .needs(let page): return page
            case .ready(let passages):
                if !isLeft { pdf.caret = selection.start }
                if passages.isEmpty { gaveUp("There are no words in the selection.") } else { use(passages) }
                return nil
            }
        }
        isEnded = true
        workOff()
    }

    private enum Chosen { case needs(Int), ready([Passage]) }

    /// What is selected, a passage for each page.
    private func passages() -> Chosen {
        guard let selection else { return .ready([]) }
        var passages: [Passage] = []
        for page in exact.map({ $0.keys.sorted() }) ?? Array(selection.pages) {
            guard let text = pdf.textIfThere(page) else { return .needs(page) }
            let ranges = (exact?[page] ?? [selection.range(on: page, of: text)]).map(text.trimmed).filter { !$0.isEmpty }
            guard let first = ranges.first, let last = ranges.last else { continue }
            passages.append(
                Passage(
                    page: page, rects: ranges.flatMap(text.rects), range: first.lowerBound..<max(first.upperBound, last.upperBound),
                    text: ranges.map { text.quote($0, words: pdf.words, isWord: Spelling.isWord) }.joined(separator: " ")))
        }
        return .ready(passages)
    }
}

extension TextSelection {
    var start: Spot { min(anchor, head) }
}
