import AppKit
import Design
import Kit
import Library
import PDFKit
import SwiftUI

/// The colours beside what the mouse selected.
extension ReaderController {
    func showStrip() {
        stripHost.rootView = AnyView(ColourStrip(last: edits.colour) { [weak self] in self?.highlight($0) }.padding(ColourStrip.margin))
        stripHost.isHidden = false
        placeStrip()
        NSAccessibility.post(element: stripHost, notification: .layoutChanged)
    }

    /// Goes along with the page.
    func placeStrip() {
        guard let chosen, let pdf else { return stripHost.isHidden = true }
        func inView(_ box: CGRect, on page: Int) -> CGRect? { pdf.document.page(at: page).map { pdf.view.convert(box, from: $0) } }
        let shown = Set(pdf.shownPages)
        let lines = chosen.lines.filter { shown.contains($0.page) }.compactMap { inView($0.box, on: $0.page) }
        let end = lines.min { $0.minY < $1.minY }
        let pointer =
            chosen.pointer.flatMap { inView(CGRect(origin: $0.point, size: .zero), on: $0.page)?.origin }
            ?? CGPoint(x: end?.maxX ?? 0, y: end?.minY ?? 0)
        let pages = Set(chosen.lines.map(\.page)).compactMap(pdf.document.page).map {
            pdf.view.convert($0.bounds(for: pdf.view.displayBox), from: $0)
        }
        guard let place = ColourStrip.place(beside: lines, pointer: pointer, in: view.bounds.intersection(pages.union)) else {
            return stripHost.isHidden = true
        }
        stripHost.isHidden = false
        stripHost.frame = place.insetBy(dx: -ColourStrip.margin, dy: -ColourStrip.margin)
    }
}

/// What the mouse selected, in the coordinates of its pages. Asking PDFKit for the lines takes too long
/// to do it with every step of a scroll.
struct MouseChoice {
    let lines: [(page: Int, box: CGRect)]
    /// Where the button came up.
    var pointer: (page: Int, point: CGPoint)?
}

// MARK: - The mouse

extension ReaderController: PageViewDelegate {
    func pressed() {
        endSelection()
        finishing?.isLeft = true
        looking.place = nil
        pdf?.caret = nil
        view.window?.makeFirstResponder(pdf?.view)
        pdf?.updateMarks()
    }

    func clicked(at point: CGPoint, on page: PDFPage) {
        guard let pdf else { return }
        let number = pdf.document.index(for: page)
        if let word = page.selectionForWord(at: point), word.numberOfTextRanges(on: page) > 0 {
            let range = word.range(at: 0, on: page)
            if range.length > 0 { pdf.caret = Spot(page: number, offset: range.location) }
        }
        choose(pdf.layer.highlight(at: point, on: number)?.id)
    }

    func selected() {
        guard let pdf, let paper, let part, let selection = pdf.view.currentSelection else { return }
        var ranges: [Int: [Range<Int>]] = [:]
        for page in selection.pages {
            let own = (0..<selection.numberOfTextRanges(on: page)).map { selection.range(at: $0, on: page) }.filter { $0.length > 0 }
            if !own.isEmpty { ranges[pdf.document.index(for: page)] = own.map { $0.location..<$0.location + $0.length } }
        }
        guard !ranges.isEmpty else { return }
        begin(SelectionWork(in: pdf, paper: paper.id, part: part, exact: ranges))
        var chosen = MouseChoice(
            lines: selection.selectionsByLine().flatMap { line in
                line.pages.map { (pdf.document.index(for: $0), line.bounds(for: $0)) }
            })
        // The mouse itself may have gone on since.
        if let event = NSApplication.shared.currentEvent, event.type == .leftMouseUp, event.window === view.window,
            case let pointer = pdf.view.convert(event.locationInWindow, from: nil), let page = pdf.view.page(for: pointer, nearest: true)
        {
            chosen.pointer = (pdf.document.index(for: page), pdf.view.convert(pointer, to: page))
        }
        self.chosen = chosen
        showStrip()
    }

    func isDrawing(_ box: CGRect?, on page: PDFPage) {
        guard let pdf else { return }
        area = box.map { (pdf.document.index(for: page), $0) }
        pdf.updateMarks()
    }

    func drew(_ box: CGRect, on page: PDFPage) {
        guard let pdf, let paper, let part else { return }
        let passage = Passage(page: pdf.document.index(for: page), rects: [Rect(box)], range: nil, text: "")
        let ids = edits.add([passage], colour: edits.colour, part: part.id, in: paper.id)
        showNow()
        choose(ids.first)
    }

    func follow(_ destination: PDFDestination) {
        if let pdf, let place = PagePosition(destination, in: pdf.document) { goToHeading(place) }
    }

    func open(_ link: URL) {
        // A PDF must not be able to open files or start programs.
        guard let scheme = link.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else {
            return tell("This link does not lead to a web page.")
        }
        openLink(link)
    }

    func menu(at point: CGPoint, on page: PDFPage) -> NSMenu? {
        guard let pdf else { return nil }
        if !isSelecting, let highlight = pdf.layer.highlight(at: point, on: pdf.document.index(for: page)) {
            choose(highlight.id)
        }
        let menu = NSMenu()
        for id in ReaderFeature.contextMenu {
            guard let command = workspace.registry.command(id), command.isAvailable(workspace) else { continue }
            let item = NSMenuItem(title: command.title, action: #selector(runItem), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            menu.addItem(item)
        }
        return menu.items.isEmpty ? nil : menu
    }

    @objc private func runItem(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { workspace.run(id) }
    }
}
