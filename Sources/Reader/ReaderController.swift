import AppKit
import Design
import Kit
import Library
import PDFKit
import SwiftUI

/// Shows the PDFs of one tab's paper and does what the reading keys ask.
///
/// Selecting, finding and the mouse are in files of their own.
@MainActor final class ReaderController: NSViewController {
    let workspace: Workspace
    let edits: HighlightEdits
    let pdfs: OpenPDFs
    private let tab: String
    private var watches: [Watch] = []

    /// What is on show, or will be once its file is read.
    var paper: Paper?
    var part: PDFPart?
    /// Not held here, so that one put away for others gives back its memory.
    weak var pdf: ReadingPDF?
    var opening: Task<Void, Never>?
    /// The highlight to go to once the PDF is there.
    var wanted: String?
    private var isOnShow = false
    /// The current highlight the page went to last.
    private var broughtHighlight: String?

    // Selecting, in `ReaderSelecting.swift` and `ReaderMouse.swift`.
    /// The selection the user is making.
    var work: SelectionWork?
    /// The one used last, which may still wait for the text of its page.
    weak var finishing: SelectionWork?
    /// A rectangle while it is being drawn.
    var area: (page: Int, box: CGRect)?
    /// For the colour strip, until the keys take over or the selection ends.
    var chosen: MouseChoice?
    /// Set by tests, which must not open the browser.
    var openLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Another one in tests, which must leave alone what the user copied.
    var pasteboard = NSPasteboard.general
    /// Asks for the place of a copy, with a name to begin with. Tests answer by themselves.
    var askWhere: (String, NSWindow?) async -> URL? = { await ReaderController.askWithPanel($0, over: $1) }

    // Finding, in `ReaderFinding.swift`.
    var looking = FindState()
    let findBar = FindBar()

    let stripHost = NSHostingView(fixed: AnyView(EmptyView()))
    let dim = DimView()
    let hint = HintView()
    var message: NSView?
    /// Why there is no page.
    var problem: PDFProblem?
    var settling: Task<Void, Never>?
    private var lastScroll = ContinuousClock.now

    /// - Parameter tab: the one it belongs to; it follows that tab's PDF by itself.
    init(tab: WorkspaceTab, workspace: Workspace) {
        self.tab = tab.id
        self.workspace = workspace
        edits = HighlightEdits.of(workspace)
        pdfs = OpenPDFs.of(workspace)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    isolated deinit {
        opening?.cancel()
        looking.search?.cancel()
        settling?.cancel()
    }

    override func loadView() {
        let root = ReaderView()
        view = root
        root.controller = self
        dim.frame = root.bounds
        dim.autoresizingMask = [.width, .height]
        stripHost.isHidden = true
        findBar.isHidden = true
        hint.isHidden = true
        for view in [dim, stripHost, findBar, hint] as [NSView] { root.addSubview(view) }
        connectFindBar()
        watches = [
            Watch { [weak self] in self?.follow() },
            Watch { [weak self] in
                guard let self, let key = paper?.id ?? ownTab?.paper, let paper = workspace.catalogue.paper(key) else { return }
                showHighlights(of: paper)
            },
            Watch { [weak self] in
                guard let self else { return }
                _ = workspace.currentHighlight
                currentChanged()
            },
        ]
    }

    var ownTab: WorkspaceTab? { workspace.tabs.first { $0.id == tab } }
    private var isCurrent: Bool { workspace.shown.map { WorkspaceTab(view: $0.view, paper: $0.paper).id } == tab }

    // MARK: On show and off

    /// Called when the view comes into a window, or leaves it.
    func appeared(_ appears: Bool) {
        guard appears != isOnShow else { return }
        isOnShow = appears
        if appears {
            workspace.reader = self
            // One put away and brought back shows what its tab says now.
            guard let paper, let part else { return follow() }
            show(paper: paper, part: part, position: ownTab?.positions[part.id])
        } else {
            leave()
        }
    }

    /// Goes along with the tab, whose PDF the user can change, and with the paper.
    private func follow() {
        guard isCurrent, let key = workspace.shown?.paper, let now = workspace.catalogue.paper(key) else { return }
        guard let shown = now.part(workspace.shown?.part) else {
            // The PDF was removed, or the paper had none until now.
            if let first = now.parts.first, let place = workspace.tabs.firstIndex(where: { $0.id == tab }) {
                workspace.tabs[place].part = first.id
            }
            return
        }
        let isSame = paper?.id == now.id && part == shown
        paper = now
        if isSame { return checkFile() }
        show(paper: now, part: shown, position: ownTab?.positions[shown.id])
    }

    // MARK: Remarks

    /// A line at the foot of the page that goes away by itself.
    func tell(_ text: String) {
        hint.show(text, for: .seconds(text.count > 40 ? 7 : 1.6))
        view.needsLayout = true
    }
    var shownHint: String? { hint.isHidden ? nil : hint.text }

    func arrange(_ bounds: NSRect) {
        let size = FindBar.size
        findBar.frame = NSRect(x: bounds.maxX - size.width - 18, y: bounds.maxY - size.height - 12, width: size.width, height: size.height)
        let width = min(hint.wantedWidth, bounds.width - 40)
        hint.frame = NSRect(x: (bounds.midX - width / 2).rounded(), y: bounds.minY + 18, width: width, height: 32)
        placeStrip()
    }

    // MARK: Highlights

    func showHighlights(of paper: Paper) {
        // Read in any case, or the watch would not see a change later.
        let all = edits.highlights(of: paper)
        self.paper = paper
        guard let pdf, let part else { return }
        pdf.layer.set(all.filter { $0.part == part.id })
        pdf.updateMarks()
    }

    private func currentChanged() {
        guard let pdf, isCurrent else { return }
        pdf.updateMarks()
        // Going to one reads the place in the tab, so this runs again when the user scrolls away.
        guard workspace.currentHighlight != broughtHighlight else { return }
        broughtHighlight = workspace.currentHighlight
        if let current { bring(current) }
    }

    /// Makes a highlight the current one because of something done on the page, which stays where it is.
    func choose(_ id: String?) {
        broughtHighlight = id
        workspace.currentHighlight = id
        pdf?.updateMarks()
    }

    /// Into sight, if nothing of it is.
    func bring(_ highlight: Highlight) {
        guard let pdf, let page = pdf.document.page(at: highlight.page) else { return }
        pdf.view.endSlide()
        guard !isInSight(highlight) else { return }
        let before = pdf.view.position()
        let box = highlight.rects.map(\.frame).filter(\.isUsable).union
        guard !box.isNull else { return go(to: PagePosition(page: highlight.page)) }
        pdf.view.reveal(box, on: page)
        if let before { pdf.history.jumped(from: before) }
    }

    private func isInSight(_ highlight: Highlight) -> Bool {
        guard let pdf, let page = pdf.document.page(at: highlight.page) else { return false }
        return highlight.rects.map(\.frame).contains { $0.isUsable && pdf.view.isInSight($0, on: page) }
    }

    /// The highlight that commands act on, if it is on show here.
    var current: Highlight? { workspace.currentHighlight.flatMap { pdf?.layer.highlight($0) } }

    func marks(for page: Int, in pdf: ReadingPDF) -> PageMarks {
        var marks = PageMarks()
        if let current, current.page == page {
            marks.current = HighlightLayer.apart(current.rects.map(\.frame))
            marks.currentColour = current.colour
        }
        if let area, area.page == page { marks.area = area.box }
        guard let text = pdf.textIfThere(page) else { return marks }
        addSelection(to: &marks, on: page, text: text)
        addMatches(to: &marks, on: page, text: text)
        return marks
    }

    // MARK: The place in the tab

    /// Moves that the user can take back with Control-o.
    func go(to position: PagePosition, room: CGFloat = 0) { jump { $0.go(to: position, room: room) } }

    private func jump(_ move: (PageView) -> Void) {
        guard let pdf else { return }
        pdf.view.endSlide()
        let before = pdf.view.position()
        move(pdf.view)
        if let before, !before.isSame(as: pdf.view.position()) { pdf.history.jumped(from: before) }
    }

    /// The strip over the page counts pages, so a new page is told at once and the exact place when
    /// the page has come to rest.
    func tellPosition(onlyPage: Bool = false) {
        guard let pdf, let part, let position = pdf.view.position(), !position.isSame(as: pdf.told) else { return }
        if onlyPage, position.page == pdf.told?.page { return }
        if position.page != pdf.told?.page { pdf.readAnnotations(around: position.page) }
        pdf.told = position
        workspace.keep(position, of: part.id, in: tab)
    }

    /// Reads the text of the pages in sight, so that no key has to wait for it.
    private func readShownText() {
        guard let pdf else { return }
        let pages = pdf.shownPages.filter { pdf.textIfThere($0) == nil }
        guard !pages.isEmpty else { return }
        Task { [weak self] in
            for page in pages { _ = await pdf.text(page) }
            guard let self, self.pdf === pdf else { return }
            pdf.updateMarks()
        }
    }
}

// MARK: - From the pages

extension ReaderController {
    /// Whether nothing is left to do after a scroll.
    var isAtRest: Bool { settling == nil }

    func scrolled() {
        tellPosition(onlyPage: true)
        // Also while it is hidden, for the selection may come back into sight.
        if chosen != nil { placeStrip() }
        lastScroll = .now
        guard settling == nil else { return }
        settling = Task { [weak self] in
            // One task for the whole scroll, however many steps it has.
            while let last = self?.lastScroll, !Task.isCancelled {
                let left = Duration.milliseconds(180) - (.now - last)
                if left <= .zero { break }
                try? await Task.sleep(for: left)
            }
            guard let self, !Task.isCancelled else { return }
            settling = nil
            tellPosition()
            readShownText()
        }
    }

    func shownPagesChanged() {
        guard settling == nil else { return }
        readShownText()
    }
}

// MARK: - What keys and other features ask

extension ReaderController: ReaderActions {
    /// As far as three lines of small print.
    private static let line: CGFloat = 46

    func scroll(lines: Int) { pdf?.view.move(by: -CGFloat(clamped(lines)) * Self.line) }

    func scroll(halfPages: Int) {
        pdf?.view.move(by: -CGFloat(clamped(halfPages)) * view.bounds.height / 2, slides: true)
    }

    private func clamped(_ count: Int) -> Int { min(max(count, -100_000), 100_000) }

    func goToStart() { jump { $0.goToStart() } }
    func goToEnd() { jump { $0.goToEnd() } }
    func goToPage(_ number: Int) { go(to: PagePosition(page: number - 1)) }

    func goInHistory(_ offset: Int) {
        pdf?.view.endSlide()
        guard let pdf, let now = pdf.view.position(), let place = pdf.history.go(offset, from: now) else { return }
        pdf.view.go(to: place)
    }

    func goToHighlight(_ offset: Int) {
        guard let pdf, offset != 0 else { return }
        let all = pdf.layer.inOrder
        guard !all.isEmpty else { return tell("Nothing is highlighted in this PDF yet.") }
        var goal: Int
        if let now = all.firstIndex(where: { $0.id == workspace.currentHighlight }), isInSight(all[now]) {
            goal = now + offset
        } else {
            // From what the user sees now.
            let place = pdf.view.position() ?? PagePosition(page: 0)
            let next =
                all.firstIndex { highlight in
                    let top = highlight.top ?? 0
                    return highlight.page > place.page || highlight.page == place.page && top <= place.y ?? .infinity
                } ?? all.count
            goal = offset > 0 ? next + offset - 1 : next + offset
        }
        goal = min(max(goal, 0), all.count - 1)
        reveal(highlight: all[goal].id)
        workspace.currentHighlight = all[goal].id
    }

    func reveal(highlight id: String) {
        guard let pdf, let highlight = pdf.layer.highlight(id) else { return wanted = id }
        bring(highlight)
    }

    func zoom(_ steps: Int?) { pdf?.view.zoom(steps) }
}
