import Kit
import Library
import Sources

/// Adding and managing papers, and moving around: tabs, side panels, lists, search and the palette.
@MainActor enum LibraryFeature {
    static let feature = Feature(
        commands: PaperCommands.all + library + tabs + places + lists + editing, sources: [PDFSource(), DOISource()],
        settings: AppSettings.all)

    private static let hasTab: @MainActor (Workspace) -> Bool = { $0.shown != nil }
    private static let hasTabs: @MainActor (Workspace) -> Bool = { $0.tabs.count > 1 }

    private static let library = [
        Command(id: "edit-settings", title: "Settings…", keys: ["<D-,>"], menu: MenuBuilder.own) { workspace, _ in
            Task { await Shell.of(workspace).editSettings() }
        },
        Command(id: "choose-library", title: "Choose Library Folder…", menu: "File") { workspace, _ in Shell.of(workspace).chooseFolder() },
    ]

    /// The paper that is chosen where the user is, in the palette or the catalogue.
    private static func chosen(in workspace: Workspace) -> String? {
        let shell = Shell.of(workspace)
        return shell.palette.isOpen ? shell.palette.chosenPaper : workspace.focus == .catalogue ? shell.chosenPaper() : nil
    }

    private static let tabs = [
        Command(id: "open-in-new-tab", title: "Open in New Tab", keys: ["<D-CR>"], menu: "File", isAvailable: { chosen(in: $0) != nil }) {
            workspace, _ in
            guard let key = chosen(in: workspace) else { return }
            Shell.of(workspace).palette.close()
            workspace.open(key)
        },
        Command(id: "close-tab", title: "Close Tab", keys: ["x", "<D-w>"], exceptIn: [.select], menu: "File", isAvailable: hasTab) {
            workspace, _ in
            if let tab = workspace.current { workspace.close(tab) }
        },
        Command(id: "close-other-tabs", title: "Close Other Tabs", keys: ["<A-D-w>"], menu: "File", isAvailable: hasTabs) {
            workspace, _ in
            guard let current = workspace.current else { return }
            workspace.tabs.filter { $0.id != current.id }.forEach(workspace.close)
        },
        Command(id: "next-tab", title: "Next Tab", keys: ["L", "gt", "<D-}>"], exceptIn: [.select], menu: "Go", isAvailable: hasTabs) {
            workspace, count in
            // As in Vim, `3gt` goes to the third.
            if let count { show(tab: min(count, workspace.tabs.count) - 1, in: workspace) } else { step(1, in: workspace) }
        },
        Command(
            id: "previous-tab", title: "Previous Tab", keys: ["H", "gT", "<D-{>"], exceptIn: [.select], menu: "Go", isAvailable: hasTabs
        ) {
            workspace, count in step(-(count ?? 1), in: workspace)
        },
        Command(
            id: "next-pdf", title: "Switch Between Main Text and Appendix", keys: ["ga"], menu: "Go",
            isAvailable: { ($0.currentPaper?.parts.count ?? 0) > 1 }
        ) { workspace, _ in
            guard let parts = workspace.currentPaper?.parts, parts.count > 1 else { return }
            let now = parts.firstIndex { $0.id == workspace.current?.part } ?? -1
            workspace.current?.part = parts[(now + 1) % parts.count].id
        },
    ]

    private static func show(tab place: Int, in workspace: Workspace) {
        guard workspace.tabs.indices.contains(place) else { return }
        workspace.current = workspace.tabs[place]
    }

    private static func step(_ offset: Int, in workspace: Workspace) {
        let count = workspace.tabs.count
        guard let now = workspace.tabs.firstIndex(where: { $0.id == workspace.current?.id }) else { return }
        show(tab: ((now + offset) % count + count) % count, in: workspace)
    }

    private static let places = [
        Command(id: "palette", title: "Command Palette", keys: ["<D-k>", ":"], menu: "Go") { workspace, _ in
            Shell.of(workspace).palette.toggle(in: workspace)
        },
        Command(id: "search-papers", title: "Search Papers and Notes", keys: ["<D-F>"], menu: "Go") { workspace, _ in
            search(in: workspace)
        },
        Command(id: "list-search", title: "Search from the List", mode: .list, keys: ["/"], menu: "Go", isAvailable: { $0.mode == .list }) {
            workspace, _ in search(in: workspace)
        },
        Command(id: "choose-group", title: "Choose a Group…", menu: "Go", isAvailable: { CatalogueList.hasGroups(in: $0) }) {
            workspace, _ in
            workspace.focus = .catalogue
            Shell.of(workspace).showGroups()
        },
        Command(id: "focus-left", title: "Move Focus Left", keys: ["<C-h>"], menu: "Go", isAvailable: { $0.focus != .catalogue }) {
            workspace, _ in workspace.focus = workspace.focus == .panel ? .reader : .catalogue
        },
        Command(id: "focus-right", title: "Move Focus Right", keys: ["<C-l>"], menu: "Go", isAvailable: { $0.focus != .panel }) {
            workspace, _ in workspace.focus = workspace.focus == .catalogue ? .reader : .panel
        },
        Command(id: "toggle-catalogue", title: "Show or Hide the Catalogue", keys: ["<C-D-s>"], menu: "View") { workspace, _ in
            workspace.showsCatalogue.toggle()
        },
        Command(id: "toggle-panel", title: "Show or Hide the Notes", keys: ["<C-D-n>"], menu: "View") { workspace, _ in
            workspace.showsPanel.toggle()
        },
        Command(id: "only-paper", title: "Show Only the Paper, or Everything", keys: ["\\", "<D-\\>"], menu: "View") { workspace, _ in
            let shows = !(workspace.showsCatalogue || workspace.showsPanel)
            workspace.showsCatalogue = shows
            workspace.showsPanel = shows
        },
    ]

    private static func search(in workspace: Workspace) {
        workspace.focus = .catalogue
        Shell.of(workspace).focusSearch()
    }

    private static let inList: @MainActor (Workspace) -> Bool = { $0.list != nil }
    /// Lists here are short next to a page of text, so half a page is a number of rows.
    private static let halfPage = 8

    private static func movement(
        _ id: String, _ title: String, _ keys: [String], _ run: @escaping @MainActor (any ListActions, Int) -> Void
    ) -> Command {
        Command(id: id, title: title, mode: .list, keys: keys, standing: .last, isAvailable: inList) { workspace, count in
            if let list = workspace.list { run(list, count ?? 1) }
        }
    }

    private static func deletion(in workspace: Workspace) -> String { workspace.focus == .catalogue ? "remove-paper" : "delete-highlight" }

    private static let lists = [
        movement("list-down", "Next in List", ["j", "<Down>"]) { $0.move(rows: $1) },
        movement("list-up", "Previous in List", ["k", "<Up>"]) { $0.move(rows: -$1) },
        movement("list-half-down", "Half a Page Down in List", ["<C-d>"]) { $0.move(rows: $1 * halfPage) },
        movement("list-half-up", "Half a Page Up in List", ["<C-u>"]) { $0.move(rows: -$1 * halfPage) },
        movement("list-start", "Start of List", ["gg", "<Home>"]) { list, _ in list.goToStart() },
        movement("list-end", "End of List", ["G", "<End>"]) { list, _ in list.goToEnd() },
        Command(id: "list-open", title: "Open from List", mode: .list, keys: ["<CR>"], isAvailable: inList) { workspace, _ in
            workspace.list?.openSelected()
        },
        // In the panel, the list is of highlights.
        Command(
            id: "list-delete", title: "Delete from List…", mode: .list, keys: ["dd", "<BS>"], standing: .last,
            isAvailable: { $0.mode == .list && $0.registry.command(deletion(in: $0))?.isAvailable($0) == true }
        ) { workspace, _ in workspace.run(deletion(in: workspace)) },
    ]

    private static let editing = [
        Command(id: "undo", title: "Undo", keys: ["<D-z>", "u"], menu: "Edit", isAvailable: { $0.undo.canUndo }) { workspace, _ in
            workspace.undo.undo()
        },
        Command(id: "redo", title: "Redo", keys: ["<D-Z>", "<C-r>"], menu: "Edit", isAvailable: { $0.undo.canRedo }) { workspace, _ in
            workspace.undo.redo()
        },
    ]
}
