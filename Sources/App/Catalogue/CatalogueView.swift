import AppKit
import Design
import Kit
import Library
import SwiftUI

/// The left panel: search, the papers with a tab, and all others.
///
/// It is a table of the Mac's own, since that only ever makes the rows in sight and stays quick
/// with thousands of papers.
final class CatalogueController: NSViewController, ListActions {
    private let workspace: Workspace
    private let shell: Shell
    private let field = SearchField()
    private let table = CatalogueTable()
    private let scroll = NSScrollView()
    private var watches: [Watch] = []
    private var empty: NSView?
    private var emptyKind: Empty?

    private(set) var items: [CatalogueList.Item] = []
    private var heights: [String: CGFloat] = [:]
    private var shortTitles: [String: String] = [:]
    private var lastQuery = ""
    private var hasGroups = false
    private var tagKinds: [TagKind] = []
    /// The paper on show, kept here for `refresh`. If that asked the workspace itself, the whole list
    /// would be made again with every change of tab.
    private var current: String?

    init(workspace: Workspace) {
        self.workspace = workspace
        shell = Shell.of(workspace)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    /// What gets the keyboard when the focus comes here.
    var list: NSView { table }

    override func loadView() {
        let root = GroundView(Theme.side)
        view = root
        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.group)
        root.setAccessibilityLabel("Catalogue")

        field.delegate = self
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(click)
        table.wheelClicked = { [weak self] in if let self, let key = paper(at: $0) { workspace.open(key) } }
        table.menuAtRow = { [weak self] in self?.menu(at: $0) }
        table.keyboardChanged = { [weak self] in self?.showKeyboard() }
        table.setAccessibilityLabel("Papers")
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 16, right: 0)
        [field, scroll].forEach(root.addSubview)
        root.arrange = { [weak self] in self?.arrange($0) }

        shell.focusSearch = { [weak self] in
            guard let self else { return }
            view.window?.makeFirstResponder(field.input)
        }
        shell.showGroups = { [weak self] in self?.showGroups() }
        watches = [
            Watch { [weak self] in self?.refresh() },
            Watch { [weak self] in
                guard let self else { return }
                // Both are read, so that this runs when either changes.
                let (shown, focus) = (workspace.shown, workspace.focus)
                current = shown?.paper
                if table.selectedRow < 0 { select(current, scrolls: false) }
                if focus == .catalogue { workspace.list = self }
                showCurrent()
            },
        ]
    }

    private func arrange(_ bounds: NSRect) {
        // The panel keeps its width while it slides.
        let width = Metrics.catalogueWidth - 1
        field.frame = NSRect(x: 12, y: Metrics.topBar + 2, width: 212, height: 32)
        let top = field.frame.maxY + 12
        scroll.frame = NSRect(x: 0, y: top, width: width, height: max(0, bounds.height - top))
        empty?.frame = NSRect(x: 0, y: top, width: width, height: max(0, bounds.height - top))
    }

    // MARK: Keeping up

    private func refresh() {
        let query = shell.query
        if field.input.stringValue != query { field.input.stringValue = query }
        if let group = shell.group, workspace.catalogue.isRead, !workspace.catalogue.papers.contains(where: { $0.groups.contains(group) }) {
            shell.group = nil
        }
        hasGroups = CatalogueList.hasGroups(in: workspace)
        tagKinds = workspace.configuration.tags
        let selected = selectedPaper
        items = CatalogueList.items(in: workspace, query: query, group: shell.group)
        table.reloadData()
        showEmpty(query: query)

        let isNewQuery = query != lastQuery
        lastQuery = query
        if isNewQuery {
            select(query.isEmpty ? current : items.lazy.compactMap(\.paper).first)
            if !query.isEmpty { table.scroll(.zero) }
        } else {
            select(selected ?? current, scrolls: false)
        }
        showCurrent()
    }

    private func showCurrent() {
        table.enumerateAvailableRowViews { ground, row in
            (ground as? CatalogueRowGround)?.isCurrent = current != nil && self.paper(at: row) == current
        }
        showKeyboard()
    }

    /// While the user types in the search, the paper that Return would open has the ring.
    private func showKeyboard() {
        let responder = view.window?.firstResponder
        let isInField = (responder as? NSTextView)?.delegate === field.input
        let isShown = responder === table || isInField && !shell.query.isEmpty
        table.enumerateAvailableRowViews { ground, row in
            (ground as? CatalogueRowGround)?.hasKeyboard = isShown && row == self.table.selectedRow
        }
    }

    // MARK: Nothing to list

    private enum Empty: Equatable { case outOfReach, search(String), group(String) }

    private func showEmpty(query: String) {
        let hasPapers = items.contains { $0.paper != nil }
        let kind: Empty? =
            hasPapers
            ? nil
            : !workspace.catalogue.isRead
                ? (shell.problems.isEmpty ? nil : .outOfReach)
                // The centre says so, where there is room.
                : workspace.catalogue.papers.isEmpty
                    ? nil
                    : !query.isEmpty ? .search(query) : shell.group.map(Empty.group)
        guard kind != emptyKind else { return }
        emptyKind = kind
        empty?.removeFromSuperview()
        empty = nil
        guard let kind else { return }
        // Below the heading, whose menu is the way out of an empty group.
        let top: CGFloat = if case .group = kind { 70 } else { 40 }
        let note = NSHostingView(rootView: note(for: kind).frame(maxHeight: .infinity, alignment: .top).padding(.top, top))
        note.safeAreaRegions = []
        view.addSubview(note)
        if case .group = kind { view.addSubview(scroll, positioned: .above, relativeTo: note) }
        empty = note
        view.needsLayout = true
    }

    private func note(for kind: Empty) -> EmptyNote {
        switch kind {
        case .outOfReach:
            EmptyNote(
                "The library is out of reach", "The papers come back as soon as its folder does.", button: "Choose Another Folder…"
            ) { [shell] in shell.chooseFolder() }
        case .search(let query):
            EmptyNote("Nothing found", "No paper or note has “\(query)”.", button: "Clear Search") { [shell] in shell.query = "" }
        case .group(let group):
            EmptyNote("Nothing else in \(group)", "", button: "Show All Papers") { [shell] in shell.group = nil }
        }
    }

    // MARK: The list

    private func paper(at row: Int) -> String? { items.indices.contains(row) ? items[row].paper : nil }
    var selectedPaper: String? { paper(at: table.selectedRow) }

    private func select(_ key: String?, scrolls: Bool = true) {
        guard let key, let row = items.firstIndex(of: .paper(key)) else { return table.deselectAll(nil) }
        select(row: row, scrolls: scrolls)
    }

    private func select(row: Int, scrolls: Bool = true) {
        table.selectRowIndexes([row], byExtendingSelection: false)
        // The heading above the first paper comes along.
        if scrolls { table.scrollRowToVisible(row == 1 ? 0 : row) }
        showKeyboard()
    }

    func move(rows: Int) {
        let papers = items.indices.filter { items[$0].paper != nil }
        guard let last = papers.last else { return }
        guard let now = papers.firstIndex(of: table.selectedRow) else { return select(row: rows > 0 ? papers[0] : last) }
        select(row: papers[min(max(now + rows, 0), papers.count - 1)])
    }

    func goToStart() { if let row = items.firstIndex(where: { $0.paper != nil }) { select(row: row) } }
    func goToEnd() { if let row = items.lastIndex(where: { $0.paper != nil }) { select(row: row) } }
    func openSelected() { if let key = selectedPaper { workspace.open(key, inPlace: true) } }

    /// In the tab on show. With the wheel or Command, as in a browser, in one of its own.
    @objc private func click() {
        let isAside = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        if let key = paper(at: table.clickedRow) { workspace.open(key, inPlace: !isAside) }
    }

    /// The row is chosen first, so that everybody sees which paper it is about.
    private func menu(at row: Int) -> NSMenu? {
        guard paper(at: row) != nil else { return nil }
        select(row: row, scrolls: false)
        workspace.focus = .catalogue
        let menu = NSMenu()
        for group in PaperCommands.contextMenu {
            let items = group.compactMap(workspace.registry.command).filter { $0.isAvailable(workspace) }.map { command in
                let item = NSMenuItem(title: command.title, action: #selector(runItem), keyEquivalent: "")
                (item.target, item.representedObject) = (self, command.id)
                return item
            }
            if !menu.items.isEmpty, !items.isEmpty { menu.addItem(.separator()) }
            items.forEach(menu.addItem)
        }
        return menu
    }

    @objc private func runItem(_ item: NSMenuItem) { if let id = item.representedObject as? String { workspace.run(id) } }

    // MARK: Groups

    private func showGroups(from button: NSView? = nil) {
        let menu = NSMenu()
        let all = NSMenuItem(title: "All Papers", action: #selector(chooseGroup), keyEquivalent: "")
        menu.items =
            [all, .separator()]
            + CatalogueList.groups(in: workspace).map { group in
                let item = NSMenuItem(title: group, action: #selector(chooseGroup), keyEquivalent: "")
                item.representedObject = group
                return item
            }
        for item in menu.items where !item.isSeparatorItem {
            item.target = self
            item.state = item.representedObject as? String == shell.group ? .on : .off
        }
        let anchor = button ?? field
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.maxY + 4 : -4), in: anchor)
    }

    @objc private func chooseGroup(_ item: NSMenuItem) { shell.group = item.representedObject as? String }
}

extension CatalogueController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let key = paper(at: row) else { return HeadingCell.height }
        let title = workspace.catalogue.summary(key)?.title ?? ""
        let height = heights[title] ?? PaperCell.height(of: title)
        heights[title] = height
        let hasTags = workspace.catalogue.paper(key).map { Tag.isAny(on: $0, kinds: tagKinds) } ?? false
        return height + (hasTags ? PaperCell.tagHeight : 0)
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let ground = CatalogueRowGround()
        ground.isCurrent = paper(at: row) != nil && paper(at: row) == workspace.shown?.paper
        return ground
    }

    func tableView(_ tableView: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) { showKeyboard() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        func reused<Cell: NSView>(_ make: () -> Cell) -> Cell {
            let id = NSUserInterfaceItemIdentifier("\(Cell.self)")
            if let cell = tableView.makeView(withIdentifier: id, owner: nil) as? Cell { return cell }
            let cell = make()
            cell.identifier = id
            return cell
        }
        switch items[row] {
        case .paper(let key):
            let cell = reused { PaperCell() }
            let summary = workspace.catalogue.summary(key)
            cell.show(
                summary, title: shortTitle(summary?.title ?? ""), key: key, isOpen: workspace.openPapers.contains(key), tags: tags(of: key))
            cell.press = { [weak self] in self?.workspace.open(key, inPlace: true) }
            return cell
        case .openHeading, .allHeading:
            let cell = reused { HeadingCell() }
            let isAll = items[row] == .allHeading
            cell.show(isAll ? "All papers" : "Open", hasMenu: isAll && hasGroups, group: shell.group)
            cell.openMenu = { [weak self] in self?.showGroups(from: $0) }
            return cell
        }
    }

    private func tags(of key: String) -> [Tag] {
        workspace.catalogue.paper(key).map { Tag.of($0, kinds: tagKinds) } ?? []
    }

    private func shortTitle(_ title: String) -> String {
        if let short = shortTitles[title] { return short }
        let short = PaperCell.shortened(title)
        shortTitles[title] = short
        return short
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { paper(at: row) != nil }
}

extension CatalogueController: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        shell.query = field.input.stringValue
        // The results are there before the letter shows.
        Watch.catchUp()
    }

    func controlTextDidBeginEditing(_ notification: Notification) { showKeyboard() }
    func controlTextDidEndEditing(_ notification: Notification) { showKeyboard() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): openSelected()
        case #selector(NSResponder.moveDown(_:)): move(rows: 1)
        case #selector(NSResponder.moveUp(_:)): move(rows: -1)
        // First the words go, then the field.
        case #selector(NSResponder.cancelOperation(_:)):
            if shell.query.isEmpty { view.window?.makeFirstResponder(table) } else { shell.query = "" }
        default: return false
        }
        return true
    }
}
