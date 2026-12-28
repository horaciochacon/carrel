import AppKit
import Kit

/// Gets the tabs on both sides of the one on show ready, while the user looks at it. After a launch
/// no tab has its PDF yet, and going to one would take as long as opening a paper.
@MainActor final class ReadAhead {
    private weak var workspace: Workspace?
    private weak var pdfs: OpenPDFs?
    private var watch: Watch?
    private var work: Task<Void, Never>?
    /// Where pages are drawn that nobody sees yet.
    private var window: NSWindow?
    /// Not at once, as whoever goes through the tabs needs the processor for the next one.
    private static let pause = Duration.milliseconds(250)

    init(workspace: Workspace, pdfs: OpenPDFs) {
        self.workspace = workspace
        self.pdfs = pdfs
        watch = Watch { [weak self, weak workspace] in
            guard let workspace else { return }
            // Read here, to be told of the next change.
            _ = (workspace.shown, workspace.openTabs)
            self?.begin()
        }
    }

    isolated deinit { work?.cancel() }

    func stop() { work?.cancel() }

    /// Whether its pages are being drawn here, out of sight.
    func holds(_ pdf: ReadingPDF) -> Bool { window != nil && pdf.view.window === window }

    private func begin() {
        work?.cancel()
        work = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            for step in [1, -1] {
                guard !Task.isCancelled else { return }
                await self?.read(step)
            }
        }
    }

    /// - Parameter step: 1 for the tab after the one on show, as `gt` goes, and -1 for the one before.
    private func read(_ step: Int) async {
        guard let workspace, let pdfs, let now = workspace.tabs.firstIndex(where: { $0.id == workspace.current?.id }) else { return }
        let count = workspace.tabs.count
        let tab = workspace.tabs[(now + step + count) % count]
        guard tab.view == WorkspaceTab.reader, tab.id != workspace.current?.id, let paper = tab.paper.flatMap(workspace.catalogue.paper),
            let part = paper.part(tab.part) ?? paper.parts.first
        else { return }
        let file = workspace.store.url(of: part, in: paper.id)
        // What is wrong with a file is said when the user comes to it.
        guard !pdfs.files.contains(file), let pdf = try? await pdfs.read(file, of: paper.id, isAhead: true), !Task.isCancelled,
            pdfs.files.contains(file)
        else { return }
        await draw(pdf, at: tab.positions[part.id], like: (workspace.reader as? ReaderController)?.pdf)
    }

    /// PDFKit draws pages only in a window. They stay drawn when the view goes to another one.
    private func draw(_ pdf: ReadingPDF, at position: PagePosition?, like shown: ReadingPDF?) async {
        guard pdf.view.superview == nil, let shown, let place = shown.view.window?.frame else { return }
        let window = window ?? NSWindow(contentRect: place, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        self.window = window
        // On the same screen, which may have finer dots than another.
        window.setFrame(place, display: false)
        pdf.view.frame = shown.view.frame
        window.contentView?.addSubview(pdf.view)
        window.contentView?.layoutSubtreeIfNeeded()
        if let position { pdf.view.go(to: position) } else { pdf.view.goToStart() }
        // Its pieces are drawn on other threads, and nobody tells when they are there.
        try? await Task.sleep(for: .milliseconds(300))
        if pdf.view.window === window { pdf.view.removeFromSuperview() }
    }
}
