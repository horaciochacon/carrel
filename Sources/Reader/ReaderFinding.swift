import AppKit
import Kit
import Library

/// `/`, and going from match to match.
extension ReaderController {
    var finding: Finding? { looking.finding }
    var isFinding: Bool { !findBar.isHidden }

    func connectFindBar() {
        findBar.typed = { [weak self] in self?.find($0) }
        findBar.stepped = { [weak self] in self?.goToMatch($0) }
        findBar.agreed = { [weak self] in self?.agreeToFind() }
        findBar.closed = { [weak self] in self?.cancelFind() }
        findBar.entered = { [weak self] in
            guard let self, looking.origin == nil else { return }
            looking.origin = pdf?.view.position()
        }
        findBar.left = { [weak self] in self?.endTyping() }
    }

    func beginFind() {
        guard let pdf else { return }
        if pdf.isScan { return tell("This PDF is a scan, so there are no words to find in it.") }
        if isSelecting { endSelection() }
        pdf.view.endSlide()
        workspace.focus = .reader
        findBar.isHidden = false
        // Giving the keyboard to a field that has it would count as leaving it.
        if let editor = findBar.field.currentEditor() { editor.selectAll(nil) } else { view.window?.makeFirstResponder(findBar.field) }
    }

    /// Starts anew with every letter, from where the user began to type.
    func find(_ query: String) {
        guard let pdf, let start = looking.origin ?? pdf.view.position() else { return }
        find(query, from: FindStart(position: start), offset: 1)
    }

    /// Where a search begins.
    private struct FindStart {
        var position: PagePosition
        /// In the text, when that is known better than by what is in sight.
        var spot: Spot?
        /// Whether going to the match is a jump that Control-o takes back.
        var isJump = false

        var page: Int { spot?.page ?? position.page }

        func isBeyond(_ match: Finding.Match, on text: PageText?, backwards: Bool) -> Bool {
            if let spot { return match.range.lowerBound < spot.offset || !backwards && match.range.lowerBound == spot.offset }
            guard let y = position.y, let box = text?.rects(for: match.range).first else { return false }
            return box.y > y
        }
    }

    private func find(_ query: String, from start: FindStart, offset: Int) {
        looking.stop()
        guard let pdf else { return }
        pdf.view.endSlide()
        looking.place = pdf.view.position()
        looking.finding = Finding(query: query, start: start.page)
        guard !query.allSatisfy(\.isWhitespace) else {
            findBar.show("")
            return pdf.updateMarks()
        }
        // The pages are read and searched away from the interface.
        looking.search = Task { [weak self, source = pdf.search] in
            for await page in await source.matches(query, from: start.page) {
                guard let self, !Task.isCancelled else { return }
                await take(page, from: start, offset: offset)
            }
            guard let self, !Task.isCancelled else { return }
            await take(nil, from: start, offset: offset)
        }
    }

    /// - Parameter page: nil after the last one.
    private func take(_ page: PageMatches?, from start: FindStart, offset: Int) async {
        guard let pdf else { return }
        let before = finding?.current
        if hasGoneOn { looking.finding?.dropSteps() }
        if let page { looking.finding?.add([page]) } else { looking.finding?.finish() }
        if before == nil {
            let text = finding?.pages[start.page] == nil ? nil : await pdf.text(start.page)
            guard !Task.isCancelled else { return }
            looking.finding?.begin(offset) { start.isBeyond($0, on: text, backwards: offset < 0) }
        }
        if finding?.current != before {
            guard await showMatch(), before == nil, start.isJump, !Task.isCancelled else { return }
            if !start.position.isSame(as: pdf.view.position()) { pdf.history.jumped(from: start.position) }
        } else if page == nil {
            showFinding()
        } else {
            showSoon()
        }
    }

    /// A common word is on every page, and nobody can see more than some of the changes.
    private func showSoon() {
        guard looking.showing == nil else { return }
        looking.showing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            self?.showFinding()
        }
    }

    private func showFinding() {
        looking.showing?.cancel()
        looking.showing = nil
        guard let finding else { return findBar.show("") }
        findBar.show(finding.text, isWarning: finding.isOver && finding.count == 0)
        pdf?.updateMarks()
    }

    /// Brings the current match into sight, and lets the keys begin to select there.
    /// - Returns: whether it did.
    @discardableResult
    private func showMatch() async -> Bool {
        showFinding()
        guard let pdf, let match = finding?.current else { return false }
        let text = await pdf.text(match.page)
        guard self.pdf === pdf, finding?.current == match, !hasGoneOn, let page = pdf.document.page(at: match.page) else { return false }
        pdf.caret = Spot(page: match.page, offset: match.range.lowerBound)
        let box = text.rects(for: match.range).map(\.frame).union
        if !box.isNull { pdf.view.reveal(box, on: page) }
        looking.place = pdf.view.position()
        pdf.updateMarks()
        return true
    }

    /// Whether the user has moved or begun something else since they asked for a match.
    private var hasGoneOn: Bool { looking.place.map { !$0.isSame(as: pdf?.view.position()) } ?? true }

    func goToMatch(_ offset: Int) {
        guard let pdf, offset != 0 else { return }
        guard finding == nil else {
            if hasGoneOn { looking.finding?.dropSteps() }
            pdf.view.endSlide()
            looking.place = pdf.view.position()
            looking.finding?.step(offset)
            Task { await showMatch() }
            return
        }
        // As in Vim, the last search can be taken up again, from the caret if the user sees it.
        guard !looking.lastQuery.isEmpty, let position = pdf.view.position() else { return }
        findBar.isHidden = false
        findBar.field.stringValue = looking.lastQuery
        let spot = pdf.caret.flatMap { spot in pdf.textIfThere(spot.page).map { pdf.isSeen(spot, text: $0) } == true ? spot : nil }
        find(looking.lastQuery, from: FindStart(position: position, spot: spot, isJump: true), offset: offset)
    }

    /// Return in the field: the keyboard goes back to the page, and the matches stay marked.
    private func agreeToFind() {
        guard !findBar.field.stringValue.allSatisfy(\.isWhitespace) else { return cancelFind() }
        endTyping()
        returnKeyboard()
    }

    /// The user goes on from here, and Control-o leads back to before the search.
    private func endTyping() {
        guard let origin = looking.origin else { return }
        looking.origin = nil
        let query = findBar.field.stringValue
        if !query.allSatisfy(\.isWhitespace) { looking.lastQuery = query }
        // The first match may still be on its way.
        let isComing = finding.map { $0.current == nil && !$0.isOver } ?? false
        if let pdf, isComing || !origin.isSame(as: pdf.view.position()) { pdf.history.jumped(from: origin) }
    }

    /// Escape in the field: back to where the user was.
    private func cancelFind() {
        let place = looking.origin
        looking.origin = nil
        closeFind()
        if let place { pdf?.view.go(to: place) }
    }

    func closeFind() {
        looking.stop()
        guard !findBar.isHidden else { return }
        let hadKeyboard = findBar.field.currentEditor() != nil
        findBar.isHidden = true
        findBar.show("")
        pdf?.updateMarks()
        if hadKeyboard { returnKeyboard() }
    }

    private func returnKeyboard() { view.window?.makeFirstResponder(pdf?.view ?? view) }

    /// Escape while reading.
    func clear() {
        if isFinding { return closeFind() }
        workspace.currentHighlight = nil
        pdf?.caret = nil
        pdf?.updateMarks()
    }

    func addMatches(to marks: inout PageMarks, on page: Int, text: PageText) {
        guard let finding, let ranges = finding.pages[page] else { return }
        for range in ranges {
            let boxes = text.rects(for: range).map(\.frame)
            if finding.current == Finding.Match(page: page, range: range) { marks.match = boxes } else { marks.matches += boxes }
        }
    }
}
