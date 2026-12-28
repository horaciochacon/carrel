import Foundation
import Kit
import Library
import Observation

/// Makes, changes and removes highlights. The page shows a change at once; the file follows.
///
/// It belongs to the workspace and not to a reader, so undo works after the tab is closed.
@MainActor @Observable final class HighlightEdits {
    /// The colour used last, which Return uses again.
    var colour: Int {
        get { used ?? workspace.configuration[ReaderSettings.highlight] }
        set { used = newValue }
    }
    private var used: Int?

    /// What the page shows in place of what the library says, until the library says the same.
    private struct Ahead {
        /// Nil for one that is gone.
        var highlight: Highlight?
        /// The latest change to it. An earlier one that comes to its end leaves this alone.
        var change: Int
    }
    /// By paper, then by highlight.
    private var ahead: [String: [String: Ahead]] = [:]

    /// Whatever waits for something holds the workspace itself until it is done.
    @ObservationIgnored private unowned let workspace: Workspace
    @ObservationIgnored private var changes = 0
    /// Changes go to the store one after the other.
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var failure: String?
    /// For tests, between the thought that goes and the highlight that follows it.
    @ObservationIgnored var beforeSavingHighlights: () async -> Void = {}

    @ObservationIgnored private let lost: LostThoughts
    /// Highlights the user has asked for whose text is still being read.
    @ObservationIgnored private var coming: [Task<Void, Never>] = []

    init(workspace: Workspace) {
        self.workspace = workspace
        lost = LostThoughts(workspace: workspace)
        lost.tryAgain = { [weak self] in self?.enqueue { await $0.lost.putBackAll() } }
        workspace.beforeClosing { [weak self] in await self?.finish() }
        workspace.beforeClosing(isOver: true) { [weak self] in self?.failure }
        workspace.whenForgettingUndo { [weak self] in self?.forgetUndo(of: $0) }
    }

    static func of(_ workspace: Workspace) -> HighlightEdits { workspace.state(HighlightEdits.init(workspace:)) }

    /// The paper's highlights as they are now for the user, saved or not.
    func highlights(of paper: Paper) -> [Highlight] {
        guard let ahead = ahead[paper.id], !ahead.isEmpty else { return paper.highlights }
        let known = Set(paper.highlights.map(\.id))
        let new = ahead.filter { !known.contains($0.key) }.compactMap(\.value.highlight)
        return paper.highlights.compactMap { ahead[$0.id].map(\.highlight) ?? $0 } + new.sorted { $0.created < $1.created }
    }

    // MARK: What the user does

    /// - Returns: the ids of the new highlights. A passage that is highlighted already only gets
    ///   the new colour and keeps its id.
    @discardableResult
    func add(_ passages: [Passage], colour: Int, part: String, in key: String) -> [String] {
        self.colour = colour
        guard let paper = workspace.catalogue.paper(key), !passages.isEmpty else { return [] }
        let there = highlights(of: paper)
        var (was, now, ids): ([Highlight], [Highlight], [String]) = ([], [], [])
        var taken = Set(there.map(\.id)).union(paper.thoughts.keys)
        for passage in passages {
            if let same = there.first(where: { $0.part == part && passage.isSame(as: $0) }) {
                ids.append(same.id)
                guard same.colour != colour else { continue }
                was.append(same)
                now.append(same)
                now[now.count - 1].colour = colour
            } else {
                let id = Highlight.newID(besides: taken)
                taken.insert(id)
                ids.append(id)
                now.append(
                    Highlight(
                        id: id, part: part, page: passage.page, rects: passage.rects, start: passage.range?.lowerBound,
                        length: passage.range?.count, colour: colour, text: passage.text, created: Date()))
            }
        }
        if !now.isEmpty { make(HighlightChange(now.count == was.count ? "Highlight Colour" : "Highlight", in: key, from: was, to: now)) }
        return ids
    }

    /// Asks first when there is a thought on it.
    func remove(_ id: String, in key: String) async {
        let held = workspace
        defer { withExtendedLifetime(held) {} }
        guard let known = workspace.catalogue.paper(key), let highlight = highlights(of: known).first(where: { $0.id == id })
        else { return }
        // Asked of the store, since a thought may have been typed a moment ago.
        let words = await thought(on: id, in: key)
        if words != nil { guard await agrees() else { return } }
        // Meanwhile it may have been removed in another way.
        guard let now = workspace.catalogue.paper(key), highlights(of: now).contains(where: { $0.id == id }) else { return }
        make(HighlightChange("Delete Highlight", in: key, from: [highlight], to: [], agreed: words.map { [id: $0] } ?? [:]))
    }

    private func agrees() async -> Bool {
        await workspace.confirm(LossQuestion("Delete this highlight?", details: "Your thought on it goes too.", button: "Delete"))
    }

    /// All the user has written about it, in the note or not.
    private func thought(on id: String, in key: String) async -> String? {
        let words = [await workspace.store.paper(key)?.thoughts[id], lost.words(on: id, in: key)].compactMap(\.self)
        return words.isEmpty ? nil : words.joined(separator: "\n\n")
    }

    // MARK: Changing

    private func make(_ change: HighlightChange) {
        canUndo(change)
        changes += 1
        let number = changes, key = change.paper, gone = change.gone
        for id in gone { ahead[key, default: [:]][id] = Ahead(highlight: nil, change: number) }
        for highlight in change.now { ahead[key, default: [:]][highlight.id] = Ahead(highlight: highlight, change: number) }
        if workspace.shown?.paper == key, let current = workspace.currentHighlight, gone.contains(current) {
            workspace.currentHighlight = nil
        }
        enqueue { await $0.save(change, number: number) }
    }

    private func canUndo(_ change: HighlightChange) {
        let target = steps[change.paper] ?? Steps()
        steps[change.paper] = target
        workspace.undo.registerUndo(withTarget: target) { [weak self] _ in
            // UndoManager calls back on the thread that asked, which is always the main one.
            MainActor.assumeIsolated { self?.reverse(change) }
        }
        workspace.undo.setActionName(change.name)
        workspace.undo.setActionUserInfoValue(change, forKey: Self.entry)
    }

    /// Stands for the changes of one paper, so that they can be forgotten without those of others.
    private final class Steps {}
    @ObservationIgnored private var steps: [String: Steps] = [:]

    private func forgetUndo(of paper: String) {
        if let steps = steps.removeValue(forKey: paper) { workspace.undo.removeAllActions(withTarget: steps) }
    }

    private static let entry = UndoManager.UserInfoKey(rawValue: "highlight change")

    private func reverse(_ change: HighlightChange) {
        var change = change
        // One that failed to take back another that failed: neither has happened.
        while change.hasFailed, let other = change.reverses, other.hasFailed, let first = other.reverses { change = first }
        if !change.hasFailed {
            let back = HighlightChange(reversing: change)
            let goal = show(back)
            make(back)
            if let goal { workspace.currentHighlight = goal }
        } else if let earlier = change.reverses, !earlier.hasFailed {
            // It changed nothing, so there is nothing to take back. Asked for during undo this goes
            // to what can be done again, and the other way round.
            canUndo(earlier)
        }
    }

    /// Nothing changes behind the user's back in a paper, or a PDF of it, that they do not see.
    /// - Returns: the highlight to look at, if it had to go there and one is left.
    private func show(_ change: HighlightChange) -> String? {
        guard let place = change.now.first ?? change.was.first, let paper = workspace.catalogue.paper(change.paper),
            paper.part(place.part) != nil,
            workspace.shown?.paper != change.paper || workspace.shown?.part != place.part
        else { return nil }
        workspace.open(change.paper, part: place.part)
        // Not by the highlight, which may be gone or not there yet.
        workspace.current?.positions[place.part] = PagePosition(page: place.page, y: place.top)
        return change.now.first?.id
    }

    /// Undo and redo go back to how they were before a change that failed. A new entry would do
    /// away with all that can be done again, and with the thoughts that only these have.
    private func offerAgain(_ change: HighlightChange) {
        guard let earlier = change.reverses, !earlier.hasFailed else { return }
        let undo = workspace.undo
        if undo.undoActionUserInfoValue(forKey: Self.entry) as? HighlightChange === change {
            undo.undo()
        } else if undo.redoActionUserInfoValue(forKey: Self.entry) as? HighlightChange === change {
            undo.redo()
        }
        // Otherwise the user has done something since, and comes to it after that.
    }

    /// One after the other.
    private func enqueue(_ work: @escaping (HighlightEdits) async -> Void) {
        let before = saving
        saving = workspace.holding { [self] in
            await before?.value
            await work(self)
        }
    }

    private struct Refused: LocalizedError { var errorDescription: String? }

    private func save(_ change: HighlightChange, number: Int) async {
        let key = change.paper
        // What it takes back turned out not to have happened.
        if change.reverses?.hasFailed == true {
            change.hasFailed = true
            return release(change.ids, in: key, change: number)
        }
        // The ones to bring back that are back already.
        var back: Set<String> = []
        do {
            for id in change.gone { try await takeThought(on: id, for: change) }
            guard let latest = await workspace.store.paper(key)?.highlights else { throw LibraryError.unknownPaper(key) }
            let there = Set(latest.map(\.id))
            back = change.added.intersection(there)
            let new = Dictionary(change.now.filter { !back.contains($0.id) }.map { ($0.id, $0) }) { $1 }
            await beforeSavingHighlights()
            try await workspace.store.setHighlights(
                latest.filter { !change.gone.contains($0.id) }.map { new[$0.id] ?? $0 } + change.now.filter { !there.contains($0.id) },
                was: latest, in: key)
            for highlight in latest where change.gone.contains(highlight.id) { change.taken[highlight.id] = highlight }
        } catch {
            change.hasFailed = true
            // The words must not be lost with a highlight that is still there,
            for (id, words) in change.removed { await lost.putBack(words, on: id, in: key) }
            change.removed = [:]
            // nor with one that does not come back.
            for (highlight, words) in change.comingBack where !isBack(highlight.id, for: change, among: back) {
                lost.keep(words, with: highlight, in: key, why: error) { change.reverses?.returned.insert(highlight.id) }
            }
            release(change.ids, in: key, change: number)
            guard !(error is CancellationError) else { return }
            offerAgain(change)
            let what =
                !change.gone.isEmpty
                ? "The highlight was not deleted."
                : change.reverses == nil
                    ? "The highlight was not saved, so it is off the page again."
                    : "The highlight is as it was, because the change could not be saved."
            return report("\(what) \(error.localizedDescription)")
        }
        release(back, in: key, change: number)
        for (highlight, words) in change.comingBack where !isBack(highlight.id, for: change, among: back) {
            await lost.putBack(words, on: highlight.id, in: key)
            change.restored[highlight.id] = words
        }
        workspace.holding { [self] in await settle(change.ids, in: key, change: number) }
    }

    /// Whether Try Again has brought it back with its thought, which the user may have changed since.
    private func isBack(_ id: String, for change: HighlightChange, among back: Set<String>) -> Bool {
        back.contains(id) && change.reverses?.returned.contains(id) == true
    }

    private func takeThought(on id: String, for change: HighlightChange) async throws {
        guard let words = await thought(on: id, in: change.paper) else { return }
        // Undoing or redoing something older reaches a thought that nobody was asked about.
        if words != change.agreed[id] { guard await agrees() else { throw CancellationError() } }
        if let stored = await workspace.store.paper(change.paper)?.thoughts[id] {
            // Not the one that was agreed to.
            guard words.hasPrefix(stored) else { throw Refused(errorDescription: "Its thought has just been changed.") }
            if case .keptBoth = try await workspace.store.setThought(nil, for: id, in: change.paper, was: stored) {
                throw Refused(errorDescription: "Its thought has just been changed outside Carrel.")
            }
        }
        change.removed[id] = words
        lost.forget(id, in: change.paper)
    }

    private func report(_ problem: String) {
        failure = problem
        workspace.notice = problem
    }

    // MARK: Until the library says the same

    /// The catalogue hears of a change a moment after it is saved.
    private func settle(_ ids: Set<String>, in key: String, change: Int) async {
        for _ in 0..<100 {
            guard let paper = workspace.catalogue.paper(key) else { break }
            let stored = Dictionary(paper.highlights.map { ($0.id, $0) }) { $1 }
            let waits = ids.contains { id in
                guard let mine = ahead[key]?[id], mine.change == change else { return false }
                return stored[id]?.colour != mine.highlight?.colour || (stored[id] == nil) != (mine.highlight == nil)
            }
            if !waits { break }
            try? await Task.sleep(for: .milliseconds(20))
        }
        release(ids, in: key, change: change)
    }

    private func release(_ ids: Set<String>, in key: String, change: Int) {
        for id in ids where ahead[key]?[id]?.change == change { ahead[key]?[id] = nil }
        if ahead[key]?.isEmpty == true { ahead[key] = nil }
    }

    /// Until all changes so far are saved or have failed.
    func settled() async {
        while !coming.isEmpty { await coming.removeFirst().value }
        await saving?.value
    }

    /// - Returns: thoughts that are not in their notes. `failure` says what else could not be saved.
    private func finish() async -> String? {
        failure = nil
        await settled()
        enqueue { await $0.lost.putBackAll() }
        await saving?.value
        return lost.problem
    }

    /// Closing the window or quitting waits until this has come to its end.
    func wait(for work: SelectionWork) {
        coming.append(workspace.holding { await work.done() })
    }
}

/// What the user chose on one page, before it is a highlight.
struct Passage: Equatable {
    var page: Int
    var rects: [Rect]
    /// In the page's string; nil for a drawn rectangle.
    var range: Range<Int>?
    var text: String

    func isSame(as other: Highlight) -> Bool {
        guard let range else { return false }
        // The place of one that is not in this PDF is that of other words by now.
        return other.notFound != true && page == other.page && range.lowerBound == other.start && range.count == other.length
    }
}
