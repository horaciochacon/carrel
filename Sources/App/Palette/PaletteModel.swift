import Foundation
import Kit
import Library
import Observation

/// What the palette offers for the letters typed so far.
@MainActor @Observable final class PaletteModel {
    struct Item: Identifiable, Equatable, Sendable {
        enum Target: Hashable, Sendable {
            /// The id of a command, or the key of a paper.
            case command(String), paper(String)
            /// The place in a list that a feature offers.
            case choice(Int)
        }
        let target: Target
        let title: String
        /// A paper's own title, after its authors and year.
        var detail: String?
        var keys: String?
        /// How far it is indented, and what stands at the end of its row, for a feature's list.
        var level = 0
        var note: String?
        /// What the letters are looked for in.
        var searched: String { detail.map { "\(title) \($0)" } ?? title }

        var id: String {
            switch target {
            case .command(let id): "command \(id)"
            case .paper(let key): "paper \(key)"
            case .choice(let place): "choice \(place)"
            }
        }
    }

    /// More than anyone reads through; another letter narrows it.
    nonisolated private static let most = 40
    private static let mostRecent = 5

    private(set) var isOpen = false
    /// Counts the times it was opened. Each needs a field of its own, which takes the keyboard.
    private(set) var openings = 0
    /// What a feature offers in place of commands and papers.
    private(set) var choices: Choices?
    /// Whether the feature's list has not come yet.
    private(set) var isReading = false
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// Return was pressed before the list came, but after some letters.
    @ObservationIgnored private var choosesWhenRead = false
    var query = "" { didSet { if query != oldValue { look() } } }
    private(set) var items: [Item] = []
    private(set) var chosen = 0
    /// Whether the list is that of the letters typed.
    var isUpToDate: Bool { looking == nil }

    /// Fixed while the palette is open: what applies depends on what had the focus before.
    @ObservationIgnored private var commands: [Item] = []
    @ObservationIgnored private var papers: [Item] = []
    /// With nothing typed.
    @ObservationIgnored private var start: [Item] = []
    /// Made aside while the user has not typed yet.
    @ObservationIgnored private var texts: Task<Texts, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?

    func toggle(in workspace: Workspace) { if isOpen { close() } else { open(in: workspace) } }

    private func open(in workspace: Workspace) {
        begin(in: workspace)
        let keys = Shell.of(workspace).keys
        commands = Self.ordered(workspace.availableCommands.filter { $0.id != "palette" }, keys: keys, mode: workspace.mode)
            .map { Item(target: .command($0.id), title: $0.title, keys: keys.shownKeys(for: $0.id)) }
        papers = workspace.catalogue.papers.map {
            let summary = workspace.catalogue.summary($0.id)
            let name = [summary?.shortAuthors, summary?.year.map(String.init)].compactMap(\.self).filter { !$0.isEmpty }
            return Item(target: .paper($0.id), title: name.isEmpty ? $0.id : name.joined(separator: " "), detail: summary?.title)
        }
        let known = Dictionary(papers.map { ($0.target, $0) }) { first, _ in first }
        let recent = Shell.of(workspace).recent.filter { $0 != workspace.shown?.paper }.compactMap { known[.paper($0)] }
        start = recent.prefix(Self.mostRecent) + commands
        texts = Task { [commands, papers] in await Self.prepare(commands, papers) }
        items = start
    }

    /// Lets the user choose from a feature's list in the same way.
    func offer(_ choices: Choices, in workspace: Workspace) {
        close()
        begin(in: workspace)
        self.choices = choices
        (commands, papers, start, items) = ([], [], [], [])
        isReading = true
        reading = Task { [weak self, weak workspace] in
            let list = await choices.list()
            guard !Task.isCancelled, let self, let workspace else { return }
            isReading = false
            commands = list.enumerated().map { Item(target: .choice($0), title: $1.title, level: $1.level, note: $1.note) }
            start = commands
            texts = Task { [commands] in await Self.prepare(commands, []) }
            if isStart { items = start } else { look() }
            if choosesWhenRead { choose(in: workspace) }
        }
    }

    private func begin(in workspace: Workspace) {
        // First, as this ends the writing of a thought whose box has not come yet.
        workspace.expectText { [weak self] in self?.query += $0 }
        choices = nil
        choosesWhenRead = false
        query = ""
        chosen = 0
        openings += 1
        isOpen = true
    }

    func close() {
        looking?.cancel()
        looking = nil
        reading?.cancel()
        reading = nil
        isReading = false
        // It may hold on to a whole PDF, and the others have the words of every paper.
        choices = nil
        (commands, papers, start, texts) = ([], [], [], nil)
        isOpen = false
    }

    /// Away from the interface, as the library may be large. The earlier list stays until the new
    /// one is whole, so nothing flickers.
    private func look() {
        looking?.cancel()
        looking = nil
        // It looks for the letters as soon as it has come.
        guard isOpen, !isReading else { return }
        looking = Task { [query, start, texts] in
            guard let texts = await texts?.value, !Task.isCancelled else { return }
            let found = await Self.rankAside(query, start: start, among: texts)
            guard !Task.isCancelled else { return }
            show(found)
        }
    }

    private func show(_ found: [Item]) {
        looking = nil
        items = found
        chosen = 0
    }

    func move(_ offset: Int) {
        guard !items.isEmpty else { return }
        chosen = min(max(chosen + offset, 0), items.count - 1)
    }

    /// nil while the list is still behind the letters.
    var chosenPaper: String? {
        guard isOpen, looking == nil, items.indices.contains(chosen), case .paper(let key) = items[chosen].target else { return nil }
        return key
    }

    /// Return means what the letters say now, even if it comes before the list does.
    func choose(in workspace: Workspace, at place: Int? = nil) {
        if isReading { return choosesWhenRead = !isStart }
        if looking != nil {
            looking?.cancel()
            show(Self.rank(query, start: start, among: Texts(commands, papers)))
        }
        let place = place ?? chosen
        guard items.indices.contains(place) else { return }
        let target = items[place].target
        let choices = choices
        close()
        switch target {
        case .command(let id): workspace.run(id)
        case .paper(let key): workspace.open(key, inPlace: true)
        case .choice(let place): choices?.choose(place)
        }
    }

    /// Whether a feature's list came and had nothing in it.
    var hasNoChoices: Bool { choices != nil && !isReading && start.isEmpty }

    // MARK: Ranking

    /// What the user most likely wants first: what one does with a paper, then what belongs to where
    /// they are, then what has a key, as that is used often. Movements make sense only with a key, so
    /// they are last.
    static func ordered(_ commands: [Command], keys: KeyMap, mode: Mode) -> [Command] {
        func rank(_ command: Command) -> Int {
            command.standing.rawValue * 4 + (command.mode == mode && mode != .any ? 0 : 2)
                + (keys.shownKeys(for: command.id) == nil ? 1 : 0)
        }
        return commands.enumerated().map { (rank($0.element), $0.offset, $0.element) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    /// The items with the words to look through.
    struct Texts: Sendable {
        typealias Entry = (item: Item, text: FuzzyMatch.Text)
        let commands: [Entry]
        let papers: [Entry]
        nonisolated init(_ commands: [Item], _ papers: [Item]) {
            self.commands = commands.map { ($0, FuzzyMatch.Text($0.searched)) }
            self.papers = papers.map { ($0, FuzzyMatch.Text($0.searched)) }
        }
    }

    @concurrent nonisolated private static func prepare(_ commands: [Item], _ papers: [Item]) async -> Texts { Texts(commands, papers) }

    @concurrent nonisolated private static func rankAside(_ query: String, start: [Item], among texts: Texts) async -> [Item] {
        rank(query, start: start, among: texts)
    }

    /// The kind with the best match comes first, so what the user means is near the top.
    nonisolated static func rank(_ query: String, start: [Item], among texts: Texts) -> [Item] {
        guard !query.allSatisfy(\.isWhitespace) else { return start }
        let query = FuzzyMatch.Query(query)
        func fitting(_ entries: [Texts.Entry]) -> [(item: Item, score: Int)] {
            let scored = entries.enumerated().compactMap { place, entry in
                FuzzyMatch.score(query, in: entry.text).map { (place: place, score: $0) }
            }
            return scored.sorted { ($1.score, $0.place) < ($0.score, $1.place) }.prefix(most).map { (entries[$0.place].item, $0.score) }
        }
        let (commands, papers) = (fitting(texts.commands), fitting(texts.papers))
        let isPaperFirst = (papers.first?.score ?? .min) > (commands.first?.score ?? .min)
        return (isPaperFirst ? papers + commands : commands + papers).map(\.item)
    }
}

extension PaletteModel {
    /// Whether nothing was typed yet.
    var isStart: Bool { query.allSatisfy(\.isWhitespace) }
    /// Before anything is typed.
    var prompt: String { choices?.prompt ?? "Search commands and papers" }
    /// Said in place of the list when it is empty.
    var nothing: String {
        guard let choices else { return "Nothing found. Try an author, a year, a word of the title or the name of a command." }
        return isReading ? "One moment…" : isStart || hasNoChoices ? choices.none : "Nothing found. Try another word."
    }
}

extension PaletteModel.Item {
    var isPaper: Bool { if case .paper = target { true } else { false } }
}
