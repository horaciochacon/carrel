import Kit
import Library

/// Thoughts that belong in a note and could not be written there. Nothing else has these words, so
/// they stay in sight until they are in the note, or the user gives them up.
@MainActor final class LostThoughts {
    private struct Lost {
        let paper: String
        let id: String
        let words: String
        let why: String
        /// When the highlight has to be brought back too.
        var highlight: Highlight?
        var isBack: () -> Void = {}
    }

    private var all: [Lost] = []
    /// All that waits here is work of `HighlightEdits`, which holds the workspace meanwhile.
    private unowned let workspace: Workspace
    /// Asks for another try.
    var tryAgain: () -> Void = {}

    init(workspace: Workspace) { self.workspace = workspace }

    func words(on id: String, in paper: String) -> String? { lost(id, in: paper)?.words }

    private func lost(_ id: String, in paper: String) -> Lost? { all.first { $0.paper == paper && $0.id == id } }

    func forget(_ id: String, in paper: String) {
        guard lost(id, in: paper) != nil else { return }
        all.removeAll { $0.paper == paper && $0.id == id }
        show()
    }

    /// For a highlight that could not be brought back with its thought.
    /// - Parameter isBack: called when both are there again.
    func keep(_ words: String, with highlight: Highlight, in paper: String, why: any Error, isBack: @escaping () -> Void) {
        keep(Lost(paper: paper, id: highlight.id, words: words, why: why.localizedDescription, highlight: highlight, isBack: isBack))
    }

    private func keep(_ lost: Lost) {
        if let place = all.firstIndex(where: { $0.paper == lost.paper && $0.id == lost.id }) { all[place] = lost } else { all.append(lost) }
        show()
    }

    /// Writes a thought that is not in the note, or keeps it here.
    func putBack(_ words: String, on id: String, in paper: String) async {
        let known = lost(id, in: paper), highlight = known?.highlight
        do {
            if let highlight, let there = await workspace.store.paper(paper)?.highlights, !there.contains(where: { $0.id == id }) {
                try await workspace.store.setHighlights(there + [highlight], was: there, in: paper)
            }
            _ = try await workspace.store.setThought(words, for: id, in: paper, was: nil)
            known?.isBack()
            forget(id, in: paper)
        } catch {
            keep(
                Lost(
                    paper: paper, id: id, words: words, why: error.localizedDescription, highlight: highlight, isBack: known?.isBack ?? {}))
        }
    }

    func putBackAll() async {
        // One may have been given up while those before it were written.
        for lost in all where words(on: lost.id, in: lost.paper) != nil { await putBack(lost.words, on: lost.id, in: lost.paper) }
    }

    /// What quitting now would lose.
    var problem: String? {
        guard let first = all.first else { return nil }
        let words = all.map { "“\($0.words)”" }.joined(separator: ", ")
        return "\(all.count == 1 ? "A thought is not in its note:" : "\(all.count) thoughts are not in their notes:") \(words) \(first.why)"
    }

    private func show() {
        workspace.setUnsaved(
            all.map { lost in
                var entry = Workspace.Unsaved(id: "\(lost.paper)/\(lost.id)", words: lost.words, why: lost.why) { [weak self] in
                    self?.tryAgain()
                }
                // The only way out when the paper or the highlight is gone for good.
                entry.discard = { [weak self] in self?.forget(lost.id, in: lost.paper) }
                return entry
            }, of: "removed thoughts")
    }
}
