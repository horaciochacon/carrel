import Foundation
import Observation

/// Every paper in memory, in step with the library folder, and the search over them.
///
/// It is the one reader of the store's `changes`, so there is one per store.
@MainActor @Observable public final class Catalogue {
    /// Newest first; papers added at the same moment go by key.
    public private(set) var papers: [Paper] = []

    /// Whether the library has been read. Once `loaded` has returned, false means that the folder
    /// is out of reach, so having no papers says nothing. It turns true when the folder is back.
    public private(set) var isRead = false

    /// What is wrong with the library as a whole. It can change while the papers stay as they are.
    public private(set) var problems: [String] = []

    private var entries: [String: Entry] = [:]
    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var listening: Task<Void, Never>?
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Starts reading the library at once; `loaded` tells when it is there.
    public init(store: LibraryStore) {
        self.store = store
        // Not on the interface's thread, which has a window to make meanwhile. It is asked for only once
        // everything is there.
        let loading = Task.detached(priority: .userInitiated) { [weak self] in
            let (papers, isRead) = await store.read()
            let new = await Self.entries(for: papers)
            await self?.take(new, isRead: isRead)
        }
        self.loading = loading
        // Neither task may hold the catalogue while it waits, or it would never be let go.
        let changes = store.changes
        listening = Task { [weak self] in
            await loading.value
            for await keys in changes { await self?.update(keys) }
        }
    }

    isolated deinit {
        loading?.cancel()
        listening?.cancel()
    }

    /// Returns once the library has been read, or could not be: see `isRead`.
    public func loaded() async { await loading?.value }

    public func paper(_ key: String) -> Paper? { entries[key]?.paper }

    /// The words that a row or the palette shows, ready made.
    public func summary(_ key: String) -> Summary? { entries[key]?.summary }

    /// Its title, or its key if it has none.
    public func title(_ key: String) -> String {
        guard let title = summary(key)?.title, !title.isEmpty else { return key }
        return title
    }

    /// A paper that the store may have, but of which word has not come yet, such as one just added.
    /// - Returns: nil when there is no such paper.
    public func arrival(of key: String) async -> Paper? {
        await loaded()
        while true {
            if let paper = paper(key) { return paper }
            guard await store.paper(key) != nil else { return nil }
            // It may have come while the store was asked.
            if let paper = paper(key) { return paper }
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    /// The key of the paper with this DOI, however it is written.
    public func key(doi: String) -> String? {
        let doi = LibraryStore.bareDOI(doi)
        // The first by name, as the store has it when it refuses to add the DOI twice.
        return entries.filter { $0.value.doi == doi }.keys.min()
    }

    // MARK: Search

    /// Papers where every word is found in the authors, year, title, key, highlights or thoughts,
    /// in any order and also inside a longer word. `use:methods` finds what the field `use` in the note
    /// begins with, or has inside, and `use:"methods"` exactly that.
    public func search(_ q: String, group: String?) -> [Paper] {
        let words = Self.words(SearchText.fold(q))
        guard !words.isEmpty || group != nil else { return papers }
        return papers.filter { paper in
            if let group, !paper.groups.contains(group) { return false }
            guard !words.isEmpty else { return true }
            return entries[paper.id]?.holds(words) ?? false
        }
    }

    private static func words(_ q: [UInt8]) -> [[UInt8]] {
        let (quote, colon, end) = (UInt8(ascii: "\""), UInt8(ascii: ":"), UInt8(ascii: "\n"))
        var words: [[UInt8]] = [], word: [UInt8] = [], isQuoted = false
        func close() {
            if !word.isEmpty { words.append(word) }
            word = []
        }
        for byte in q {
            if isQuoted {
                if byte == quote {
                    word.append(end)
                    isQuoted = false
                    close()
                } else {
                    word.append(byte)
                }
            } else if byte == quote, word.last == colon {
                // Each field is on a line of its own.
                word.insert(end, at: 0)
                isQuoted = true
            } else if byte <= UInt8(ascii: " ") {
                close()
            } else {
                word.append(byte)
            }
        }
        close()
        return words
    }

    // MARK: Keeping up

    private func takeAll() async {
        let (papers, isRead) = await store.known()
        await take(Self.entries(for: papers), isRead: isRead)
    }

    /// - Parameter new: the whole library.
    private func take(_ new: [Entry], isRead: Bool) async {
        apply(new, for: Set(new.map(\.paper.id)).union(entries.keys))
        self.isRead = isRead
        await takeProblems()
    }

    private func takeProblems() async {
        let now = await store.problems
        if now != problems { problems = now }
    }

    private func update(_ keys: Set<String>) async {
        // The first word from a folder that was out of reach. Everything is taken at once, so
        // that `isRead` is never true with only some of the papers there.
        guard isRead else { return await takeAll() }
        var papers: [Paper] = []
        for key in keys { if let paper = await store.paper(key) { papers.append(paper) } }
        apply(await Self.entries(for: papers), for: keys)
        await takeProblems()
    }

    /// - Parameter keys: the papers to change. Those without an entry are gone.
    func apply(_ new: [Entry], for keys: Set<String>) {
        // Whoever waits is let go all the same, as it may have to ask again.
        guard !keys.isEmpty else { return letGo() }
        for key in keys { entries[key] = nil }
        for entry in new { entries[entry.paper.id] = entry }
        papers = (papers.filter { !keys.contains($0.id) } + new.map(\.paper))
            .sorted(by: Paper.isNewer)
        letGo()
    }

    private func letGo() {
        let waiting = waiting
        self.waiting = []
        waiting.forEach { $0.resume() }
    }

    func entry(_ key: String) -> Entry? { entries[key] }

    /// Away from the interface and on every core, since the app is of no use until the whole
    /// library is through.
    @concurrent nonisolated static func entries(for papers: [Paper]) async -> [Entry] {
        await withTaskGroup(of: [Entry].self) { group in
            for start in stride(from: 0, to: papers.count, by: 100) {
                let some = papers[start..<min(start + 100, papers.count)]
                group.addTask { some.map(Entry.init) }
            }
            // In order already, `apply` has little left to sort, and it holds up the interface.
            return await group.reduce(into: []) { $0 += $1 }.sorted { Paper.isNewer($0.paper, than: $1.paper) }
        }
    }
}

extension Catalogue {
    /// The words of a reference without their TeX.
    public struct Summary: Equatable, Sendable {
        public let title: String
        /// Family names.
        public let authors: [String]
        /// "Xu et al."
        public let shortAuthors: String
        public let year: Int?
        /// "Xu et al. 2020 Future of the human climate niche"
        public let line: String

        /// - Parameter names: those of the reference, which take long to read.
        init(_ reference: Reference, _ names: Names) {
            title = reference.title
            authors = names.families
            shortAuthors = names.short
            year = reference.year
            line = [shortAuthors, year.map(String.init) ?? "", title].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }

    /// One paper with what is worked out from it once, since reading TeX on every letter typed
    /// would be slow.
    final class Entry: Sendable {
        let paper: Paper
        let summary: Summary
        /// In the one form that all ways of writing it come down to.
        let doi: String?
        /// Everything that search covers, one field to a line.
        private let text: [UInt8]

        init(_ paper: Paper) {
            self.paper = paper
            let reference = paper.reference
            let names = reference.names
            summary = Summary(reference, names)
            doi = reference.doi.map(LibraryStore.bareDOI)
            // Given names too, for whoever remembers those.
            let fields =
                [paper.id, summary.title, summary.year.map(String.init) ?? ""] + names.full
                + paper.highlights.map(\.text) + paper.thoughts.values
                + paper.properties.flatMap { name, property in property.values.map { "\(name):\($0)" } }
            var text: [UInt8] = []
            for field in fields {
                text += SearchText.fold(field)
                text.append(UInt8(ascii: "\n"))
            }
            self.text = text
        }

        func holds(_ words: [[UInt8]]) -> Bool { SearchText.holds(words, in: text) }
    }
}
