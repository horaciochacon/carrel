import AppKit
import Kit
import Library

/// Adding papers, and what can be done with one as a whole.
@MainActor enum PaperCommands {
    static let all = adding + [finding, LibraryAccess.command] + ofPDF + ofPaper

    /// The paper that a command is about: the chosen row while the user is in the catalogue, and else
    /// the one on show.
    static func target(in workspace: Workspace) -> String? {
        let chosen = workspace.focus == .catalogue ? Shell.of(workspace).chosenPaper() : nil
        return [chosen, workspace.shown?.paper].compactMap(\.self).first { workspace.catalogue.paper($0) != nil }
    }

    private static func onPaper(
        _ id: String, _ title: String, keys: [String] = [], menu: String = "Paper", standing: Command.Standing = .usual,
        _ run: @escaping @MainActor (Workspace, Paper) -> Void
    ) -> Command {
        Command(id: id, title: title, keys: keys, menu: menu, standing: standing, isAvailable: { target(in: $0) != nil }) { workspace, _ in
            if let paper = target(in: workspace).flatMap(workspace.catalogue.paper) { run(workspace, paper) }
        }
    }

    private static func onPart(
        _ id: String, _ title: String, standing: Command.Standing = .usual,
        _ run: @escaping @MainActor (Workspace, Paper, PDFPart) -> Void
    ) -> Command {
        Command(id: id, title: title, menu: "Paper", standing: standing, isAvailable: { $0.shownPart != nil }) { workspace, _ in
            if let paper = workspace.shownPaper, let part = workspace.shownPart { run(workspace, paper, part) }
        }
    }

    // MARK: Adding

    private static let adding = [
        Command(id: "add-paper", title: "Add a Paper…", keys: ["<D-n>"], menu: "File", isAvailable: { $0.catalogue.isRead }) {
            workspace, _ in
            Shell.of(workspace).show(AddPaper(in: workspace), in: workspace)
        },
        Command(id: "add-from-zotero", title: "Add from Zotero…", keys: ["<D-O>"], menu: "File", isAvailable: { $0.catalogue.isRead }) {
            workspace, _ in
            Shell.of(workspace).show(ZoteroPicker(in: workspace), in: workspace)
        },
        onPaper("add-pdf", "Add a PDF to This Paper…", keys: ["<D-N>"], menu: "File", standing: .first) { workspace, paper in
            let shell = Shell.of(workspace)
            Task {
                guard let file = await shell.pickPDF() else { return }
                shell.show(AddPaper(in: workspace, pdf: file, to: paper.id), in: workspace)
            }
        },
    ]

    /// Also for a paper from before, or when the internet was away.
    private static let finding = Command(
        id: "find-pdf", title: "Find the Open PDF and Appendix", menu: "Paper", standing: .first,
        isAvailable: { workspace in
            Shell.of(workspace).fetch.source != nil && target(in: workspace).flatMap(workspace.catalogue.paper)?.reference.doi != nil
        }
    ) { workspace, _ in
        if let key = target(in: workspace) { Shell.of(workspace).fetch.begin(key, everything: true, in: workspace) }
    }

    /// Files that the user let go of over the window.
    /// - Parameter asPaper: it is more likely a new paper than another PDF of the one on show.
    static func drop(_ files: [URL], asPaper: Bool, in workspace: Workspace) {
        guard let file = files.first, files.count == 1 else {
            workspace.notice = "Drop one PDF at a time, so that each can be checked."
            return
        }
        let shell = Shell.of(workspace)
        if let form = shell.form as? AddPaper { return form.take(file) }
        let open = workspace.shownPaper?.id
        shell.show(AddPaper(in: workspace, pdf: file, to: open, offersKinds: open != nil, asPaper: asPaper), in: workspace)
    }

    /// What a click with the right button on a paper in the catalogue offers, in groups.
    static let contextMenu = [
        ["open-in-new-tab"], ["set-tags", "set-groups"], ["add-pdf", "find-pdf", LibraryAccess.command.id],
        ["copy-key", "edit-reference", "open-note", "reveal-paper"],
        ["remove-paper"],
    ]

    // MARK: One PDF

    private static let ofPDF = [
        onPart("rename-pdf", "Rename This PDF…", renamePDF),
        onPart("replace-pdf", "Replace This PDF…", standing: .first, replacePDF),
        onPart("remove-pdf", "Delete This PDF…", removePDF),
    ]

    private static func renamePDF(in workspace: Workspace, paper: Paper, part: PDFPart) {
        let words = "In “\(workspace.catalogue.title(paper.id))”. The file keeps its own name."
        let form = NameForm("Rename This PDF", words, name: "Name", text: part.label, in: workspace) {
            try await workspace.store.renamePDF(part.id, to: $0, in: paper.id)
        }
        Shell.of(workspace).show(form, in: workspace)
    }

    private static func replacePDF(in workspace: Workspace, paper: Paper, part: PDFPart) {
        let shell = Shell.of(workspace)
        Task {
            guard let file = await shell.pickPDF() else { return }
            shell.show(ReplacePDF(part, of: paper.id, with: file, in: workspace), in: workspace)
        }
    }

    /// What one PDF, or all of them, would take along.
    private static func amount(of paper: Paper, part: String? = nil) -> Question.Amount {
        let highlights = paper.highlights.filter { part == nil || $0.part == part }
        return Question.Amount(
            pdfs: part == nil ? paper.parts.count : 1, highlights: highlights.count,
            thoughts: part == nil ? paper.thoughts.count : highlights.count { paper.thoughts[$0.id] != nil })
    }

    private static func removePDF(in workspace: Workspace, paper: Paper, part: PDFPart) {
        let store = workspace.store, name = workspace.catalogue.title(paper.id)
        let form = Question("Delete This PDF?", in: workspace, amount: amount(of: paper, part: part.id)) {
            await store.paper(paper.id).map { amount(of: $0, part: part.id) }
        } say: { amount in
            let start = "“\(part.label)” of “\(name)” goes to the Trash\(part.original == nil ? "" : ", with its Word file")"
            guard amount.highlights > 0 else { return ["\(start)."] }
            var words = [
                "\(start), together with a text file of its highlights\(amount.thoughts > 0 ? " and your thoughts on them" : "").",
                "Highlights: \(amount.highlights). They leave the list here.",
            ]
            if amount.thoughts > 0 { words.append("Thoughts: \(amount.thoughts). They also stay in the note.") }
            return words
        } act: {
            try await store.removePDF(part.id, from: paper.id)
            workspace.forgetUndo(of: paper.id)
        }
        Shell.of(workspace).show(form, in: workspace)
    }

    // MARK: The whole paper

    private static let ofPaper = [
        onPaper("set-groups", "Groups…", standing: .first) { showGroups(of: $1, isNew: false, in: $0) },
        onPaper("new-group", "New Group…") { showGroups(of: $1, isNew: true, in: $0) },
        onPaper("copy-key", "Copy Citation Key", keys: ["Y"]) { Shell.of($0).pasteboard.setText("@\($1.id)") },
        onPaper("rename-key", "Rename Citation Key…") { Shell.of($0).show(RenameKey(of: $1.id, in: $0), in: $0) },
        onPaper("edit-reference", "Edit Reference") { edit(.entry, of: $1, in: $0) },
        onPaper("open-note", "Open Note") { edit(.note, of: $1, in: $0) },
        onPaper("reveal-paper", "Show in Finder") { Shell.of($0).reveal($0.store.folder(of: $1.id)) },
        onPaper("remove-paper", "Delete Paper…", remove),
    ]

    private static func showGroups(of paper: Paper, isNew: Bool, in workspace: Workspace) {
        Shell.of(workspace).show(GroupsForm(paper.id, isNew: isNew, in: workspace), in: workspace)
    }

    private static func remove(in workspace: Workspace, paper: Paper) {
        let store = workspace.store, name = workspace.catalogue.title(paper.id)
        let form = Question("Delete This Paper?", in: workspace, amount: amount(of: paper)) {
            await store.paper(paper.id).map { amount(of: $0) }
        } say: { amount in
            var words = ["“\(name)” goes to the Trash with everything in its folder."]
            let things = [("PDFs", amount.pdfs), ("Highlights", amount.highlights), ("Thoughts", amount.thoughts)]
                .filter { $0.1 > 0 }.map { "\($0.0): \($0.1)." }
            if !things.isEmpty { words.append(things.joined(separator: " ")) }
            return words + ["Links to it in your other notes stay as they are."]
        } act: {
            try await store.remove(paper.id)
            workspace.close(paper: paper.id)
            Shell.of(workspace).recent.removeAll { $0 == paper.id }
            workspace.forgetUndo(of: paper.id)
        }
        Shell.of(workspace).show(form, in: workspace)
    }

    private static func edit(_ file: LibraryStore.OwnFile, of paper: Paper, in workspace: Workspace) {
        let openInEditor = Shell.of(workspace).openInEditor
        Task {
            // What was just typed has to be in the file that opens.
            _ = await workspace.finish()
            guard let url = await workspace.store.url(of: file, in: paper.id) else {
                workspace.notice = "The \(file == .entry ? "reference" : "note") of \(paper.id) is not in its folder."
                return
            }
            if let problem = await openInEditor(url) { workspace.notice = problem }
        }
    }
}
