import Foundation
import Library
import Observation

/// Where the keyboard goes.
public enum Focus: Sendable {
    /// `reader` is the centre, whatever view its tab shows.
    case catalogue, reader, panel
}

/// What is open and what has the user's attention. Features change the app through this and
/// never through each other.
@MainActor @Observable public final class Workspace {
    public let store: LibraryStore
    public let catalogue: Catalogue
    public let registry: FeatureRegistry
    public let undo = UndoManager()
    /// What the user has set.
    public var configuration = Configuration()

    public var tabs: [WorkspaceTab] = [] {
        didSet {
            defer { updateShown() }
            guard let currentID else { return }
            guard let now = tabs.first(where: { $0.id == currentID }) else { return select(nil) }
            // A highlight in another PDF is out of sight, and no key should change it.
            if now.part != oldValue.first(where: { $0.id == currentID })?.part { currentHighlight = nil }
        }
    }
    private var currentID: String?

    /// The current tab without the place in it.
    public struct Shown: Equatable, Sendable {
        public var view: String
        public var paper: String?
        public var part: String?

        public init(view: String, paper: String?, part: String?) {
            self.view = view
            self.paper = paper
            self.part = part
        }
    }

    /// `tabs` and `current` change with every page the user scrolls past. Whoever only has to know
    /// what is open looks at these two, and is left alone while the user reads.
    public private(set) var shown: Shown?
    /// The keys of the papers with a tab, in the order of the tabs.
    public private(set) var openPapers: [String] = []
    /// The ids of the tabs, in their order.
    public private(set) var openTabs: [String] = []

    private func updateShown() {
        let now = current.map { Shown(view: $0.view, paper: $0.paper, part: $0.part) }
        if now != shown { shown = now }
        let papers = tabs.compactMap(\.paper)
        if papers != openPapers { openPapers = papers }
        let ids = tabs.map(\.id)
        if ids != openTabs { openTabs = ids }
    }

    // MARK: What the user did

    struct Changed: OptionSet {
        let rawValue: Int
        static let catalogue = Changed(rawValue: 1)
        static let panel = Changed(rawValue: 2)
        static let focus = Changed(rawValue: 4)
    }

    /// What `restore` has to leave as it is, should it come late.
    @ObservationIgnored private(set) var changedByUser: Changed = []
    /// Counts whatever draws the user's attention elsewhere, so that what was asked for before
    /// it does not take over when it comes.
    @ObservationIgnored var attention = 0
    @ObservationIgnored var hasRestored = false

    // MARK: Panels and focus

    /// Hiding what has the focus gives it to the reader, and focusing what is hidden shows it,
    /// so that keys never act out of sight.
    public var showsCatalogue = true {
        didSet {
            changedByUser.insert(.catalogue)
            if !showsCatalogue, focus == .catalogue { focus = .reader }
        }
    }
    public var showsPanel = true {
        didSet {
            changedByUser.insert(.panel)
            if !showsPanel, focus == .panel { focus = .reader }
        }
    }
    public var focus = Focus.catalogue {
        didSet {
            changedByUser.insert(.focus)
            // A side panel the user is in must not be hidden under them either.
            if focus != .reader { changedByUser.insert(focus == .catalogue ? .catalogue : .panel) }
            if focus != oldValue { attention += 1 }
            if focus == .catalogue, !showsCatalogue { showsCatalogue = true }
            if focus == .panel, !showsPanel { showsPanel = true }
        }
    }

    /// The id of a highlight in the PDF on show; showing another PDF or tab clears it.
    ///
    /// The reader may set it to a highlight the user has just made at once, before it is saved and
    /// before the catalogue has heard of it. A thought begun on it waits until it is there.
    public var currentHighlight: String?

    /// The reader, which sets itself here. It is nil while the current tab shows another view, so
    /// that no command scrolls or changes a paper out of sight.
    public var reader: (any ReaderActions)? {
        get { current?.view == WorkspaceTab.reader ? latestReader : nil }
        set {
            latestReader = newValue
            readerTab = currentID
        }
    }
    private weak var latestReader: (any ReaderActions)?
    /// The tab on show when the reader set itself. After a switch it takes the next one a moment
    /// to appear.
    @ObservationIgnored private var readerTab: String?

    /// The list that has the focus. Each list sets itself here whenever it gets the focus or
    /// another tab shows. It is nil as soon as either is not as it was then, so that no key moves
    /// a list the user has left.
    public var list: (any ListActions)? {
        get { mode == .list && listPlace == ListPlace(focus: focus, tab: currentID) ? latestList : nil }
        set {
            latestList = newValue
            listPlace = ListPlace(focus: focus, tab: currentID)
        }
    }
    private weak var latestList: (any ListActions)?
    private var listPlace: ListPlace?
    private struct ListPlace: Equatable {
        let focus: Focus
        let tab: String?
    }

    /// True from the moment a command has asked for a place to type until that place is there.
    /// The window holds keys back meanwhile, so that no letter is taken for a command.
    @ObservationIgnored public var isExpectingText = false {
        didSet {
            guard !isExpectingText else { return }
            patience?.cancel()
            patience = nil
            lateText = nil
            firstLetter = nil
        }
    }
    /// The letters held back so far, which are then no longer held. The window sets it.
    @ObservationIgnored public var takeHeldText: @MainActor () -> String = { "" }
    /// From the last letter until nobody thinks any more that a place to type is on its way.
    @ObservationIgnored var patienceForText = Duration.seconds(2)
    @ObservationIgnored private var patience: Task<Void, Never>?
    @ObservationIgnored private var lateText: (@MainActor (String) -> Void)?
    @ObservationIgnored private var firstLetter: (@MainActor () -> Void)?

    /// If something else still waits for its place, that wait ends here, and it gets what was typed for it.
    /// - Parameter late: gets what was typed, which may be nothing, if the place does not come. Without
    ///   it the user is told what they typed.
    public func expectText(orElse late: (@MainActor (String) -> Void)? = nil) {
        endWait()
        isExpectingText = true
        lateText = late
        waitForText()
    }

    /// The same for a place that went away while the user was in it. Nothing happens until they type
    /// again, as they may only be looking at something else.
    /// - Parameter first: called for the first letter, to bring the place back.
    public func expectText(afterLetter first: @escaping @MainActor () -> Void, orElse late: @escaping @MainActor (String) -> Void) {
        endWait()
        isExpectingText = true
        lateText = late
        firstLetter = first
    }

    /// Ends the wait now, with what was typed so far.
    public func endWait() {
        guard isExpectingText else { return }
        let late = lateText
        let text = takeHeldText()
        isExpectingText = false
        if let late { late(text) } else if !text.isEmpty { notice = "This was typed, but there was nowhere to put it: “\(text)”" }
    }

    /// Begins the wait again. The window calls it for every letter it holds back.
    public func waitForText() {
        let first = firstLetter
        firstLetter = nil
        first?()
        patience?.cancel()
        patience = Task { [weak self, patienceForText] in
            try? await Task.sleep(for: patienceForText)
            if !Task.isCancelled { self?.endWait() }
        }
    }

    /// Words of the user that could not be saved. Shown until they are, wherever the user goes.
    public struct Unsaved: Identifiable {
        /// Different for each entry of a feature. Those of other features may have the same.
        public fileprivate(set) var id: String
        fileprivate var feature = ""
        public let words: String
        public let why: String
        public let tryAgain: @MainActor () -> Void
        /// Gives them up for good, once the user has agreed. nil if that is not possible.
        public var discard: (@MainActor () -> Void)?

        public init(id: String, words: String, why: String, tryAgain: @escaping @MainActor () -> Void) {
            self.id = id
            self.words = words
            self.why = why
            self.tryAgain = tryAgain
        }
    }
    /// Those of all features. Each changes its own with `setUnsaved`.
    public private(set) var unsaved: [Unsaved] = []

    /// Puts these in the place of what the feature had there before, and leaves those of others alone.
    /// - Parameter feature: any name that no other feature uses.
    public func setUnsaved(_ own: [Unsaved], of feature: String) {
        unsaved =
            unsaved.filter { $0.feature != feature }
            + own.map { entry in
                var entry = entry
                (entry.id, entry.feature) = ("\(feature)/\(entry.id)", feature)
                return entry
            }
    }

    /// Asks first, as nothing else has these words.
    public func discard(_ words: Unsaved) async {
        guard let discard = words.discard,
            await confirm(LossQuestion("Discard this?", details: "It is not saved anywhere else.\n\n“\(words.words)”", button: "Discard")),
            // It may have been saved, or changed, while the question was there.
            unsaved.contains(where: { $0.id == words.id && $0.words == words.words })
        else { return }
        discard()
    }

    /// Something the user should know, shown until they dismiss it.
    public var notice: String?

    /// Asks the user. Until the app sets it the answer is no, since the
    /// questions are about losing something.
    @ObservationIgnored public var confirm: @MainActor (LossQuestion) async -> Bool = { _ in false }

    /// Lets the user choose from a list. The app sets it.
    @ObservationIgnored public var offer: @MainActor (Choices) -> Void = { _ in }

    /// Makes the catalogue itself, because a store's changes can be read only once.
    public init(store: LibraryStore, features: [Feature] = []) {
        self.store = store
        catalogue = Catalogue(store: store)
        registry = FeatureRegistry(features)
        for feature in features { feature.start?(self) }
    }

    isolated deinit {
        waitingOpens.values.forEach { $0.cancel() }
        patience?.cancel()
    }

    // MARK: What features keep

    @ObservationIgnored private var states: [ObjectIdentifier: AnyObject] = [:]
    @ObservationIgnored private var closing: [(isOver: Bool, finish: @MainActor () async -> String?)] = []

    /// What a feature has to remember for as long as the workspace is there, one of each type. It
    /// must not hold the workspace, which holds it.
    public func state<State: AnyObject>(_ make: (Workspace) -> State) -> State {
        if let state = states[ObjectIdentifier(State.self)] as? State { return state }
        let state = make(self)
        states[ObjectIdentifier(State.self)] = state
        return state
    }

    @ObservationIgnored private var forgetting: [@MainActor (String) -> Void] = []

    /// Each feature that lets a paper's changes be undone says here how to forget them.
    /// - Parameter forget: gets the key of the paper.
    public func whenForgettingUndo(_ forget: @escaping @MainActor (String) -> Void) { forgetting.append(forget) }

    /// The steps of one paper are about files that are not there any more. Those of others stay.
    public func forgetUndo(of paper: String) { for forget in forgetting { forget(paper) } }

    /// Work that has to be done before the app may quit, such as saving what was just typed.
    /// - Parameters:
    ///   - isOver: what went wrong is over and is told only once. The rest may still be put right, and
    ///     is told again for as long as it is not.
    ///   - finish: gives what went wrong, in words for the user, or nil.
    public func beforeClosing(isOver: Bool = false, _ finish: @escaping @MainActor () async -> String?) { closing.append((isOver, finish)) }

    @ObservationIgnored private var leaving: [@MainActor () async -> String?] = []

    /// Work that nothing but quitting or another library has to wait for, such as an export.
    /// - Parameter wait: gives what went wrong meanwhile, in words for the user, or nil.
    public func beforeLeaving(_ wait: @escaping @MainActor () async -> String?) { leaving.append(wait) }

    /// Waits for everything that is still under way, and saves what can be saved. `finish` has to follow.
    /// - Returns: what went wrong and is over, which `finish` will not tell again.
    public func leave() async -> [String] {
        var problems: [String] = []
        for wait in leaving { if let problem = await wait() { problems.append(problem) } }
        // Last, since the user may have gone on writing.
        for part in closing { if let problem = await part.finish(), part.isOver { problems.append(problem) } }
        return problems
    }

    /// - Returns: what would be lost by quitting now.
    public func finish() async -> [String] {
        var problems: [String] = []
        for part in closing { if let problem = await part.finish() { problems.append(problem) } }
        // Rather twice than not at all.
        for left in unsaved where !problems.contains(where: { $0.contains(left.words) }) {
            problems.append("Not saved: “\(left.words)” \(left.why)")
        }
        return problems
    }

    // MARK: Tabs

    /// The tab on show. Changing the value changes it among `tabs`; a tab not there yet is added.
    public var current: WorkspaceTab? {
        get { currentID.flatMap { id in tabs.first { $0.id == id } } }
        set {
            if let newValue {
                if let place = tabs.firstIndex(where: { $0.id == newValue.id }) {
                    tabs[place] = newValue
                } else {
                    tabs.append(newValue)
                }
            }
            select(newValue?.id)
        }
    }

    /// The papers that lost their tab, the latest last, so that each opens again where it was left.
    @ObservationIgnored var left: [WorkspaceTab] = []
    private static let mostLeft = 200

    private func leave(_ tab: WorkspaceTab) {
        guard tab.paper != nil else { return }
        left.removeAll { $0.id == tab.id }
        left = (left + [tab]).suffix(Self.mostLeft)
    }

    /// Where a PDF is now. The last word on it may come after its tab went to another paper.
    public func keep(_ position: PagePosition, of part: String, in tab: String) {
        if let place = tabs.firstIndex(where: { $0.id == tab }) {
            tabs[place].positions[part] = position
        } else if let place = left.firstIndex(where: { $0.id == tab }) {
            left[place].positions[part] = position
        }
    }

    public var currentPaper: Paper? { current?.paper.flatMap(catalogue.paper) }

    /// As `currentPaper`, for whoever is to be left alone while the user scrolls.
    public var shownPaper: Paper? { shown?.paper.flatMap(catalogue.paper) }
    /// The PDF of it that is on show.
    public var shownPart: PDFPart? { shownPaper?.part(shown?.part) }

    private func select(_ id: String?) {
        guard id != currentID else { return }
        currentID = id
        attention += 1
        updateShown()
        // The ids of highlights are only unique within a paper.
        currentHighlight = nil
    }

    /// Shows a paper in its tab, at a highlight if one is given.
    /// - Parameters:
    ///   - part: the PDF to show; nil for the one that was showing, or the first.
    ///   - highlight: its own PDF goes before `part`.
    ///   - inPlace: a paper without a tab takes the one of the paper on show, instead of another beside it.
    public func open(_ key: String, part: String? = nil, highlight: String? = nil, inPlace: Bool = false) {
        attention += 1
        guard let paper = catalogue.paper(key) else { return openLater(key, part: part, highlight: highlight, inPlace: inPlace) }
        let (tab, mark) = tab(for: paper, part: part, highlight: highlight)
        let isNew = !tabs.contains { $0.id == tab.id }
        let place = isNew && inPlace && current?.paper != nil ? tabs.firstIndex { $0.id == currentID } : nil
        let isShowing = currentID == tab.id && current?.part == tab.part
        left.removeAll { $0.id == tab.id }
        current = tab
        // In one step, after the new one is on show, so that there is never none.
        if let place {
            var now = tabs
            now.removeAll { $0.id == tab.id }
            leave(now[place])
            now[place] = tab
            tabs = now
        }
        if let mark { currentHighlight = mark.id }
        focus = .reader
        if isShowing, let mark, readerTab == nil || readerTab == tab.id { reader?.reveal(highlight: mark.id) }
    }

    /// The paper's tab, or else the one it had, or a new one, at the PDF and the highlight asked for.
    private func tab(for paper: Paper, part: String?, highlight: String?) -> (tab: WorkspaceTab, mark: Highlight?) {
        let empty = WorkspaceTab(paper: paper.id)
        var tab = tabs.first { $0.id == empty.id } ?? left.last { $0.id == empty.id } ?? empty
        let mark = paper.highlights.first { $0.id == highlight }
        tab.part =
            [mark?.part, part, tab.part].compactMap(\.self)
            .first { paper.part($0) != nil } ?? paper.parts.first?.id
        // Kept even when the tab is on show, since its reader may not have appeared yet.
        // One that is not in the PDF any more has no place to go to.
        if let mark, mark.part == tab.part, mark.notFound != true {
            tab.positions[mark.part] = PagePosition(page: mark.page, y: mark.top)
        }
        return (tab, mark)
    }

    @ObservationIgnored private(set) var waitingOpens: [UUID: Task<Void, Never>] = [:]

    /// The paper may have been added a moment ago, or the library is still being read or out of
    /// reach. If the user has gone on to something else by the time it comes, its tab stays behind.
    private func openLater(_ key: String, part: String?, highlight: String?, inPlace: Bool) {
        let moment = attention
        let id = UUID()
        waitingOpens[id] = Task { [weak self, catalogue] in
            defer { self?.waitingOpens[id] = nil }
            await catalogue.loaded()
            for await isRead in Observations({ catalogue.isRead }) where isRead { break }
            guard let paper = await catalogue.arrival(of: key), !Task.isCancelled, let self else { return }
            if attention == moment { return open(key, part: part, highlight: highlight, inPlace: inPlace) }
            let tab = tab(for: paper, part: part, highlight: highlight).tab
            guard !tabs.contains(where: { $0.id == tab.id }) else { return }
            left.removeAll { $0.id == tab.id }
            tabs.append(tab)
        }
    }

    /// The catalogue hears of a change a moment after it is made. If something keeps the word from
    /// coming, nobody should wait for it for ever.
    /// - Returns: whether it has come.
    public func arrives(within limit: Duration = .seconds(5), _ isThere: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + limit
        while !isThere() {
            guard ContinuousClock.now < end, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// Shows a view that is not about one paper.
    public func open(view: String) {
        let tab = WorkspaceTab(view: view)
        current = tabs.first { $0.id == tab.id } ?? tab
        focus = .reader
    }

    /// Its left neighbour takes the place of the current tab, or the right one if there is none.
    public func close(_ t: WorkspaceTab) {
        guard let place = tabs.firstIndex(where: { $0.id == t.id }) else { return }
        let wasCurrent = currentID == t.id
        leave(tabs[place])
        tabs.remove(at: place)
        guard wasCurrent else { return }
        current = tabs.isEmpty ? nil : tabs[max(place - 1, 0)]
        if current == nil { focus = .catalogue }
    }

    /// The tabs of a paper that has another key now. They stay where they are, as does the place in each.
    public func follow(_ key: String, to new: String) {
        let highlight = currentHighlight
        // First, so that the current tab is found among the new ones.
        if var now = current, now.paper == key {
            now.paper = new
            currentID = now.id
        }
        func followed(_ tab: WorkspaceTab) -> WorkspaceTab {
            var tab = tab
            if tab.paper == key { tab.paper = new }
            return tab
        }
        left = left.filter { $0.paper != new }.map(followed)
        tabs = tabs.map(followed)
        currentHighlight = highlight
    }

    /// For a paper that was removed.
    public func close(paper key: String) {
        tabs.filter { $0.paper == key }.forEach(close)
        left.removeAll { $0.paper == key }
    }

    // MARK: Commands

    /// What the keys mean now: those of lists in the side panels, those of its own view in the centre.
    public var mode: Mode {
        guard focus == .reader else { return .list }
        // An empty centre has no keys but those that work everywhere.
        guard let current else { return .any }
        if reader?.isSelecting == true { return .select }
        return registry.view(current.view)?.mode ?? Mode(current.view)
    }

    /// The commands that apply right now, for the palette.
    public var availableCommands: [Command] { registry.commands.filter { $0.isAvailable(self) } }

    /// Does nothing when there is no such command or it does not apply right now.
    public func run(_ id: String, count: Int? = nil) {
        guard let command = registry.command(id), command.isAvailable(self) else { return }
        command.run(self, count)
    }
}
