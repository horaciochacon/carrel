import AppKit
import Design
import Kit
import Library
import SwiftUI

/// The middle of the window: tabs, the strip under them, and whatever view the current tab has.
final class CentreController: NSViewController {
    /// A view left behind for longer than this many others is let go. Its tab still has the place. More
    /// than the reader keeps PDFs, which are what takes the memory.
    private static let kept = 30

    private let workspace: Workspace
    private let top: NSHostingView<TabStrip>
    private let strip: NSHostingView<PartStrip>
    private let notices: NSHostingView<NoticeBar>
    /// Has the keyboard when the view on show does not take it.
    let content = Region(Theme.desk)
    private var watches: [Watch] = []
    /// Called when another view came on show, which may have taken the keyboard away with it.
    var shownChanged: () -> Void = {}

    /// The views of tabs, the one shown last at the end.
    private var controllers: [(tab: String, controller: NSViewController)] = []
    private var onShow: NSViewController?
    private var note: NSView?

    init(workspace: Workspace) {
        self.workspace = workspace
        top = NSHostingView(fixed: TabStrip(workspace: workspace, leading: 0))
        strip = NSHostingView(fixed: PartStrip(workspace: workspace))
        notices = NSHostingView(rootView: NoticeBar(workspace: workspace))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = GroundView(Theme.desk)
        view = root
        for hosting in [top, strip, notices] as [NSView] { root.addSubview(hosting) }
        notices.safeAreaRegions = []
        root.addSubview(content, positioned: .below, relativeTo: nil)
        root.arrange = { [weak self] in self?.arrange($0) }
        watches = [
            Watch { [weak self] in self?.show() },
            Watch { [weak self] in
                guard let self else { return }
                let leading = leading
                if top.rootView.leading != leading { top.rootView = TabStrip(workspace: workspace, leading: leading) }
                // Without a PDF there is no page to count, and the note below already offers to add one.
                strip.isHidden = workspace.shownPaper?.parts.isEmpty ?? true
                notices.isHidden = NoticeBar.texts(in: workspace).isEmpty
                view.needsLayout = true
            },
        ]
    }

    /// The window's buttons are gone then, and need no room.
    var isFullScreen = false { didSet { top.rootView = TabStrip(workspace: workspace, leading: leading) } }
    private var leading: CGFloat { workspace.showsCatalogue || isFullScreen ? 0 : 70 }

    private func arrange(_ bounds: NSRect) {
        top.frame = NSRect(x: 0, y: 0, width: bounds.width, height: Metrics.topBar)
        var y = Metrics.topBar
        if !strip.isHidden {
            strip.frame = NSRect(x: 0, y: y, width: bounds.width, height: Metrics.strip)
            y += Metrics.strip
        }
        if !notices.isHidden {
            let height = notices.fittingHeight(for: bounds.width)
            notices.frame = NSRect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
        content.frame = NSRect(x: 0, y: y, width: bounds.width, height: max(0, bounds.height - y))
    }

    // MARK: What the tab shows

    private func show() {
        // Not `tabs` and `current`, which change with every page that goes by.
        let open = Set(workspace.openTabs)
        controllers.removeAll { !open.contains($0.tab) }
        guard let shown = workspace.shown else {
            let isEmpty = workspace.catalogue.isRead && workspace.catalogue.papers.isEmpty
            let keys = Shell.of(workspace).keys.shownKeys(for: "palette") ?? "⌘K"
            guard workspace.catalogue.isRead else { return put(nil, note: nil) }
            if isEmpty {
                return put(
                    nil,
                    note: EmptyNote(
                        "No papers yet", "Drop a PDF here, or add a paper by its DOI or by hand.",
                        button: "Add a Paper"
                    ) { [workspace] in workspace.run("add-paper") })
            }
            return put(nil, note: EmptyNote("No paper open", "Choose one on the left, or press \(keys) and type an author, year or title."))
        }
        if let key = shown.paper {
            guard let paper = workspace.catalogue.paper(key) else {
                return put(
                    nil,
                    note: EmptyNote(
                        "This paper is not in the library now", "It may have been moved, removed or renamed outside Carrel.",
                        button: "Close Tab"
                    ) { [workspace] in workspace.run("close-tab") })
            }
            if paper.parts.isEmpty, shown.view == WorkspaceTab.reader {
                return put(nil, note: withoutPDF(paper))
            }
        }
        guard let kind = workspace.registry.view(shown.view) else {
            return put(nil, note: EmptyNote("The page will show here", "The reader is not part of this version yet."))
        }
        let id = WorkspaceTab(view: shown.view, paper: shown.paper).id
        guard let controller = controllers.first(where: { $0.tab == id })?.controller ?? workspace.current.map({ kind.make($0, workspace) })
        else { return }
        controllers.removeAll { $0.tab == id }
        controllers.append((id, controller))
        controllers.removeFirst(max(0, controllers.count - Self.kept))
        put(controller, note: nil)
    }

    private func withoutPDF(_ paper: Paper) -> EmptyNote {
        let title = "This paper has no PDF yet", fetch = Shell.of(workspace).fetch
        if let note = fetch.notes[paper.id] {
            if note.isWorking { return EmptyNote(title, note.text) }
            if let next = note.next {
                return EmptyNote(title, note.text, button: next.title) { [workspace] in next.run(paper.id, in: workspace) }
            }
            return EmptyNote(title, note.text, button: "Add a PDF…") { [workspace] in workspace.run("add-pdf") }
        }
        if let doi = paper.reference.doi, paper.searched == doi, !workspace.configuration[LibraryAccess.proxy].isEmpty {
            return EmptyNote(title, "Its details are kept. Your library may have the PDF.", button: "Open Through My Library") {
                [workspace] in
                LibraryAccess.open(paper.id, in: workspace)
            }
        }
        if fetch.source != nil, paper.reference.doi != nil {
            return EmptyNote(title, "It may be openly available. You can also drop the PDF here.", button: "Find the PDF") { [workspace] in
                fetch.begin(paper.id, everything: true, in: workspace)
            }
        }
        return EmptyNote(title, "Its details are kept. Add the PDF to read and highlight it.", button: "Add a PDF…") { [workspace] in
            workspace.run("add-pdf")
        }
    }

    private func put(_ controller: NSViewController?, note: EmptyNote?) {
        self.note?.removeFromSuperview()
        self.note = nil
        if let note {
            let hosting = NSHostingView(fixed: note.frame(maxWidth: .infinity, maxHeight: .infinity))
            place(hosting)
            self.note = hosting
        }
        guard controller !== onShow else { return }
        defer { shownChanged() }
        onShow?.view.removeFromSuperview()
        onShow?.removeFromParent()
        onShow = controller
        guard let controller else { return }
        addChild(controller)
        place(controller.view)
    }

    private func place(_ view: NSView) {
        view.frame = content.bounds
        view.autoresizingMask = [.width, .height]
        content.addSubview(view)
    }

    /// What takes keys in the view on show.
    var responder: NSView {
        guard let view = onShow?.view else { return content }
        return view.firstTaker ?? content
    }
}

extension NSView {
    /// Itself or the first view in it that takes keys.
    fileprivate var firstTaker: NSView? {
        if acceptsFirstResponder { return self }
        for view in subviews where !view.isHidden { if let taker = view.firstTaker { return taker } }
        return nil
    }
}

extension NSHostingView {
    /// How high its content is when it has this width.
    func fittingHeight(for width: CGFloat) -> CGFloat {
        NSHostingController(rootView: rootView).sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }
}
