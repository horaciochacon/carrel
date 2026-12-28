import AppKit
import Kit
import Library
import Observation

/// What the user writes about highlights, from the first letter until it is in the note.
///
/// The words live here and not in the text box, so that nothing is lost when the box goes away
/// because the paper, tab or window changed.
@MainActor @Observable final class Thoughts {
    /// Ids of highlights are only unique within a paper.
    struct Place: Hashable, Sendable {
        let paper: String
        let highlight: String
    }

    /// How long after the last letter a thought is saved.
    static let pause = Duration.milliseconds(500)
    /// The same after the first letter that is not saved, for whoever types on without a pause.
    static let longestWait = Duration.seconds(2)

    /// The thought being written.
    var writing: Place? {
        access(keyPath: \.writing)
        return state.pen?.place
    }
    /// Goes up when the row to write in is wanted in sight again.
    private(set) var callsForBox = 0
    /// Whether the list leaves out highlights without a thought.
    var showsOnlyThoughts = false

    private var drafts: [Place: Draft] = [:]
    /// Thoughts that hold a second version from outside the app, until the user has seen to it.
    private var keptBoth: Set<Place> = []
    private var problems: [Place: String] = [:]

    /// Whatever goes on after a pause holds the workspace itself until it is done, so that it neither
    /// reads one that has ended nor drops words because it has.
    @ObservationIgnored private unowned let workspace: Workspace
    @ObservationIgnored private weak var owner: Workspace?
    /// Views can outlive the workspace. All that was typed is saved or named by then.
    var isOver: Bool { owner == nil }
    /// Changed only by `go(to:)`.
    @ObservationIgnored private var state = State.none
    /// The changes that can be undone or done again.
    @ObservationIgnored private var steps: [Step] = []
    @ObservationIgnored private var watch: Watch?
    @ObservationIgnored private var comesBack: NSObjectProtocol?
    /// The papers as they were when a save last failed.
    @ObservationIgnored private var failedWith: [Place: Paper?] = [:]

    /// Why a thought is not saved whose highlight is not there yet, for as long as it may still come.
    @ObservationIgnored private var early: [Place: (why: String, wait: Task<Void, Never>)] = [:]
    /// Longer than it takes to save a highlight that was just made.
    @ObservationIgnored var patienceForHighlight = Duration.seconds(1)

    /// A change of a thought. What came from outside belongs to it before and after, so that
    /// going back never takes it away.
    private final class Step {
        let place: Place
        var old: String
        var new: String
        init(place: Place, old: String, new: String) { (self.place, self.old, self.new) = (place, old, new) }
    }

    /// Words on their way to the note.
    private struct Draft {
        var text: String
        /// What the note holds as far as is known: `was` for the next save.
        var base: String
        /// What it said when the user began, for undo.
        var before: String
        /// Until the user types, the thought goes on following the note.
        var isTyped = false
        var isSaving = false
        /// The save that comes when the user pauses, or has typed for a while.
        var timer: (latest: ContinuousClock.Instant, task: Task<Void, Never>)?

        var isSaved: Bool { Thoughts.trimmed(text) == Thoughts.trimmed(base) }
    }

    init(workspace: Workspace) {
        self.workspace = workspace
        owner = workspace
        workspace.beforeClosing { [weak self] in await self?.finish() }
        workspace.whenForgettingUndo { [weak self] key in self?.forgetSteps { $0.paper == key } }
        // Something on its way out may hold this for a moment longer than the workspace is there.
        watch = Watch { [weak self, weak workspace] in if workspace != nil { self?.tryAgainWithOthers() } }
        comesBack = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self, weak workspace] _ in
            // The main queue is the main actor's.
            MainActor.assumeIsolated { if workspace != nil { self?.tryAgain() } }
        }
    }

    isolated deinit { if let comesBack { NotificationCenter.default.removeObserver(comesBack) } }

    static func of(_ workspace: Workspace) -> Thoughts { workspace.state(Thoughts.init(workspace:)) }

    // MARK: What to show

    func text(at place: Place) -> String {
        guard let draft = drafts[place], draft.isTyped else { return stored(at: place) }
        return draft.text
    }

    /// Why the thought is not saved.
    func problem(at place: Place) -> String? { problems[place] }

    /// Whether it holds a second version, from outside the app, that the user has not seen to yet.
    func holdsBoth(at place: Place) -> Bool { keptBoth.contains(place) }
    func dismissBoth(at place: Place) { keptBoth.remove(place) }

    private func stored(at place: Place) -> String { workspace.catalogue.paper(place.paper)?.thoughts[place.highlight] ?? "" }

    private nonisolated static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Writing

    /// Opens the box on the current highlight, and the panel if it is hidden.
    func write() {
        guard let paper = workspace.currentPaper?.id, let highlight = workspace.currentHighlight else { return }
        write(at: Place(paper: paper, highlight: highlight))
    }

    func write(at place: Place) {
        guard writing != place else { return }
        leave()
        let pen = Pen(place: place, hidesPanelAfter: !workspace.showsPanel)
        workspace.focus = .panel
        let text = text(at: place)
        if drafts[place] == nil { drafts[place] = Draft(text: text, base: text, before: text) }
        drafts[place]?.before = text
        go(to: .waiting(pen))
    }

    /// The box has the keyboard, for the first time or again.
    func boxCame(_ box: NSView, at place: Place) {
        guard let pen = state.pen, pen.place == place else { return }
        go(to: .inBox(pen, box, missing: ""))
    }

    /// The box is taken out of the window. That is how it should be if the user has gone on. If not,
    /// as when the list drops the rows far out of sight, what they type next still belongs here.
    func boxWent(_ box: NSView) {
        guard case .inBox(let pen, box, _) = state else { return }
        go(to: hasMovedOn ? .none : .lost(pen))
        saveNow(pen.place)
    }

    /// The box has taken what changed outside.
    func shows(_ box: NSView) {
        guard case .inBox(let pen, box, let missing) = state, !missing.isEmpty else { return }
        go(to: .inBox(pen, box, missing: ""))
    }

    /// Back to reading.
    func escape() {
        let hides = state.pen?.hidesPanelAfter ?? false
        leave()
        workspace.focus = .reader
        if hides { workspace.showsPanel = false }
    }

    /// Saves what was written at once. Called however the box is left, and more than once does no harm.
    func leave() { go(to: .none) }

    /// The same when it was not the box that said so, which then still has the keyboard.
    func leaveIfMovedOn() {
        guard hasMovedOn else { return }
        let last = state
        leave()
        if case .inBox(_, let box, _) = last, box.window?.firstResponder === box { box.window?.makeFirstResponder(nil) }
    }

    /// Whether the user has gone on to something else than the thought with the box.
    private var hasMovedOn: Bool {
        guard let writing else { return false }
        // A box that is there tells by itself when the keyboard leaves it.
        let isInBox = if case .inBox = state { true } else { false }
        return isOutOfSight(writing) || writing.highlight != workspace.currentHighlight || !workspace.showsPanel
            || !isInBox && workspace.focus != .panel
    }

    /// Whether another paper is on show, or another PDF of the same one.
    private func isOutOfSight(_ place: Place) -> Bool {
        let part = highlight(at: place)?.part
        return place.paper != workspace.shown?.paper || part != nil && part != workspace.shown?.part
    }

    // MARK: Where the writing stands

    /// The thought being written.
    private struct Pen {
        let place: Place
        /// Whether the panel was opened only for this.
        let hidesPanelAfter: Bool
    }

    /// With `waiting` and `lost` the window holds back the letters, and with the others it does not.
    private enum State {
        case none
        /// The box is on its way.
        case waiting(Pen)
        /// The keyboard is in the box. `missing` came from outside, and the box does not show it yet.
        /// It cannot while a letter is being composed, and what is typed meanwhile is without it.
        case inBox(Pen, NSView, missing: String)
        /// The box went away while the user was writing. The next letter brings it back.
        case lost(Pen)

        var pen: Pen? {
            switch self {
            case .none: nil
            case .waiting(let pen), .inBox(let pen, _, _), .lost(let pen): pen
            }
        }
        var holdsLetters: Bool {
            switch self {
            case .none, .inBox: false
            case .waiting, .lost: true
            }
        }
    }

    /// The only place where the state changes, so that whatever comes next, no held letter is
    /// forgotten and no wait goes on.
    private func go(to next: State) {
        let last = state
        if last.holdsLetters, workspace.isExpectingText {
            // Taken first: whoever stops waiting also stops holding.
            let letters = workspace.takeHeldText()
            workspace.isExpectingText = false
            if let place = last.pen?.place { add(letters, at: place) }
        }
        // The views follow the place only, and need not hear of the rest.
        if last.pen?.place == next.pen?.place { state = next } else { withMutation(keyPath: \.writing) { state = next } }
        if let place = last.pen?.place, place != next.pen?.place { put(down: place) }
        switch next {
        case .none, .inBox: break
        case .waiting(let pen): workspace.expectText { [weak self] in self?.noBox(for: pen, with: $0) }
        // Without its highlight it will not come back, so only what is being typed is waited for.
        case .lost(let pen) where highlight(at: pen.place) == nil:
            workspace.expectText { [weak self] in self?.noBox(for: pen, with: $0) }
        case .lost(let pen):
            workspace.expectText(afterLetter: { [weak self] in self?.callsForBox += 1 }) { [weak self] in self?.noBox(for: pen, with: $0) }
        }
    }

    /// It never came, as when the highlight was not saved, or something else wants the letters now.
    /// The words are kept all the same.
    private func noBox(for pen: Pen, with letters: String) {
        add(letters, at: pen.place)
        // If they cannot be saved, that is said anyway.
        if case .lost = state, !letters.isEmpty, highlight(at: pen.place) != nil {
            workspace.notice = "The box closed while you were writing. Everything is kept in the thought: “\(text(at: pen.place))”"
        }
        if writing == pen.place { escape() }
    }

    /// The end of the writing.
    private func put(down place: Place) {
        guard let draft = drafts[place], draft.isTyped else {
            drafts[place] = nil
            return
        }
        if Self.trimmed(draft.text) != Self.trimmed(draft.before) {
            keptBoth.remove(place)
            canUndo(at: place, from: draft.before, to: draft.text)
        }
        saveNow(place)
    }

    private func highlight(at place: Place) -> Highlight? {
        workspace.catalogue.paper(place.paper)?.highlights.first { $0.id == place.highlight }
    }

    private func add(_ letters: String, at place: Place) {
        guard !letters.isEmpty else { return }
        let text = text(at: place)
        typed(text + letters, over: text, at: place)
    }

    /// The box has the words it shows from here, and gives back every change.
    /// - Parameter shown: what the user changed, which may be older than the note.
    func typed(_ text: String, over shown: String, at place: Place) {
        var draft = drafts[place] ?? Draft(text: shown, base: shown, before: shown)
        if !draft.isTyped { draft.base = shown }
        draft.isTyped = true
        draft.text = text
        if case .inBox(let pen, _, let missing) = state, pen.place == place { draft.text = Self.joined(text, missing) }
        draft.timer?.task.cancel()
        let now = ContinuousClock.now
        let latest = draft.timer?.latest ?? now + Self.longestWait
        draft.timer = (
            latest,
            workspace.holding { [self] in
                try? await Task.sleep(until: min(now + Self.pause, latest))
                if !Task.isCancelled {
                    // Done with, so that the next letter does not call off the save itself.
                    drafts[place]?.timer = nil
                    await save(place)
                }
            }
        )
        drafts[place] = draft
        if problems[place] != nil { showUnsaved() }
    }

    // MARK: Undo

    private func canUndo(at place: Place, from old: String, to new: String) {
        let step = Step(place: place, old: old, new: new)
        steps.append(step)
        // The step is the target, so that it can be taken back by itself. `steps` keeps it alive.
        workspace.undo.registerUndo(withTarget: step) { [weak self] step in
            // UndoManager calls back on the thread that asked, which is always the main one.
            MainActor.assumeIsolated { self?.goBack(step) }
        }
        workspace.undo.setActionName("Thought")
    }

    private func forgetSteps(at isMeant: (Place) -> Bool) {
        for step in steps where isMeant(step.place) { workspace.undo.removeAllActions(withTarget: step) }
        steps.removeAll { isMeant($0.place) }
    }

    private func goBack(_ step: Step) {
        steps.removeAll { $0 === step }
        canUndo(at: step.place, from: step.new, to: step.old)
        // Nothing changes behind the user's back in a paper they do not see.
        if workspace.catalogue.paper(step.place.paper) != nil, isOutOfSight(step.place) {
            workspace.open(step.place.paper, highlight: step.place.highlight)
        }
        put(step.old, at: step.place, insteadOf: step.new)
    }

    private func put(_ text: String, at place: Place, insteadOf expected: String) {
        // While an earlier save is under way, only it knows what the note holds.
        var draft = drafts[place] ?? Draft(text: expected, base: expected, before: expected)
        draft.isTyped = true
        draft.text = text
        drafts[place] = draft
        saveNow(place)
    }

    // MARK: Saving

    func saveNow(_ place: Place) {
        workspace.holding { [self] in await save(place) }
    }

    private func save(_ place: Place) async {
        drafts[place]?.timer?.task.cancel()
        drafts[place]?.timer = nil
        guard var draft = drafts[place], !draft.isSaving else { return }
        while !draft.isSaved {
            drafts[place]?.isSaving = true
            let sent = draft.text
            var base: String?
            var merged: String?
            do {
                switch try await workspace.store.setThought(sent, for: place.highlight, in: place.paper, was: draft.base) {
                case .saved: base = sent
                case .keptBoth(let both): (base, merged) = (both, both)
                }
                if problems[place] != nil {
                    problems[place] = nil
                    failedWith[place] = nil
                    showUnsaved()
                }
            } catch {
                // Given up meanwhile.
                guard drafts[place] != nil else { return }
                if case .unknownHighlight? = error as? LibraryError, highlight(at: place) == nil, problems[place] == nil {
                    waitForHighlight(at: place, why: error.localizedDescription)
                } else {
                    fail(place, why: error.localizedDescription)
                }
            }
            drafts[place]?.isSaving = false
            guard let base, var now = drafts[place] else { return }
            now.base = base
            if let merged {
                let outside = Self.outside(merged, after: sent)
                now.text = Self.joined(now.text, outside)
                now.before = Self.joined(now.before, outside)
                for step in steps where step.place == place {
                    step.old = Self.joined(step.old, outside)
                    step.new = Self.joined(step.new, outside)
                }
                if case .inBox(let pen, let box, let missing) = state, pen.place == place {
                    go(to: .inBox(pen, box, missing: missing + outside))
                }
                keptBoth.insert(place)
            }
            drafts[place] = now
            draft = now
        }
        await letGo(place)
    }

    private func fail(_ place: Place, why: String) {
        failedWith[place] = .some(workspace.catalogue.paper(place.paper))
        problems[place] = why
        showUnsaved()
    }

    /// The highlight was made a moment ago and is on its way to its file. A warning now would only
    /// flash, and move the page.
    private func waitForHighlight(at place: Place, why: String) {
        guard early[place] == nil else { return }
        early[place] = (
            why,
            workspace.holding { [self] in
                let end = ContinuousClock.now + patienceForHighlight
                while !Task.isCancelled, highlight(at: place) == nil, ContinuousClock.now < end {
                    try? await Task.sleep(for: .milliseconds(30))
                }
                guard !Task.isCancelled else { return }
                early[place] = nil
                guard let draft = drafts[place], !draft.isSaved else { return }
                if highlight(at: place) == nil { fail(place, why: why) } else { await save(place) }
            }
        )
    }

    /// What a note that keeps both versions has beyond the words that were sent to it.
    static func outside(_ both: String, after sent: String) -> String {
        let sent = trimmed(sent)
        return sent.isEmpty || !both.hasPrefix(sent) ? "\n\n" + both : String(both.dropFirst(sent.count))
    }

    static func joined(_ words: String, _ outside: String) -> String {
        trimmed(words).isEmpty && !outside.isEmpty ? trimmed(outside) : words + outside
    }

    // MARK: What could not be saved

    private func showUnsaved() {
        let places = problems.keys.sorted { ($0.paper, $0.highlight) < ($1.paper, $1.highlight) }
        workspace.setUnsaved(
            places.map { place in
                var unsaved = Workspace.Unsaved(
                    id: "\(place.paper)/\(place.highlight)", words: drafts[place]?.text ?? "", why: problems[place] ?? ""
                ) { [weak self] in self?.saveNow(place) }
                unsaved.discard = { [weak self] in self?.discard(place) }
                return unsaved
            }, of: "thoughts")
    }

    /// The only way out when the highlight is gone for good.
    private func discard(_ place: Place) {
        if writing == place { escape() }
        drafts[place]?.timer?.task.cancel()
        drafts[place] = nil
        problems[place] = nil
        failedWith[place] = nil
        early.removeValue(forKey: place)?.wait.cancel()
        keptBoth.remove(place)
        forgetSteps { $0 == place }
        showUnsaved()
    }

    func tryAgain() { for place in problems.keys { saveNow(place) } }

    /// The paper is not as it was when the save failed, so now it may work.
    private func tryAgainWithOthers() {
        for place in problems.keys {
            let paper = workspace.catalogue.paper(place.paper)
            guard let failed = failedWith[place], failed != paper else { continue }
            failedWith[place] = .some(paper)
            saveNow(place)
        }
    }

    /// The note is shown again instead of the draft, once the catalogue has heard of the save.
    private func letGo(_ place: Place) async {
        guard problems[place] == nil else { return }
        for _ in 0..<50 {
            guard let draft = drafts[place], draft.isSaved, writing != place else { return }
            if Self.trimmed(stored(at: place)) == Self.trimmed(draft.base) { break }
            try? await Task.sleep(for: .milliseconds(40))
        }
        if drafts[place]?.isSaved == true, writing != place { drafts[place] = nil }
    }

    /// - Returns: what could not be saved.
    private func finish() async -> String? {
        leave()
        for place in drafts.keys {
            while drafts[place]?.isSaving == true { try? await Task.sleep(for: .milliseconds(10)) }
            if drafts[place]?.isSaved == false { await save(place) }
        }
        let unsaved = drafts.filter { $0.value.isTyped && !$0.value.isSaved }
        guard !unsaved.isEmpty else { return nil }
        return unsaved.map { "A thought is not saved: “\($0.value.text)” \(problems[$0.key] ?? early[$0.key]?.why ?? "")" }.sorted().joined(
            separator: "\n\n")
    }
}
