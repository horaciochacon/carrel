import AppKit
import Kit
import Library

/// Choosing text with the keys, and what is done with it.
extension ReaderController {
    var isSelecting: Bool { work != nil }
    var selection: TextSelection? { work?.selection }

    func beginSelecting() {
        guard let pdf, let paper, let part else { return }
        if let work {
            // With the mouse's choice in hand, the keys take it from there.
            return work.exact == nil ? endSelection() : takeOver()
        }
        if pdf.isScan { return tell(Self.scanText) }
        let new = SelectionWork(in: pdf, paper: paper.id, part: part)
        let earlier = finishing
        begin(new)
        new.begin(after: earlier?.pdf === pdf && earlier?.isLeft == false ? earlier : nil)
    }

    func begin(_ new: SelectionWork) {
        work = new
        looking.place = nil
        workspace.currentHighlight = nil
        new.gaveUp = { [weak self, weak new] text in
            guard let self, let new else { return }
            if work === new { work = nil }
            tell(text)
            new.pdf.updateMarks()
        }
    }

    func extend(_ motion: Motion, count: Int) {
        guard let work else { return }
        takeOver()
        work.extend(motion, count: count)
    }

    private func takeOver() {
        guard let work, work.exact != nil else { return }
        work.takeOver()
        hideStrip()
        pdf?.view.clearSelection()
        pdf?.updateMarks()
    }

    /// Gives up what is selected. What has been asked for already goes on by itself.
    func endSelection() {
        if let start = work?.selection?.start { work?.pdf.caret = start }
        work?.cancel()
        work = nil
        area = nil
        clearSelected()
    }

    private func hideStrip() {
        chosen = nil
        stripHost.isHidden = true
    }

    private func clearSelected() {
        hideStrip()
        guard let pdf else { return }
        if pdf.view.currentSelection != nil { pdf.view.clearSelection() }
        pdf.updateMarks()
    }

    func addSelection(to marks: inout PageMarks, on page: Int, text: PageText) {
        if let work {
            guard work.exact == nil, let selection = work.selection else { return }
            let range = selection.range(on: page, of: text)
            if !range.isEmpty { marks.selection = text.rects(for: range).map(\.frame) }
            if selection.head.page == page {
                marks.caret = text.caret(
                    at: selection.head.offset, isAfter: selection.head > selection.anchor && !selection.stopsBeforeHead)
            }
        } else if let caret = pdf?.caret, caret.page == page {
            marks.caret = text.caret(at: caret.offset, isAfter: false)
        }
    }

    // MARK: Highlighting

    /// - Parameter colour: nil for the one used last.
    func highlight(_ colour: Int?) {
        let colour = colour ?? edits.colour
        // Kept by the work itself, which may outlive this reader and the tab.
        finish { [weak self, edits, workspace] work, passages in
            let ids = edits.add(passages, colour: colour, part: work.part.id, in: work.paper)
            if ids.isEmpty { workspace.notice = "The highlight was not saved, because its paper is not in the library any more." }
            guard let self, self.pdf === work.pdf else { return }
            showNow()
            if !work.isLeft, self.work == nil { choose(ids.first) }
        }
    }

    /// The page must not wait for the watches, which come a moment later.
    func showNow() {
        if let key = paper?.id, let paper = workspace.catalogue.paper(key) { showHighlights(of: paper) }
    }

    /// Ends the selection. The next key is for reading again, also when the work has to wait.
    private func finish(_ use: @escaping (SelectionWork, [Passage]) -> Void) {
        guard let work else { return }
        if work.selection.map({ $0.pages.count > SelectionWork.mostPages }) == true { return tell(SelectionWork.tooLong) }
        self.work = nil
        finishing = work
        work.finish { [unowned work] in use(work, $0) }
        if !work.isDone { edits.wait(for: work) }
        clearSelected()
    }

    func copyWithCitation() {
        if isSelecting {
            finish { [weak self] work, passages in
                guard let self, let first = passages.first?.page, let last = passages.last?.page else { return }
                copy(Self.joined(passages), of: work.paper, part: work.part, from: first...last)
            }
        } else if let current, let paper, let part {
            guard !current.text.isEmpty else { return tell("This highlight is a drawn area, with no text to copy.") }
            copy(current.text, of: paper.id, part: part, from: current.page...current.page)
        }
    }

    private func copy(_ passage: String, of paper: String, part: PDFPart, from pages: ClosedRange<Int>) {
        guard !passage.isEmpty else { return }
        // Page 2 of an appendix is not page 2 of the paper. The note says it in the same way.
        let label = part.isMain ? "" : "\(part.label), "
        let number = pages.count == 1 ? "p. \(pages.lowerBound + 1)" : "pp. \(pages.lowerBound + 1)-\(pages.upperBound + 1)"
        put("\"\(passage)\" [@\(paper), \(label)\(number)]")
        tell("Copied with its citation")
    }

    private func put(_ text: String) {
        pasteboard.setText(text)
    }

    /// The Mac's own Copy: only the words, and they stay selected.
    func copySelection() {
        work?.read { [weak self] passages in
            if !passages.isEmpty { self?.put(Self.joined(passages)) }
        }
    }

    func copiesSelection() -> Bool { isSelecting }

    /// A word split over two pages is made whole as one split over two lines is.
    private static func joined(_ passages: [Passage]) -> String {
        guard let first = passages.first else { return "" }
        return passages.dropFirst().reduce(first.text) { text, next in
            let both = "\(text)\n\(next.text)"
            return PageText(string: both, bounds: []).quote(0..<both.utf16.count, isWord: Spelling.isWord)
        }
    }

    /// The highlight the user is at goes away, after a question if there is a thought on it.
    static func deleteCurrent(in workspace: Workspace) {
        guard let paper = workspace.currentPaper?.id, let id = workspace.currentHighlight else { return }
        let edits = HighlightEdits.of(workspace)
        workspace.holding { await edits.remove(id, in: paper) }
    }
}
