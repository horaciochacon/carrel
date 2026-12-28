import Design
import Kit
import Library

/// The tab that shows a paper, with every command for reading, selecting and highlighting.
public enum ReaderFeature {
    @MainActor public static let feature = Feature(
        commands: reading + finding + selecting + highlighting + exporting,
        views: [
            WorkspaceView(id: WorkspaceTab.reader, title: "Paper", mode: .reader) { tab, workspace in
                ReaderController(tab: tab, workspace: workspace)
            }
        ],
        settings: ReaderSettings.all,
        start: { workspace in
            _ = (HighlightEdits.of(workspace), OpenPDFs.of(workspace))
            workspace.beforeLeaving { [weak workspace] in
                guard let workspace else { return nil }
                return await ReaderController.waitForExports(in: workspace)
            }
            WarmUp.beginEarly()
            Task { [catalogue = workspace.catalogue] in
                await catalogue.loaded()
                await WarmUp.begin()
            }
        })

    /// What a right click offers, as far as it applies.
    static let contextMenu = ["write-thought", "copy-citation"] + Theme.markNumbers.map(colourID) + ["delete-highlight", "begin-find"]

    private static func colourID(_ number: Int) -> String { "highlight-\(Theme.markName(number).lowercased())" }

    // MARK: Reading

    /// Every one is a plain movement.
    @MainActor private static func read(
        _ id: String, _ title: String, _ keys: [String], menu: String? = nil, _ run: @escaping @MainActor (any ReaderActions, Int?) -> Void
    ) -> Command {
        Command(
            id: id, title: title, mode: .reader, keys: keys, menu: menu, standing: .last, isAvailable: { $0.reader != nil }
        ) { workspace, count in
            if let reader = workspace.reader { run(reader, count) }
        }
    }

    @MainActor private static let reading = [
        read("scroll-down", "Scroll Down", ["j", "<Down>"]) { $0.scroll(lines: $1 ?? 1) },
        read("scroll-up", "Scroll Up", ["k", "<Up>"]) { $0.scroll(lines: -($1 ?? 1)) },
        read("half-page-down", "Half a Page Down", ["<C-d>"]) { $0.scroll(halfPages: $1 ?? 1) },
        read("half-page-up", "Half a Page Up", ["<C-u>"]) { $0.scroll(halfPages: -($1 ?? 1)) },
        // As in Vim, a number before either goes to that page.
        read("go-to-start", "First Page", ["gg", "<Home>"]) { reader, count in
            if let count { reader.goToPage(count) } else { reader.goToStart() }
        },
        read("go-to-end", "Last Page", ["G", "<End>"]) { reader, count in
            if let count { reader.goToPage(count) } else { reader.goToEnd() }
        },
        read("next-highlight", "Next Highlight", ["]"], menu: "Highlight") { $0.goToHighlight($1 ?? 1) },
        read("previous-highlight", "Previous Highlight", ["["], menu: "Highlight") { $0.goToHighlight(-($1 ?? 1)) },
        read("back", "Back to Before the Jump", ["<C-o>"]) { $0.goInHistory(-($1 ?? 1)) },
        read("forward", "Forward Again", ["<C-i>"]) { $0.goInHistory($1 ?? 1) },
        zoom("zoom-in", "Zoom In", ["<D-=>", "<D-+>"]) { $0.zoom($1 ?? 1) },
        zoom("zoom-out", "Zoom Out", ["<D-->"]) { $0.zoom(-($1 ?? 1)) },
        zoom("zoom-fit", "Fit the Width", ["<D-0>"]) { reader, _ in reader.zoom(nil) },
    ]

    @MainActor private static func zoom(
        _ id: String, _ title: String, _ keys: [String], _ run: @escaping @MainActor (ReaderController, Int?) -> Void
    ) -> Command {
        Command(id: id, title: title, keys: keys, menu: "View", isAvailable: { controller($0) != nil }) { workspace, count in
            if let reader = controller(workspace) { run(reader, count) }
        }
    }

    @MainActor private static func controller(_ workspace: Workspace) -> ReaderController? { workspace.reader as? ReaderController }

    // MARK: Finding

    @MainActor private static let finding = [
        // For any mode, so that Command-F works from the side panels. In lists `/` has another meaning.
        Command(
            id: "begin-find", title: "Find in This PDF…", keys: ["/", "<D-f>"], menu: "Go", standing: .first,
            isAvailable: { $0.reader != nil }
        ) { workspace, _ in workspace.reader?.beginFind() },
        Command(
            id: "go-to-section", title: "Go to Section…", mode: .reader, keys: ["go"], menu: "Go", standing: .first,
            isAvailable: { controller($0)?.pdf != nil }
        ) { workspace, _ in controller(workspace)?.chooseSection() },
        read("next-match", "Next Match", ["n", "<D-g>"], menu: "Go") { $0.goToMatch($1 ?? 1) },
        read("previous-match", "Previous Match", ["N", "<D-G>"], menu: "Go") { $0.goToMatch(-($1 ?? 1)) },
        Command(
            id: "clear", title: "Close Find, or Let Go of the Highlight", mode: .reader, keys: ["<Esc>"],
            isAvailable: { workspace in controller(workspace).map { $0.isFinding || $0.pdf?.caret != nil || $0.current != nil } ?? false }
        ) { workspace, _ in controller(workspace)?.clear() },
    ]

    // MARK: Selecting

    @MainActor private static let isSelecting: @MainActor (Workspace) -> Bool = { $0.reader?.isSelecting == true }

    @MainActor private static func extend(_ id: String, _ title: String, _ keys: [String], _ motion: Motion) -> Command {
        Command(id: id, title: title, mode: .select, keys: keys, standing: .last, isAvailable: isSelecting) { workspace, count in
            controller(workspace)?.extend(motion, count: count ?? 1)
        }
    }

    @MainActor private static let selecting = [
        Command(id: "select-text", title: "Select Text", mode: .reader, keys: ["v"], isAvailable: { controller($0) != nil }) {
            workspace, _ in controller(workspace)?.beginSelecting()
        },
        extend("select-word", "Select to the Next Word", ["w"], .wordForward),
        extend("select-word-back", "Select Back a Word", ["b"], .wordBack),
        extend("select-word-end", "Select to the End of the Word", ["e"], .wordEnd),
        extend("select-line-start", "Select to the Start of the Line", ["0"], .lineStart),
        extend("select-line-end", "Select to the End of the Line", ["$"], .lineEnd),
        extend("select-paragraph", "Select to the End of the Paragraph", ["}"], .paragraph),
        extend("select-down", "Select a Line Down", ["j", "<Down>"], .down),
        extend("select-up", "Select a Line Up", ["k", "<Up>"], .up),
        Command(id: "end-selection", title: "Stop Selecting", mode: .select, keys: ["<Esc>"], isAvailable: isSelecting) {
            workspace, _ in controller(workspace)?.endSelection()
        },
        // As in Vim, `v` also ends it. After the mouse it lets the keys go on with the same words.
        Command(id: "select-with-keys", title: "Go On with the Keys, or Stop", mode: .select, keys: ["v"], isAvailable: isSelecting) {
            workspace, _ in controller(workspace)?.beginSelecting()
        },
    ]

    // MARK: Highlighting

    @MainActor private static let highlighting =
        Theme.markNumbers.map { number in
            Command(
                id: colourID(number), title: "Highlight in \(Theme.markName(number))", mode: .select, keys: ["\(number)"],
                menu: "Highlight",
                isAvailable: isSelecting
            ) { workspace, _ in controller(workspace)?.highlight(number) }
        } + [
            Command(
                id: "highlight", title: "Highlight in the Last Colour", mode: .select, keys: ["<CR>"], menu: "Highlight",
                isAvailable: isSelecting
            ) { workspace, _ in controller(workspace)?.highlight(nil) },
            Command(
                id: "copy-citation", title: "Copy with Citation", keys: ["y"], menu: "Highlight", standing: .first,
                isAvailable: { workspace in controller(workspace).map { $0.isSelecting || $0.current != nil } ?? false }
            ) { workspace, _ in controller(workspace)?.copyWithCitation() },
            Command(
                id: "delete-highlight", title: "Delete Highlight", keys: ["dd", "<BS>"], menu: "Highlight",
                // Not from the catalogue, where the highlight is out of mind.
                isAvailable: { $0.currentHighlight != nil && $0.currentPaper != nil && $0.focus != .catalogue && !isSelecting($0) }
            ) { workspace, _ in ReaderController.deleteCurrent(in: workspace) },
        ]

    // MARK: Exporting

    @MainActor private static let exporting = [
        Command(
            id: "export-pdf", title: "Export PDF with Highlights…", menu: "File", standing: .first,
            isAvailable: { controller($0)?.pdf != nil }
        ) { workspace, _ in controller(workspace)?.exportPDF() }
    ]
}
