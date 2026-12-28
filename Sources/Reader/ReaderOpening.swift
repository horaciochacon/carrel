import AppKit
import Design
import Kit
import Library
import PDFKit
import SwiftUI

/// Opening the files, and what is said when that does not work.
extension ReaderController {
    /// - Parameter position: nil for where it was left, or the start.
    func show(paper: Paper, part: PDFPart, position: PagePosition?) {
        loadViewIfNeeded()
        let file = workspace.store.url(of: part, in: paper.id)
        if pdf?.file != file || self.part?.id != part.id { leave() }
        self.paper = paper
        self.part = part
        wanted = workspace.currentHighlight
        if let ready = pdfs.ready(file) {
            put(ready, position: position)
            checkFile()
        } else {
            read(file, of: paper.id, position: position)
        }
    }

    private func read(_ file: URL, of paper: String, position: PagePosition?) {
        opening?.cancel()
        opening = Task { [weak self, pdfs] in
            // The tab and the window may both ask for the same file, one right after the other.
            guard !Task.isCancelled else { return }
            do throws(PDFProblem) {
                let pdf = try await pdfs.read(file, of: paper)
                guard let self, !Task.isCancelled else { return }
                put(pdf, position: position)
            } catch {
                guard let self, !Task.isCancelled else { return }
                leave()
                say(error)
            }
        }
    }

    /// Another file may have taken the place of the one in memory.
    func checkFile() {
        guard let pdf, let paper else { return }
        Task { [weak self] in
            let stamp = await FileStamp.of(pdf.file)
            // A file that is gone for a moment is no reason to take away the page.
            guard let self, self.pdf === pdf, let stamp, stamp != pdf.stamp else { return }
            let position = pdf.view.position()
            pdfs.forget(pdf.file)
            read(pdf.file, of: paper.id, position: position)
        }
    }

    private func put(_ pdf: ReadingPDF, position: PagePosition?) {
        opening?.cancel()
        opening = nil
        // Asked now, since the pages tell their place as soon as they are in the window.
        let isNew = pdf.told == nil
        message?.removeFromSuperview()
        message = nil
        problem = nil
        if self.pdf !== pdf || pdf.view.superview !== view {
            if self.pdf !== pdf { leave() }
            self.pdf = pdf
            pdf.view.actions = self
            pdf.marks = { [weak self, weak pdf] page in self.flatMap { me in pdf.map { me.marks(for: page, in: $0) } } ?? PageMarks() }
            fitPages()
            view.addSubview(pdf.view, positioned: .below, relativeTo: dim)
            if let paper { showHighlights(of: paper) }
        }
        // Nobody sent the user anywhere, so the page is where they left it.
        if let position, !position.isSame(as: pdf.told) {
            pdf.view.go(to: position)
        } else if position == nil, isNew {
            pdf.view.goToStart()
        }
        tellPosition()
        if let wanted, let highlight = pdf.layer.highlight(wanted) { bring(highlight) }
        wanted = nil
        pdf.updateMarks()
        shownPagesChanged()
        pdf.readAhead(from: pdf.view.position()?.page ?? 0)
        showExporting()
        saySoIfScan()
    }

    /// The pages keep their old size, and with it their place, until this view has one.
    func fitPages() {
        if !view.bounds.isEmpty { pdf?.view.frame = view.bounds }
    }

    func leave() {
        opening?.cancel()
        opening = nil
        endSelection()
        finishing?.isLeft = true
        closeFind()
        tellPosition()
        settling?.cancel()
        settling = nil
        hint.standing = nil
        hint.isHidden = true
        pdf?.view.removeFromSuperview()
        pdf = nil
    }

    // MARK: Messages

    private func say(_ problem: PDFProblem) {
        guard let part else { return }
        self.problem = problem
        let (title, text) = Self.words(for: problem, with: part.file)
        let note = EmptyNote(title, text, button: "Try Again") { [weak self] in
            guard let self, let paper, let part = self.part else { return }
            show(paper: paper, part: part, position: ownTab?.positions[part.id])
        }
        let hosting = NSHostingView(fixed: note.frame(maxWidth: .infinity, maxHeight: .infinity))
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        message?.removeFromSuperview()
        view.addSubview(hosting, positioned: .above, relativeTo: dim)
        message = hosting
    }

    /// What helps is never to add the PDF again, which would make another part without the highlights.
    static func words(for problem: PDFProblem, with file: String) -> (title: String, text: String) {
        let replace = "with “Replace This PDF…” in the Paper menu"
        return switch problem {
        case .missing:
            (
                "The PDF is not in its folder",
                "“\(file)” was moved or deleted. Put it back in the paper's folder, or choose another copy \(replace)."
            )
        case .damaged:
            ("This PDF cannot be read", "“\(file)” is damaged, or its download stopped halfway. Get a new copy and choose it \(replace).")
        case .locked:
            ("This PDF asks for a password", "Open “\(file)” in Preview, export a copy without the password, and choose that \(replace).")
        }
    }

    static let scanText = "This PDF is a scan, so its words cannot be selected. Hold Option and drag to highlight an area."

    /// Known only when some pages have been read, which a slow file may take a while for.
    private func saySoIfScan() {
        guard let pdf else { return }
        pdf.foundScan = { [weak self, weak pdf] in
            guard let self, let pdf, self.pdf === pdf, !pdf.hasSaidScan else { return }
            pdf.hasSaidScan = true
            tell(Self.scanText)
        }
        if pdf.isScan { pdf.foundScan() }
    }
}
