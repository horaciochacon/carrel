import Kit
import Library

/// The highlights the panel shows, and what the list keys do to them.
@MainActor final class HighlightKeys: ListActions {
    /// Only the workspace and its window call this, and nothing here waits.
    private unowned let workspace: Workspace
    private var watches: [Watch] = []

    init(workspace: Workspace) {
        self.workspace = workspace
        watches = [
            Watch { [weak self, weak workspace] in
                // Both are read, so that this runs when either changes.
                guard let self, let workspace, workspace.shown != nil, workspace.focus == .panel else { return }
                workspace.list = self
            },
            Watch { [weak workspace] in
                guard let workspace else { return }
                // Read first, so that this runs whenever one of them changes.
                _ = (workspace.shown, workspace.currentHighlight, workspace.showsPanel, workspace.focus)
                let thoughts = Thoughts.of(workspace)
                if thoughts.writing != nil { thoughts.leaveIfMovedOn() }
            },
        ]
    }

    static func of(_ workspace: Workspace) -> HighlightKeys { workspace.state(HighlightKeys.init(workspace:)) }

    /// Those of the PDF on show, in reading order.
    static func highlights(of paper: Paper, in workspace: Workspace) -> [Highlight] {
        let part = workspace.shown?.part
        let thoughts = Thoughts.of(workspace)
        let all = paper.highlights.filter { $0.part == part }.sorted { $0.place < $1.place }
        guard thoughts.showsOnlyThoughts else { return all }
        return all.filter { highlight in
            let place = Thoughts.Place(paper: paper.id, highlight: highlight.id)
            // The one being worked on stays, or it would go from under the user's hands.
            return highlight.id == workspace.currentHighlight || !thoughts.text(at: place).isEmpty
        }
    }

    private var ids: [String] {
        workspace.currentPaper.map { Self.highlights(of: $0, in: workspace).map(\.id) } ?? []
    }

    // MARK: Keys

    func move(rows: Int) {
        let ids = ids
        guard let now = ids.firstIndex(where: { $0 == workspace.currentHighlight }) else {
            return choose(rows > 0 ? ids.first : ids.last)
        }
        choose(ids[min(max(now + rows, 0), ids.count - 1)])
    }

    func goToStart() { choose(ids.first) }
    func goToEnd() { choose(ids.last) }

    /// To the page, to read on from there.
    func openSelected() {
        guard let paper = workspace.shown?.paper, let id = workspace.currentHighlight else { return }
        workspace.open(paper, highlight: id)
    }

    /// The page follows, and the keyboard stays in the list.
    func choose(_ id: String?) {
        guard let id else { return }
        workspace.currentHighlight = id
        workspace.reader?.reveal(highlight: id)
    }
}
